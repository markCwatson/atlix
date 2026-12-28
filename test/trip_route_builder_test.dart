import 'dart:async';
import 'dart:io';

import 'package:atlix/blocs/gpx_route_cubit.dart';
import 'package:atlix/blocs/hike_track_cubit.dart';
import 'package:atlix/blocs/trip_session_cubit.dart';
import 'package:atlix/models/gpx_route.dart';
import 'package:atlix/models/trip.dart';
import 'package:atlix/services/gpx/gpx_route_service.dart';
import 'package:atlix/services/gpx/route_math.dart';
import 'package:atlix/services/hike_track_service.dart';
import 'package:atlix/services/measure_controller.dart';
import 'package:atlix/services/off_route_alert.dart';
import 'package:atlix/services/trip_service.dart';
import 'package:atlix/services/units.dart';
import 'package:atlix/widgets/trip/trip_hud.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:hive/hive.dart';

class _FakeLocation implements HikeLocationSource {
  final controller = StreamController<Position>.broadcast();
  String? error;

  @override
  Future<String?> ensureReady() async => error;

  @override
  Stream<Position> positions() => controller.stream;

  void send(double lat, double lon, {double alt = 100}) => controller.add(
    Position(
      latitude: lat,
      longitude: lon,
      timestamp: DateTime.now(),
      accuracy: 5,
      altitude: alt,
      altitudeAccuracy: 3,
      heading: 0,
      headingAccuracy: 0,
      speed: 1,
      speedAccuracy: 0,
    ),
  );
}

/// A straight route north along lon 0 (~1.1 km).
GpxRoute _route({String id = 'r1'}) => GpxRoute(
  id: id,
  name: 'Ridge',
  segments: const [
    [
      GpxPoint(lat: 0, lon: 0, elevationMeters: 100),
      GpxPoint(lat: 0.005, lon: 0, elevationMeters: 150),
      GpxPoint(lat: 0.01, lon: 0, elevationMeters: 120),
    ],
  ],
  importedAt: DateTime(2026, 12, 1),
);

