import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/models/gpx_route.dart';
import 'package:atlix/models/hike_track.dart';
import 'package:atlix/models/poi.dart';
import 'package:atlix/models/unit_system.dart';
import 'package:atlix/services/car/car_directions.dart';
import 'package:atlix/services/gpx/backtrack_route.dart';
import 'package:atlix/services/gpx/walk_in_route_planner.dart';
import 'package:atlix/services/measure_controller.dart';
import 'package:atlix/services/units_service.dart';
import 'package:atlix/services/waypoint_directions_service.dart';
import 'package:atlix/widgets/gpx/active_route_card.dart';

class _OfflineDirectionsService extends WaypointDirectionsService {
  @override
  Future<WaypointDirectionsRoute> fetchRoute({
    required double fromLat,
    required double fromLon,
    required double toLat,
    required double toLon,
    required String targetName,
    WaypointTravelMode mode = WaypointTravelMode.driving,
    DateTime? now,
  }) async {
    throw Exception('offline');
  }
}

class _FakeWalkingDirectionsService extends WaypointDirectionsService {
  final List<(double, double)> pts;
  _FakeWalkingDirectionsService(this.pts);

  @override
  Future<WaypointDirectionsRoute> fetchRoute({
    required double fromLat,
    required double fromLon,
    required double toLat,
    required double toLon,
    required String targetName,
    WaypointTravelMode mode = WaypointTravelMode.driving,
    DateTime? now,
  }) async {
    final carRoute = CarRoute(
      targetId: 'stand-1',
      distanceMeters: 500,
      durationSeconds: 400,
      geometry: pts,
      maneuvers: const [],
      endLat: pts.last.$1,
      endLon: pts.last.$2,
      offRoadMeters: 120,
      fetchedAt: DateTime(2026, 12, 30),
    );
    return WaypointDirectionsRoute.fromCarRoute(
      carRoute,
      targetName: targetName,
      targetLat: toLat,
      targetLon: toLon,
      originLat: fromLat,
      originLon: fromLon,
      mode: mode,
    );
  }
}

class _MemUnitsService extends UnitsService {
  @override
  Future<SavedUnits> load() async => (
    system: MeasurementSystem.imperial,
    temperature: TemperatureUnit.fahrenheit,
  );
  @override
  Future<void> save(MeasurementSystem system, TemperatureUnit temp) async {}
}

