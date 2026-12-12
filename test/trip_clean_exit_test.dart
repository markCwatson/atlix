import 'dart:async';
import 'dart:io';

import 'package:atlix/blocs/gpx_route_cubit.dart';
import 'package:atlix/blocs/hike_track_cubit.dart';
import 'package:atlix/blocs/trip_session_cubit.dart';
import 'package:atlix/models/gpx_route.dart';
import 'package:atlix/models/trip.dart';
import 'package:atlix/services/gpx/gpx_route_service.dart';
import 'package:atlix/services/hike_track_service.dart';
import 'package:atlix/services/trip_service.dart';
import 'package:atlix/widgets/trip/trip_hud.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:hive/hive.dart';

class _FakeLocation implements HikeLocationSource {
  final controller = StreamController<Position>.broadcast();

  @override
  Future<String?> ensureReady() async => null;

  @override
  Stream<Position> positions() => controller.stream;
}

/// A hike cubit whose state tests can set directly (no GPS).
class _TestHike extends HikeTrackCubit {
  _TestHike() : super(service: HikeTrackService());
  void setState(HikeTrackState s) => emit(s);
}

const _recording = HikeTrackRecording(
  points: [],
  distanceMeters: 0,
  activeDurationSeconds: 45,
  elevGainMeters: 0,
  elevLossMeters: 0,
);

GpxRoute _route(String id) => GpxRoute(
  id: id,
  name: 'Ridge',
  segments: const [
    [
      GpxPoint(lat: 0, lon: 0, elevationMeters: 100),
      GpxPoint(lat: 0.01, lon: 0, elevationMeters: 120),
    ],
  ],
  importedAt: DateTime(2026, 12, 1),
);

final _trip = Trip(
  id: 't',
  name: "Reagan's",
  startDate: DateTime(2026, 12, 11),
  routeIds: const ['r1'],
);

Finder _k(String key) => find.byKey(ValueKey(key));

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 50));