/// Longitude offset of about [m] meters at the equator.
double _east(double m) => m / 111320.0;

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('atlix_trip_route_');
    Hive.init(dir.path);
  });

  tearDown(() async {
    await Hive.close();
    dir.deleteSync(recursive: true);
  });

  group('Trip routeIds', () {
    final trip = Trip(id: 't', name: 'Elk camp', startDate: DateTime(2026, 9));

    test('old saved trips without routeIds load with an empty list', () {
      final t = Trip.fromJson({
        'id': 'x',
        'name': 'Old',
        'startDate': '2026-01-01T00:00:00.000',
        'hikeIds': ['h'],
        'waypointIds': ['w'],
      });
      expect(t.routeIds, isEmpty);
      expect(t.hikeIds, ['h']);
    });

    test('routeIds round-trip and de-duplicate', () {
      final t = trip.withRoute('r1').withRoute('r1').withRoute('r2');
      expect(t.routeIds, ['r1', 'r2']);
      expect(Trip.fromJson(t.toJson()), t);
      expect(t.withoutRoute('r1').routeIds, ['r2']);
      expect(t, isNot(trip));
    });

    test('TripService attaches routes and syncs waypoint trips', () async {
      final service = TripService();
      final a = await service.create(name: 'A', startDate: DateTime(2026));
      final b = await service.create(name: 'B', startDate: DateTime(2025));
      await service.attachRoute(a.id, 'r1');
      expect((await service.load(a.id))!.routeIds, ['r1']);
      await service.detachRoute(a.id, 'r1');
      expect((await service.load(a.id))!.routeIds, isEmpty);

      await service.setWaypointTrips('p1', {a.id, b.id});
      expect(await service.tripsForWaypoint('p1'), {a.id, b.id});
      await service.setWaypointTrips('p1', {b.id});
      expect((await service.load(a.id))!.waypointIds, isEmpty);
      expect((await service.load(b.id))!.waypointIds, ['p1']);
    });
  });

  group('Route builder (MeasureController plan mode)', () {
    final elevations = <String, double>{
      '0.0,0.0': 100,
      '0.0,0.01': 160,
      '0.0,0.02': 130,
    };
    MeasureController make() => MeasureController(
      elevationLookup: (lat, lon) async => elevations['$lat,$lon'],
    );

    test('add, undo, reverse, out & back, gain/loss', () async {
      final c = make()..start(mode: MeasureMode.plan);
      expect(c.isPlanning, isTrue);
      c.addPoint(0.0, 0.0);
      c.addPoint(0.0, 0.01);
      c.addPoint(0.0, 0.02);
      await Future<void>.delayed(Duration.zero);
      expect(c.elevationStatus, MeasureElevationStatus.ready);
      expect(c.elevationChange!.gainMeters, 60);
      expect(c.elevationChange!.lossMeters, 30);
      final oneWay = c.totalMeters;

      c.reverse();
      expect(c.points.first.lon, 0.02);
      expect(c.elevations.first, 130);
      expect(c.elevationChange!.gainMeters, 30);

      c.reverse();
      c.outAndBack();
      expect(c.points.length, 5);
      expect(c.points.last.lon, 0.0);
      expect(c.totalMeters, closeTo(oneWay * 2, 0.01));
      expect(c.elevationChange!.gainMeters, 90);
      expect(c.elevationChange!.lossMeters, 90);

      c.undo();
      expect(c.points.length, 4);
      c.dispose();
    });

    test('select, move and delete a vertex', () async {
      final c = make()..start(mode: MeasureMode.plan);
      c.addPoint(0.0, 0.0);
      c.addPoint(0.0, 0.01);
      final near = c.nearestPointIndex(0.0, 0.01 + _east(5), maxMeters: 20);
      expect(near, 1);
      expect(c.nearestPointIndex(0.0, 0.005, maxMeters: 20), isNull);
      c.select(near);
      expect(c.selectedIndex, 1);
      c.movePoint(1, 0.0, 0.02);
      expect(c.selectedIndex, isNull);
      expect(c.points[1].lon, 0.02);
      await Future<void>.delayed(Duration.zero);
      expect(c.elevations[1], 130);
      c.removePoint(0);
      expect(c.points.single.lon, 0.02);
      c.dispose();
    });

    test('saves as a GpxRoute and attaches it to the trip', () async {
      final trips = TripService();
      final trip = await trips.create(
        name: 'Elk camp',
        startDate: DateTime(2026),
      );
      final session = TripSessionCubit(trips: trips);
      await session.showOnMap(trip.id);
      final gpx = GpxRouteCubit(service: GpxRouteService());

      final c = make()
        ..start(mode: MeasureMode.plan, tripId: trip.id, tripName: trip.name);
      c.addPoint(0.0, 0.0);
      c.addPoint(0.0, 0.01);
      await Future<void>.delayed(Duration.zero);
      final now = DateTime(2026, 12, 11);
      expect(
        MeasureController.defaultRouteName(now, tripName: c.tripName),
        'Elk camp route',
      );
      expect(MeasureController.defaultRouteName(now), 'Route Dec 11');
      final route = c.toGpxRoute(id: 'new', name: ' ', now: now);
      expect(route.name, 'Elk camp route');
      expect(route.segments.single.map((p) => p.elevationMeters), [100, 160]);

      await gpx.saveRoute(route);
      expect(gpx.state.activeRouteId, 'new');
      expect((await GpxRouteService().loadAll()).single.id, 'new');
      await session.attachRoute(c.tripId!, route.id);
      expect((await trips.load(trip.id))!.routeIds, ['new']);
      expect(session.state.shownTrip!.routeIds, ['new']);
      await gpx.close();
      await session.close();
      c.dispose();
    });
  });

  group('Off-route alert', () {
    final t0 = DateTime(2026, 12, 11, 9);
    DateTime at(int s) => t0.add(Duration(seconds: s));
    const d = OffRouteDetector();

    test('below 50 m never alerts', () {
      var s = OffRouteStatus.idle;
      for (var i = 0; i < 10; i++) {
        s = d.step(s, 49.9, at(i));
      }
      expect(s.alerting, isFalse);
      expect(s.buzzCount, 0);
    });

    test('a single spike is debounced', () {
      var s = d.step(OffRouteStatus.idle, 80, at(0));
      expect(s.alerting, isFalse);
      s = d.step(s, 10, at(1));
      s = d.step(s, 80, at(2));
      expect(s.alerting, isFalse);
      expect(s.strikes, 1);
    });

    test('sustained >= 50 m triggers once, mute silences until back', () {
      var s = OffRouteStatus.idle;
      s = d.step(s, 50, at(0));
      s = d.step(s, 55, at(1));
      expect(s.alerting, isFalse);
      s = d.step(s, 62, at(2));
      expect(s.alerting, isTrue);
      expect(s.showBanner, isTrue);
      expect(s.buzzCount, 1);

      s = d.mute(s);
      expect(s.showBanner, isFalse);
      s = d.step(s, 90, at(120));
      expect(s.buzzCount, 1, reason: 'muted: no re-alert');
      s = d.step(s, 40, at(121));
      expect(s.alerting, isTrue, reason: 'hysteresis keeps it until < 35 m');

      s = d.step(s, 20, at(122));
      expect(s.alerting, isFalse);
      expect(s.muted, isFalse, reason: 'mute resets on return');
      s = d.step(s, 70, at(123));
      s = d.step(s, 70, at(124));
      s = d.step(s, 70, at(125));
      expect(s.showBanner, isTrue);
      expect(s.buzzCount, 2);
    });

    test('two fixes over 8 s also trigger; unmuted alert repeats', () {
      var s = d.step(OffRouteStatus.idle, 60, at(0));
      s = d.step(s, 60, at(9));
      expect(s.alerting, isTrue);
      s = d.step(s, 60, at(20));
      expect(s.buzzCount, 1);
      s = d.step(s, 60, at(60));
      expect(s.buzzCount, 2);
    });
  });

  group('TripSessionCubit', () {
    test('requests are one-shot', () {
      final c = TripSessionCubit(trips: TripService());
      final trip = Trip(id: 't', name: 'T', startDate: DateTime(2026));
      final r = c.request(TripMapAction.planRoute, trip: trip);
      expect(c.state.request, r);
      expect(r.tripName, 'T');
      c.consumeRequest(r.seq + 1);
      expect(c.state.request, isNotNull);
      c.consumeRequest(r.seq);
      expect(c.state.request, isNull);
      c.close();
    });

    test('follow route: progress, off-route alert, next waypoint', () {
      final c = TripSessionCubit(trips: TripService());
      final profile = RouteProfile.fromRoute(_route());
      c.beginSession(name: 'Ridge', routeId: 'r1', now: DateTime(2026));
      const wps = [
        TripWaypointRef('w1', 'Spring', 0.003, 0),
        TripWaypointRef('w2', 'Camp', 0.008, 0),
      ];
      final t0 = DateTime(2026, 12, 11, 9);
      c.reportPosition(0.001, 0, route: profile, waypoints: wps, now: t0);
      var s = c.state.session!;
      expect(s.progress!.offRouteMeters, closeTo(0, 0.5));
      expect(s.target!.label, 'Spring');
      expect(s.target!.distanceMeters, closeTo(222, 2));

      c.reportPosition(0.003, 0, route: profile, waypoints: wps, now: t0);
      expect(c.state.session!.visitedWaypointIds, {'w1'});
      expect(c.state.session!.target!.label, 'Camp');

      for (var i = 0; i < 3; i++) {
        c.reportPosition(
          0.004,
          _east(70),
          route: profile,
          waypoints: wps,
          now: t0.add(Duration(seconds: i + 1)),
        );
      }
      expect(c.state.offRoute.showBanner, isTrue);
      expect(c.state.offRoute.offRouteMeters, closeTo(70, 1));
      c.muteOffRoute();
      expect(c.state.offRoute.showBanner, isFalse);
      c.reportPosition(0.004, 0, route: profile, waypoints: wps, now: t0);
      expect(c.state.offRoute.alerting, isFalse);

      c.endSession();
      expect(c.state.session, isNull);
      c.close();
    });

    test('next target falls back to route end, then trailhead', () {
      final profile = RouteProfile.fromRoute(_route());
      expect(
        TripSessionCubit.nextTarget(0, 0, route: profile)!.label,
        'Route end',
      );
      final t = TripSessionCubit.nextTarget(
        0,
        0,
        trailhead: (lat: 0.001, lon: 0),
      )!;
      expect(t.label, 'Trailhead');
      expect(t.bearingDegrees, closeTo(0, 0.5));
      expect(TripSessionCubit.nextTarget(0, 0), isNull);
    });
  });

  group('Start Trip hike recording', () {
    test('hike started for a trip attaches to it when saved', () async {
      final trips = TripService();
      final trip = await trips.create(name: 'Elk', startDate: DateTime(2026));
      final loc = _FakeLocation();
      final hikes = HikeTrackService();
      final cubit = HikeTrackCubit(
        service: hikes,
        tripService: trips,
        location: loc,
      );
      await cubit.start(tripId: trip.id);
      expect(cubit.state, isA<HikeTrackRecording>());
      expect(cubit.linkedTripId, trip.id);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      loc.send(0, 0);
      loc.send(0.001, 0, alt: 110);
      await Future<void>.delayed(Duration.zero);
      expect(
        (cubit.state as HikeTrackRecording).distanceMeters,
        greaterThan(100),
      );

      cubit.stop();
      final stopped = cubit.state as HikeTrackStopped;
      expect(stopped.tripId, trip.id);
      await cubit.save('Morning');
      expect(cubit.state, isA<HikeTrackIdle>());
      expect(cubit.linkedTripId, isNull);
      expect((await trips.load(trip.id))!.hikeIds, [stopped.track.id]);
      expect((await hikes.loadAll()).single.name, 'Morning');
      await cubit.close();
      await loc.controller.close();
    });

    test('hike without a trip is not attached; errors surface', () async {
      final trips = TripService();
      final trip = await trips.create(name: 'Elk', startDate: DateTime(2026));
      final loc = _FakeLocation()..error = 'Location off';
      final cubit = HikeTrackCubit(
        service: HikeTrackService(),
        tripService: trips,
        location: loc,
      );
      await cubit.start(tripId: trip.id);
      expect(cubit.state, const HikeTrackError('Location off'));
      loc.error = null;
      await cubit.start();
      cubit.stop();
      await cubit.save('');
      expect((await trips.load(trip.id))!.hikeIds, isEmpty);
      await cubit.close();
      await loc.controller.close();
    });
  });

  group('HUD readout uses Units', () {
    final session = ActiveTripSession(
      name: 'Ridge',
      startedAt: DateTime(2026),
      progress: const RouteProgress(
        distanceAlongMeters: 400,
        distanceToGoMeters: 1500,
        offRouteMeters: 3,
        remainingGainMeters: 30,
      ),
      target: const TripHudTarget('Camp', 250, 90),
    );
    const hike = HikeTrackRecording(
      points: [],
      distanceMeters: 1200,
      activeDurationSeconds: 3725,
      elevGainMeters: 100,
      elevLossMeters: 10,
    );

    test('metric', () {
      final r = TripHudReadout.from(Units.metric, session, hike);
      expect(r.elapsed, '1:02:05');
      expect(r.done, '1.2 km');
      expect(r.toGo, '1.5 km');
      expect(r.gain, '100 m');
      expect(r.gainLeft, '30 m');
      expect(r.target, 'Camp · 250 m · 90° E');
    });

    test('imperial', () {
      final r = TripHudReadout.from(Units.imperial, session, hike);
      expect(r.done, '0.7 mi');
      expect(r.gain, '328 ft');
      expect(r.target, 'Camp · 0.2 mi · 90° E');
    });
  });
  group('Plan Route close-vertex placement and selection', () {
    test('normal tap places vertex B right next to vertex A instead of selecting A', () {
      final c = MeasureController()..start(mode: MeasureMode.plan);
      c.handlePlanTap(45.0, -63.0, zoom: 14);
      expect(c.points.length, 1);
      // 3 meters (~0.3 pixels at zoom 14) away from vertex A: previously stolen
      // by the 24px selection tolerance. Must now place vertex B!
      c.handlePlanTap(45.00003, -63.0, zoom: 14);
      expect(c.points.length, 2);
      expect(c.selectedIndex, isNull);
    });

    test('long-press selects an existing vertex and next tap moves it', () {
      final c = MeasureController()..start(mode: MeasureMode.plan);
      c.handlePlanTap(45.0, -63.0, zoom: 14);
      c.handlePlanTap(45.00005, -63.0, zoom: 14);
      // Long-press right on vertex 0 selects it.
      expect(c.handlePlanLongPress(45.0, -63.0, zoom: 14), isTrue);
      expect(c.selectedIndex, 0);
      // Next tap moves vertex 0 instead of adding a third point.
      c.handlePlanTap(45.001, -63.001, zoom: 14);
      expect(c.points.length, 2);
      expect(c.points[0].lat, 45.001);
      expect(c.selectedIndex, isNull);
    });

    test('Edit point toggle selects a vertex by tap and cancels on empty tap', () {
      final c = MeasureController()..start(mode: MeasureMode.plan);
      c.handlePlanTap(45.0, -63.0, zoom: 14);
      c.toggleSelectingPoint();
      expect(c.isSelectingPoint, isTrue);

      // Tap far away cancels selection mode without adding a point.
      c.handlePlanTap(45.05, -63.05, zoom: 14);
      expect(c.isSelectingPoint, isFalse);
      expect(c.points.length, 1);

      // Toggle again and tap near vertex 0 -> selects it, next tap moves it.
      c.toggleSelectingPoint();
      c.handlePlanTap(45.00001, -63.0, zoom: 14);
      expect(c.selectedIndex, 0);
      expect(c.isSelectingPoint, isFalse);
      c.handlePlanTap(45.002, -63.002, zoom: 14);
      expect(c.points.length, 1);
      expect(c.points[0].lat, 45.002);
    });
  });

}