void main() {
  final stand = Poi(
    id: 'stand-1',
    typeId: 'tree_stand',
    name: 'Oak Ridge Stand',
    latitude: 44.6600,
    longitude: -63.5700,
    timestamp: DateTime(2026, 12, 30, 5, 30),
  );

  group('GpxRoute targetPoiId & isWalkIn migration', () {
    test('legacy route JSON without targetPoiId/isWalkIn loads safely', () {
      final legacy = <String, dynamic>{
        'id': 'r1',
        'name': 'Trail Loop',
        'segments': [
          [
            {'lat': 44.65, 'lon': -63.57},
            {'lat': 44.66, 'lon': -63.58},
          ],
        ],
        'waypoints': const [],
        'importedAt': '2026-10-01T06:00:00.000Z',
      };
      final route = GpxRoute.fromJson(legacy);
      expect(route.targetPoiId, isNull);
      expect(route.isWalkIn, isFalse);
      expect(route.toJson().containsKey('targetPoiId'), isFalse);
      expect(route.toJson().containsKey('isWalkIn'), isFalse);
    });

    test('walk-in route preserves targetPoiId and isWalkIn on round-trip', () {
      final route = WalkInRoutePlanner.toStandRoute(
        stand: stand,
        points: const [
          GpxPoint(lat: 44.65, lon: -63.57),
          GpxPoint(lat: 44.66, lon: -63.57),
        ],
      );
      expect(route.targetPoiId, 'stand-1');
      expect(route.isWalkIn, isTrue);
      expect(route.name, 'Walk-in: Oak Ridge Stand');
      final rt = GpxRoute.fromJson(route.toJson());
      expect(rt.targetPoiId, 'stand-1');
      expect(rt.isWalkIn, isTrue);
    });
  });

  group('WalkInRoutePlanner', () {
    test('falls back cleanly to direct woods line when offline', () async {
      final plan = await WalkInRoutePlanner.buildRoute(
        fromLat: 44.6500,
        fromLon: -63.5750,
        stand: stand,
        directionsService: _OfflineDirectionsService(),
      );
      expect(plan.usedWalkingDirections, isFalse);
      expect(plan.points.length, 2);
      expect(plan.points.first.lat, 44.6500);
      expect(plan.points.last.lat, stand.latitude);
      expect(plan.distanceMeters, greaterThan(1000));
    });

    test('uses walking directions trail points and appends final woods leg to stand', () async {
      final plan = await WalkInRoutePlanner.buildRoute(
        fromLat: 44.6500,
        fromLon: -63.5750,
        stand: stand,
        directionsService: _FakeWalkingDirectionsService(const [
          (44.6500, -63.5750),
          (44.6540, -63.5730),
          (44.6580, -63.5710),
        ]),
      );
      expect(plan.usedWalkingDirections, isTrue);
      expect(plan.points.length, 4);
      expect(plan.points.last.lat, stand.latitude);
      expect(plan.points.last.lon, stand.longitude);
    });
  });

  group('BacktrackRoute', () {
    test('reverses recorded hike points into a followable route offline', () {
      final track = HikeTrack(
        id: 'h1',
        name: 'Morning Walk-In',
        points: [
          HikePoint(
            lat: 44.6500,
            lon: -63.5750,
            altitudeMeters: 50,
            timestamp: DateTime(2026, 12, 30, 5, 30),
          ),
          HikePoint(
            lat: 44.6550,
            lon: -63.5720,
            altitudeMeters: 80,
            timestamp: DateTime(2026, 12, 30, 5, 45),
          ),
          HikePoint(
            lat: 44.6600,
            lon: -63.5700,
            altitudeMeters: 110,
            timestamp: DateTime(2026, 12, 30, 6, 0),
          ),
        ],
        startTime: DateTime(2026, 12, 30, 5, 30),
        endTime: DateTime(2026, 12, 30, 6, 0),
        totalDistanceMeters: 1200,
        activeDurationSeconds: 1800,
        elevationGainMeters: 60,
        elevationLossMeters: 0,
      );
      final route = BacktrackRoute.fromHike(track);
      expect(route, isNotNull);
      expect(route!.isWalkIn, isTrue);
      expect(route.name, 'Back-track: Morning Walk-In');
      expect(route.points.first.lat, 44.6600);
      expect(route.points.last.lat, 44.6500);
      expect(route.points.first.elevationMeters, 110);
    });

    test('returns null when hike has fewer than 2 points', () {
      expect(BacktrackRoute.fromPoints(const []), isNull);
    });
  });

  group('MeasureController walk-in seeding', () {
    test('seeds points and saves route linked to stand', () {
      final ctrl = MeasureController();
      ctrl.start(
        mode: MeasureMode.plan,
        targetPoiId: stand.id,
        targetPoiName: stand.displayName,
        initialPoints: const [
          GpxPoint(lat: 44.65, lon: -63.57, elevationMeters: 40),
          GpxPoint(lat: 44.66, lon: -63.57, elevationMeters: 95),
        ],
      );
      expect(ctrl.isPlanning, isTrue);
      expect(ctrl.targetPoiId, stand.id);
      expect(ctrl.points.length, 2);
      final saved = ctrl.toGpxRoute(
        id: 'r-walk',
        name: 'Walk-in: Oak Ridge',
        now: DateTime(2026, 12, 30),
      );
      expect(saved.targetPoiId, stand.id);
      expect(saved.isWalkIn, isTrue);
      ctrl.dispose();
    });
  });

  group('ActiveRouteCard red-light night mode & off-route readout', () {
    testWidgets('shows off-route distance and toggles red-light night mode', (
      tester,
    ) async {
      final walkIn = WalkInRoutePlanner.toStandRoute(
        stand: stand,
        points: const [
          GpxPoint(lat: 44.6500, lon: -63.5700),
          GpxPoint(lat: 44.6600, lon: -63.5700),
        ],
      );
      var night = false;
      final unitsCubit = UnitsCubit(_MemUnitsService());

      await tester.pumpWidget(
        BlocProvider.value(
          value: unitsCubit,
          child: StatefulBuilder(
            builder: (ctx, setState) => MaterialApp(
              theme: ThemeData.dark(),
              home: Scaffold(
                body: ActiveRouteCard(
                  route: walkIn,
                  visible: true,
                  // ~80 m east of the line
                  position: () => (44.6550, -63.5690),
                  onVisibleChanged: (_) {},
                  onClose: () {},
                  onDownload: () {},
                  nightMode: night,
                  onToggleNightMode: () => setState(() => night = !night),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('route-off-route-readout')), findsOneWidget);
      expect(find.textContaining('Off route'), findsOneWidget);
      expect(find.byKey(const Key('active-route-night-surface')), findsNothing);

      // Tap Night toggle -> switches to red-light night surface
      await tester.tap(find.byKey(const Key('route-night-mode-toggle')));
      await tester.pump();
      expect(find.byKey(const Key('active-route-night-surface')), findsOneWidget);
      expect(find.text('Night ON'), findsOneWidget);

      await unitsCubit.close();
    });
  });
}