void main() {
  // Real cubits and storage: what is left on the map after a trip ends.
  // The map screen draws exactly these three things from this state:
  //   bottom bar  = an active route AND [TripSessionState.showRouteBar]
  //   top pill    = [TripSessionState.showTripPreview]
  //   HUD         = [TripSessionState.showHudCard] / [showHudPill]
  group('clean exit (real cubits)', () {
    late Directory dir;
    late TripService trips;
    late GpxRouteCubit gpx;
    late TripSessionCubit session;
    late HikeTrackCubit hike;
    late _FakeLocation loc;
    late StreamSubscription<HikeTrackState> hikeSub;

    bool routeBar() =>
        gpx.state.activeRoute != null && session.state.showRouteBar;

    void expectCleanMap() {
      expect(routeBar(), isFalse, reason: 'bottom route bar');
      expect(session.state.showTripPreview, isFalse, reason: 'top trip pill');
      expect(session.state.showHudCard, isFalse);
      expect(session.state.showHudPill, isFalse);
      expect(session.state.session, isNull);
      expect(session.state.shownTrip, isNull, reason: 'trip preview line');
      expect(gpx.state.activeRoute, isNull, reason: 'red route line');
      expect(hike.state, isA<HikeTrackIdle>());
    }

    setUp(() {
      dir = Directory.systemTemp.createTempSync('atlix_clean_exit_');
      Hive.init(dir.path);
      trips = TripService();
      loc = _FakeLocation();
      gpx = GpxRouteCubit(service: GpxRouteService());
      session = TripSessionCubit(trips: trips, gpxRoutes: gpx);
      hike = HikeTrackCubit(
        service: HikeTrackService(),
        tripService: trips,
        location: loc,
      );
      // The same hook the map screen runs on every hike state.
      hikeSub = hike.stream.listen(session.onHikeState);
    });

    tearDown(() async {
      await hikeSub.cancel();
      if (hike.state is HikeTrackRecording || hike.state is HikeTrackPaused) {
        hike.discard();
      }
      await hike.close();
      await session.close();
      await gpx.close();
      await loc.controller.close();
      await Hive.close();
      dir.deleteSync(recursive: true);
    });

    /// What the map does for Start Trip: route active, trip shown, session
    /// on, hike recording.
    Future<Trip> startTrip() async {
      await gpx.saveRoute(_route('r1'));
      final trip = await trips.create(
        name: "Reagan's",
        startDate: DateTime(2026),
      );
      await trips.attachRoute(trip.id, 'r1');
      await gpx.activate('r1');
      await session.showOnMap(trip.id);
      session.beginSession(name: trip.name, tripId: trip.id, routeId: 'r1');
      await hike.start(tripId: trip.id);
      return trip;
    }

    test('Finish then Discard leaves a completely clean map', () async {
      await startTrip();
      // While running: just the one HUD card.
      expect(session.state.showHudCard, isTrue);
      expect(routeBar(), isFalse);
      expect(session.state.showTripPreview, isFalse);
      expect(gpx.state.activeRoute, isNotNull);

      hike.stop(); // the flag button
      await _settle();
      expect(hike.state, isA<HikeTrackStopped>());
      // The summary is open; the map behind it is already clean.
      expect(routeBar(), isFalse);
      expect(session.state.showTripPreview, isFalse);
      expect(session.state.session, isNull);
      expect(gpx.state.activeRoute, isNull);

      hike.discard(); // Discard in the summary
      await _settle();
      expectCleanMap();
    });

    test('Finish then Save attaches the hike and cleans the map', () async {
      final trip = await startTrip();
      hike.stop();
      await _settle();
      final hikeId = (hike.state as HikeTrackStopped).track.id;

      await hike.save('Morning');
      await _settle();
      expectCleanMap();
      expect((await trips.load(trip.id))!.hikeIds, [hikeId]);
    });

    test('discarding mid-hike also leaves a clean map', () async {
      await startTrip();
      hike.discard();
      await _settle();
      expectCleanMap();
    });

    test('Stop following a route (no recording) leaves a clean map', () async {
      await gpx.saveRoute(_route('r1'));
      await gpx.activate('r1');
      session.beginSession(name: 'Ridge', routeId: 'r1');
      expect(routeBar(), isFalse); // HUD only
      await session.endSession();
      expectCleanMap();
    });

    test(
      'a route activated by hand is not cleared by a route-less trip',
      () async {
        await gpx.saveRoute(_route('r1'));
        session.beginSession(name: 'No route trip');
        await session.endSession();
        expect(gpx.state.activeRouteId, 'r1');
        // It shows as the single bottom bar, with no trip chrome at all.
        expect(routeBar(), isTrue);
        expect(session.state.showTripPreview, isFalse);
        expect(session.state.showHudCard, isFalse);
      },
    );

    test('closing a standalone active route bar is clean', () async {
      await gpx.saveRoute(_route('r1'));
      expect(routeBar(), isTrue);
      await gpx.clearActive();
      expectCleanMap();
    });

    test('previewing a trip hides the route bar; closing restores a clean '
        'map', () async {
      await gpx.saveRoute(_route('r1'));
      final trip = await trips.create(
        name: "Reagan's",
        startDate: DateTime(2026),
      );
      await session.showOnMap(trip.id);
      expect(session.state.showTripPreview, isTrue);
      expect(routeBar(), isFalse, reason: 'never two bars at once');
      session.hideFromMap();
      await gpx.clearActive();
      expectCleanMap();
    });
  });

  group('trip chrome widgets', () {
    late TripSessionCubit session;
    late _TestHike hike;

    setUp(() {
      session = TripSessionCubit(trips: TripService());
      hike = _TestHike();
    });

    tearDown(() async {
      await session.close();
      await hike.close();
    });

    Future<void> pump(WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<TripSessionCubit>.value(value: session),
            BlocProvider<HikeTrackCubit>.value(value: hike),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  TripOverlayLayer(
                    top: 82,
                    onPause: () {},
                    onResume: () {},
                    onRecord: (_) {},
                    onFinish: () {
                      hike.setState(const HikeTrackIdle());
                      session.endSession();
                    },
                  ),
                  const Positioned(
                    top: 0,
                    right: 12,
                    child: Column(children: [TripHudPillSlot()]),
                  ),
                  Positioned(
                    left: 64,
                    right: 64,
                    bottom: 5,
                    child: TripRouteBarGate(
                      child: Container(
                        key: const ValueKey('route-bar'),
                        height: 40,
                        color: Colors.black,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('Show on map: one pill, no route bar stacked with it', (
      tester,
    ) async {
      session.emit(TripSessionState(shownTrip: _trip));
      await pump(tester);
      expect(_k('trip-preview-pill'), findsOneWidget);
      expect(find.text("Trip preview · Reagan's"), findsOneWidget);
      expect(find.text('Start'), findsOneWidget);
      expect(_k('route-bar'), findsNothing);
      expect(_k('trip-hud'), findsNothing);
      expect(_k('trip-hud-pill'), findsNothing);
      expect(find.textContaining('Trip:'), findsNothing);
    });

    testWidgets('close (x) clears the preview to a clean map', (tester) async {
      session.emit(TripSessionState(shownTrip: _trip));
      await pump(tester);
      await tester.tap(_k('trip-preview-close'));
      await tester.pump();
      expect(session.state.shownTrip, isNull);
      expect(_k('trip-preview-pill'), findsNothing);
      expect(_k('trip-hud'), findsNothing);
      // With nothing previewed the bottom bar gate is open again.
      expect(_k('route-bar'), findsOneWidget);
    });

    testWidgets('Start asks the map to start the trip, then only the HUD '
        'shows', (tester) async {
      session.emit(TripSessionState(shownTrip: _trip));
      await pump(tester);
      await tester.tap(_k('trip-preview-start'));
      await tester.pump();
      final req = session.state.request!;
      expect(req.action, TripMapAction.start);
      expect(req.tripId, 't');

      // The map answers the request by beginning the session.
      session.consumeRequest(req.seq);
      hike.setState(_recording);
      session.beginSession(name: "Reagan's", tripId: 't', routeId: 'r1');
      await tester.pump();
      expect(_k('trip-hud'), findsOneWidget);
      expect(_k('trip-preview-pill'), findsNothing);
      expect(_k('route-bar'), findsNothing);
    });

    testWidgets('HUD Stop leaves no pill, card or preview behind', (
      tester,
    ) async {
      session.emit(TripSessionState(shownTrip: _trip));
      await pump(tester);
      session.beginSession(name: "Reagan's", tripId: 't', routeId: 'r1');
      await tester.pump();
      expect(_k('hud-end'), findsOneWidget);
      await tester.tap(_k('hud-end'));
      await tester.pump();
      expect(_k('trip-hud'), findsNothing);
      expect(_k('trip-hud-pill'), findsNothing);
      expect(_k('trip-preview-pill'), findsNothing);
      expect(session.state.shownTrip, isNull);
      expect(session.state.session, isNull);
    });
  });
}
