import 'package:atlix/blocs/hike_track_cubit.dart';
import 'package:atlix/blocs/trip_session_cubit.dart';
import 'package:atlix/models/trip.dart';
import 'package:atlix/services/hike_track_service.dart';
import 'package:atlix/services/off_route_alert.dart';
import 'package:atlix/services/trip_service.dart';
import 'package:atlix/widgets/trip/trip_hud.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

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

final _trip = Trip(
  id: 't',
  name: "Reagan's",
  startDate: DateTime(2026, 12, 11),
  routeIds: const ['r1'],
);

Finder _k(String key) => find.byKey(ValueKey(key));

void main() {
  group('TripSessionState visibility rules', () {
    test('plain "Show on map" preview: one pill, no route bar', () {
      final s = TripSessionState(shownTrip: _trip);
      expect(s.showTripPreview, isTrue);
      expect(s.showRouteBar, isFalse);
      expect(s.showHudCard, isFalse);
      expect(s.showHudPill, isFalse);
    });

    test('active session: one big card, no badge, no route bar, no pill', () {
      final c = TripSessionCubit(trips: TripService());
      c.emit(TripSessionState(shownTrip: _trip));
      c.beginSession(name: "Reagan's", tripId: 't', routeId: 'r1');
      final s = c.state;
      expect(s.showHudCard, isTrue);
      expect(s.showHudPill, isFalse);
      expect(s.showTripPreview, isFalse);
      expect(s.showRouteBar, isFalse);
      c.close();
    });

    test('collapse shows only the pill; expand brings the card back', () {
      final c = TripSessionCubit(trips: TripService());
      c.beginSession(name: 'Ridge');
      c.collapseHud();
      expect(c.state.showHudCard, isFalse);
      expect(c.state.showHudPill, isTrue);
      c.expandHud();
      expect(c.state.showHudCard, isTrue);
      expect(c.state.showHudPill, isFalse);
      c.close();
    });

    test('collapse / expand are no-ops without a session; end resets', () {
      final c = TripSessionCubit(trips: TripService());
      c.collapseHud();
      expect(c.state.hudCollapsed, isFalse);
      c.beginSession(name: 'Ridge');
      c.collapseHud();
      c.endSession();
      expect(c.state.session, isNull);
      expect(c.state.hudCollapsed, isFalse);
      expect(c.state.showHudPill, isFalse);
      // A new session always opens on the big card.
      c.beginSession(name: 'Again');
      expect(c.state.showHudCard, isTrue);
      c.close();
    });
  });

  group('trip HUD layer', () {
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

    testWidgets('preview only: one preview pill, no route bar, no HUD', (
      tester,
    ) async {
      session.emit(TripSessionState(shownTrip: _trip));
      await pump(tester);
      expect(_k('trip-preview-pill'), findsOneWidget);
      expect(_k('route-bar'), findsNothing);
      expect(_k('trip-hud'), findsNothing);
      expect(_k('trip-hud-pill'), findsNothing);
      // Sits below the profile / weather row, never over it.
      expect(
        tester.getTopLeft(_k('trip-preview-pill')).dy,
        greaterThanOrEqualTo(82),
      );
    });

    testWidgets('active session shows only the big card', (tester) async {
      session.emit(TripSessionState(shownTrip: _trip));
      await pump(tester);
      hike.setState(_recording);
      session.beginSession(
        name: "Reagan's",
        tripId: 't',
        routeId: 'r1',
        now: DateTime.now(),
      );
      await tester.pump();
      expect(_k('trip-hud'), findsOneWidget);
      expect(_k('trip-hud-pill'), findsNothing);
      expect(_k('trip-preview-pill'), findsNothing);
      expect(_k('route-bar'), findsNothing);
      expect(tester.getTopLeft(_k('trip-hud')).dy, greaterThanOrEqualTo(82));
    });

    testWidgets('close collapses to the pill; tapping the pill reopens', (
      tester,
    ) async {
      await pump(tester);
      hike.setState(_recording);
      session.beginSession(name: "Reagan's", routeId: 'r1');
      await tester.pump();

      await tester.tap(_k('hud-collapse'));
      await tester.pump();
      expect(_k('trip-hud'), findsNothing);
      expect(_k('trip-hud-pill'), findsOneWidget);
      expect(find.textContaining('0 ft'), findsOneWidget);
      expect(find.textContaining('0:00:45'), findsOneWidget);
      expect(session.state.session, isNotNull);
      // Still only the one card: no route bar comes back either.
      expect(_k('route-bar'), findsNothing);

      await tester.tap(_k('trip-hud-pill'));
      await tester.pump();
      expect(_k('trip-hud'), findsOneWidget);
      expect(_k('trip-hud-pill'), findsNothing);
    });

    testWidgets('Finish (flag) clears the card and the pill', (tester) async {
      await pump(tester);
      hike.setState(_recording);
      session.beginSession(name: "Reagan's", routeId: 'r1');
      await tester.pump();
      await tester.tap(_k('hud-finish'));
      await tester.pump();
      expect(_k('trip-hud'), findsNothing);
      expect(_k('trip-hud-pill'), findsNothing);
      expect(session.state.session, isNull);
      expect(_k('route-bar'), findsOneWidget);
    });

    testWidgets('follow without recording: Stop ends it, close minimizes', (
      tester,
    ) async {
      await pump(tester);
      session.beginSession(name: 'Ridge', routeId: 'r1');
      await tester.pump();
      expect(_k('hud-end'), findsOneWidget);
      expect(_k('hud-finish'), findsNothing);

      // Minimize then reopen, the session survives.
      await tester.tap(_k('hud-collapse'));
      await tester.pump();
      expect(_k('trip-hud-pill'), findsOneWidget);
      await tester.tap(_k('trip-hud-pill'));
      await tester.pump();
      expect(_k('trip-hud'), findsOneWidget);

      await tester.tap(_k('hud-end'));
      await tester.pump();
      expect(_k('trip-hud'), findsNothing);
      expect(_k('trip-hud-pill'), findsNothing);
      expect(session.state.session, isNull);
    });

    testWidgets('gain stays on one line with a "left" sub-label', (
      tester,
    ) async {
      await pump(tester);
      hike.setState(_recording);
      session.beginSession(name: "Reagan's", routeId: 'r1');
      session.emit(
        session.state.copyWith(
          session: () => session.state.session!.copyWith(
            target: () => const TripHudTarget('Route end', 190, 240),
          ),
        ),
      );
      await tester.pump();
      final gain = tester.getSize(_k('hud-gain'));
      expect(gain.height, lessThan(22)); // one 14 pt line
    });

    testWidgets('off-route banner still shows while minimized', (tester) async {
      await pump(tester);
      session.beginSession(name: 'Ridge', routeId: 'r1');
      session.collapseHud();
      session.emit(
        session.state.copyWith(
          offRoute: const OffRouteStatus(alerting: true, offRouteMeters: 62.5),
        ),
      );
      await tester.pump();
      expect(_k('trip-hud'), findsNothing);
      expect(_k('trip-hud-pill'), findsOneWidget);
      expect(_k('off-route-banner'), findsOneWidget);
    });
  });
}
