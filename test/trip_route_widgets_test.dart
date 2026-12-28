import 'package:atlix/blocs/hike_track_cubit.dart';
import 'package:atlix/blocs/trip_session_cubit.dart';
import 'package:atlix/models/trip.dart';
import 'package:atlix/screens/trip_detail_screen.dart';
import 'package:atlix/services/measure_controller.dart';
import 'package:atlix/services/off_route_alert.dart';
import 'package:atlix/services/trip_service.dart';
import 'package:atlix/widgets/toolbar_sheets.dart';
import 'package:atlix/widgets/trip/route_builder_panel.dart';
import 'package:atlix/widgets/trip/trip_hud.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory trips so widget tests need no Hive.
class _MemoryTrips extends TripService {
  final Map<String, Trip> trips = {};

  @override
  Future<List<Trip>> loadAll() async => trips.values.toList();

  @override
  Future<Trip?> load(String id) async => trips[id];

  @override
  Future<void> save(Trip trip) async => trips[trip.id] = trip;
}

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  group('Trip Detail map actions', () {
    late _MemoryTrips service;
    late TripSessionCubit session;
    final nav = GlobalKey<NavigatorState>();

    setUp(() {
      service = _MemoryTrips();
      service.trips['t'] = Trip(
        id: 't',
        name: 'Elk camp',
        startDate: DateTime(2026, 9, 1),
      );
      session = TripSessionCubit(trips: service);
    });

    tearDown(() => session.close());

    Future<void> open(WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 932));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        BlocProvider.value(
          value: session,
          child: MaterialApp(
            navigatorKey: nav,
            home: const Scaffold(body: Text('map')),
          ),
        ),
      );
      nav.currentState!.push(
        MaterialPageRoute(
          builder: (_) => TripDetailScreen(
            tripId: 't',
            service: service,
            sources: TripLinkSources(
              hikes: () async => const [],
              waypoints: () async => const [],
              offlineRegions: () async => const [],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows Start Trip, Show on map, Add waypoint, Plan route', (
      tester,
    ) async {
      await open(tester);
      expect(find.byKey(const ValueKey('trip-start')), findsOneWidget);
      expect(find.text('Start Trip'), findsOneWidget);
      expect(find.byKey(const ValueKey('trip-show-on-map')), findsOneWidget);
      expect(find.text('Add waypoint on map'), findsOneWidget);
      expect(find.text('Plan route'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('trip-show-on-map')));
      await tester.pumpAndSettle();
      expect(session.state.shownTrip?.id, 't');
      await tester.tap(find.byKey(const ValueKey('trip-show-on-map')));
      await tester.pumpAndSettle();
      expect(session.state.shownTrip, isNull);
    });

    for (final (key, action) in [
      ('trip-plan-route', TripMapAction.planRoute),
      ('trip-add-waypoint', TripMapAction.placeWaypoint),
      ('trip-start', TripMapAction.start),
    ]) {
      testWidgets('$key asks the map and returns to it', (tester) async {
        await open(tester);
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
        expect(session.state.request?.action, action);
        expect(session.state.request?.tripId, 't');
        expect(session.state.request?.tripName, 'Elk camp');
        expect(find.text('map'), findsOneWidget);
        expect(find.byType(TripDetailScreen), findsNothing);
      });
    }

    testWidgets('Places tab lists the trip routes', (tester) async {
      service.trips['t'] = service.trips['t']!.withRoute('r1');
      await open(tester);
      expect(find.text('Start Trip · Follow Route'), findsOneWidget);
      await tester.tap(find.text('Places'));
      await tester.pumpAndSettle();
      expect(find.text('Routes'), findsOneWidget);
    });
  });

  testWidgets('Hike menu offers Plan Route', (tester) async {
    var planned = 0;
    await tester.binding.setSurfaceSize(const Size(430, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _wrap(
        HikeMenuSheet(
          isPro: true,
          onStart: () {},
          onSaved: () {},
          onUpgrade: () {},
          onPlanRoute: () => planned++,
        ),
      ),
    );
    await tester.tap(find.text('Plan Route'));
    expect(planned, 1);
  });

  testWidgets('route builder panel: undo, reverse, out & back, save', (
    tester,
  ) async {
    final c = MeasureController(
      elevationLookup: (lat, lon) async => lon * 1000,
    );
    var saved = 0, closed = 0;
    await tester.pumpWidget(
      _wrap(
        RouteBuilderPanel(
          controller: c,
          onSave: () => saved++,
          onClose: () => closed++,
        ),
      ),
    );
    c.start(mode: MeasureMode.plan, tripName: 'Elk camp');
    await tester.pump();
    expect(find.text('Plan route · Elk camp'), findsOneWidget);
    expect(find.text('Tap the map to add route points'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('route-save')));
    expect(saved, 0, reason: 'needs two points');

    c.addPoint(0, 0);
    c.addPoint(0, 0.01);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('route-readout')), findsOneWidget);
    expect(find.textContaining('↑ 33 ft'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('route-reverse')));
    await tester.pump();
    expect(c.points.first.lon, 0.01);

    await tester.tap(find.byKey(const ValueKey('route-out-back')));
    await tester.pump();
    expect(c.points.length, 3);
    expect(c.points.last.lon, 0.01);

    await tester.tap(find.byKey(const ValueKey('route-undo')));
    await tester.pump();
    expect(c.points.length, 2);

    c.select(0);
    await tester.pump();
    expect(find.textContaining('Point 1 selected'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('route-delete-point')));
    await tester.pump();
    expect(c.points.length, 1);

    c.addPoint(0, 0.02);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('route-save')));
    await tester.tap(find.byKey(const ValueKey('route-close')));
    expect(saved, 1);
    expect(closed, 1);
    c.dispose();
  });

  testWidgets('route name dialog returns the typed name', (tester) async {
    String? result = 'unset';
    await tester.pumpWidget(
      _wrap(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                result = await showRouteNameDialog(context, 'Elk camp route'),
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.text('Elk camp route'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('route-name')), 'Ridge');
    await tester.tap(find.byKey(const ValueKey('route-name-save')));
    await tester.pumpAndSettle();
    expect(result, 'Ridge');
  });

  testWidgets('off-route banner shows distance and mutes', (tester) async {
    var muted = 0;
    const alerting = OffRouteStatus(alerting: true, offRouteMeters: 62.5);
    await tester.pumpWidget(
      _wrap(OffRouteBanner(status: alerting, onMute: () => muted++)),
    );
    expect(find.text('205 ft off route'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('off-route-mute')));
    expect(muted, 1);

    await tester.pumpWidget(
      _wrap(
        OffRouteBanner(
          status: const OffRouteDetector().mute(alerting),
          onMute: () {},
        ),
      ),
    );
    expect(find.byKey(const ValueKey('off-route-banner')), findsNothing);
  });

  testWidgets('trip HUD shows stats and controls', (tester) async {
    var paused = 0, finished = 0, ended = 0, collapsed = 0;
    final session = ActiveTripSession(
      name: 'Elk camp',
      startedAt: DateTime(2026),
      target: const TripHudTarget('Spring', 100, 180),
    );
    await tester.pumpWidget(
      _wrap(
        TripHud(
          session: session,
          hike: const HikeTrackRecording(
            points: [],
            distanceMeters: 1609.344,
            activeDurationSeconds: 65,
            elevGainMeters: 30.48,
            elevLossMeters: 0,
          ),
          onPause: () => paused++,
          onFinish: () => finished++,
          onEnd: () => ended++,
          onCollapse: () => collapsed++,
        ),
      ),
    );
    expect(find.text('Elk camp'), findsOneWidget);
    expect(find.text('0:01:05'), findsOneWidget);
    expect(find.text('1.0 mi'), findsOneWidget);
    expect(find.text('100 ft'), findsOneWidget);
    expect(find.text('Spring · 328 ft · 180° S'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('hud-pause')));
    await tester.tap(find.byKey(const ValueKey('hud-finish')));
    // While recording, Flag finishes the hike; there is no separate Stop.
    expect(find.byKey(const ValueKey('hud-end')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('hud-collapse')));
    expect([paused, finished, ended, collapsed], [1, 1, 0, 1]);
  });
  testWidgets('route builder panel Edit point chip toggles selection mode', (
    tester,
  ) async {
    final c = MeasureController()..start(mode: MeasureMode.plan);
    await tester.pumpWidget(
      _wrap(
        RouteBuilderPanel(controller: c, onSave: () {}, onClose: () {}),
      ),
    );
    // No Edit point chip before any points are placed.
    expect(find.byKey(const ValueKey('route-edit-point')), findsNothing);

    c.addPoint(45.0, -63.0);
    await tester.pump();
    expect(find.byKey(const ValueKey('route-edit-point')), findsOneWidget);
    expect(find.text('Edit point'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('route-edit-point')));
    await tester.pump();
    expect(c.isSelectingPoint, isTrue);
    expect(find.text('Tap a point on the map to select it'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('route-edit-point')));
    await tester.pump();
    expect(c.isSelectingPoint, isFalse);
    c.dispose();
  });

}
