import 'dart:async';

import 'package:atlix/blocs/hike_track_cubit.dart';
import 'package:atlix/blocs/shown_hike_cubit.dart';
import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/models/hike_track.dart';
import 'package:atlix/screens/hike_summary_screen.dart';
import 'package:atlix/services/units.dart';
import 'package:atlix/services/units_service.dart';
import 'package:atlix/services/hike_calorie_calculator.dart';
import 'package:atlix/services/hike_track_service.dart';
import 'package:geolocator/geolocator.dart';
import 'package:atlix/widgets/shown_hike_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

HikeTrack _hike({
  String id = 'h1',
  String name = 'Ridge Loop',
  double? kcal,
}) => HikeTrack(
  id: id,
  name: name,
  points: [
    HikePoint(
      lat: 45.0,
      lon: -63.0,
      altitudeMeters: 10,
      timestamp: DateTime(2026, 12, 12, 9),
    ),
    HikePoint(
      lat: 45.01,
      lon: -63.01,
      altitudeMeters: 40,
      timestamp: DateTime(2026, 12, 12, 10),
    ),
  ],
  startTime: DateTime(2026, 12, 12, 9),
  endTime: DateTime(2026, 12, 12, 10),
  totalDistanceMeters: 5000,
  activeDurationSeconds: 3600,
  elevationGainMeters: 30,
  elevationLossMeters: 0,
  caloriesKcal: kcal,
);

Finder _k(String key) => find.byKey(ValueKey(key));

void main() {
  group('ShownHikeCubit', () {
    late ShownHikeCubit cubit;
    setUp(() => cubit = ShownHikeCubit());
    tearDown(() => cubit.close());

    test('starts with nothing shown', () {
      expect(cubit.track, isNull);
      expect(cubit.isShown('h1'), isFalse);
    });

    test('show / hide, one hike at a time', () {
      cubit.show(_hike());
      expect(cubit.isShown('h1'), isTrue);
      cubit.show(_hike(id: 'h2'));
      expect(cubit.isShown('h1'), isFalse);
      expect(cubit.isShown('h2'), isTrue);
      cubit.hide();
      expect(cubit.track, isNull);
    });

    test('hide with nothing shown emits nothing', () async {
      final states = <ShownHikeState>[];
      final sub = cubit.stream.listen(states.add);
      cubit.hide();
      await Future<void>.delayed(Duration.zero);
      expect(states, isEmpty);
      await sub.cancel();
    });

    test('refresh updates the shown hike (a rename) and emits', () async {
      cubit.show(_hike());
      final states = <ShownHikeState>[];
      final sub = cubit.stream.listen(states.add);
      cubit.refresh(_hike().withName('Summit'));
      await Future<void>.delayed(Duration.zero);
      expect(cubit.track!.name, 'Summit');
      expect(states, hasLength(1));
      await sub.cancel();
    });

    test('refresh ignores a hike that is not shown', () {
      cubit.show(_hike());
      cubit.refresh(_hike(id: 'other', name: 'Other'));
      expect(cubit.track!.name, 'Ridge Loop');
      cubit.hide();
      cubit.refresh(_hike());
      expect(cubit.track, isNull);
    });

    test('removeIfDeleted only clears the matching hike', () {
      cubit.show(_hike());
      cubit.removeIfDeleted('other');
      expect(cubit.isShown('h1'), isTrue);
      cubit.removeIfDeleted('h1');
      expect(cubit.track, isNull);
    });
  });

  group('HikeSummaryScreen Show / Remove button', () {
    late ShownHikeCubit shown;
    setUp(() => shown = ShownHikeCubit());
    tearDown(() => shown.close());

    Future<void> pumpScreen(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        BlocProvider.value(
          value: shown,
          child: MaterialApp(
            home: Navigator(
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (ctx) => Scaffold(
                  body: TextButton(
                    key: const ValueKey('open'),
                    onPressed: () => Navigator.of(ctx).push(
                      MaterialPageRoute<void>(
                        builder: (_) => HikeSummaryScreen(
                          track: _hike(),
                          viewOnly: true,
                          mapOverride: const SizedBox.expand(),
                          journalLoader: (_) async => const [],
                        ),
                      ),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(_k('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('Show on Main Map shows the hike and returns to the map', (
      tester,
    ) async {
      await pumpScreen(tester);
      expect(find.text('Show on map'), findsOneWidget);
      expect(find.text('Remove from Map'), findsNothing);

      await tester.tap(_k('shown-hike-button'));
      await tester.pumpAndSettle();

      expect(shown.isShown('h1'), isTrue);
      // Popped back to the first route (no summary screen left).
      expect(find.byType(HikeSummaryScreen), findsNothing);
      expect(_k('open'), findsOneWidget);
    });

    testWidgets('already shown: button reads Remove from Map and hides it', (
      tester,
    ) async {
      shown.show(_hike());
      await pumpScreen(tester);
      expect(find.text('Remove from Map'), findsOneWidget);
      expect(find.text('Show on map'), findsNothing);

      await tester.tap(_k('shown-hike-button'));
      await tester.pump();

      expect(shown.track, isNull);
      expect(find.byType(HikeSummaryScreen), findsOneWidget);
      await tester.pump();
      expect(find.text('Show on map'), findsOneWidget);
      expect(find.text('Hike removed from map'), findsOneWidget);
    });
  });

  group('ShownHikeCardLayer', () {
    late ShownHikeCubit shown;
    var fits = 0;
    var backs = 0;
    setUp(() {
      shown = ShownHikeCubit();
      fits = 0;
      backs = 0;
    });
    tearDown(() => shown.close());

    Future<void> pumpCard(
      WidgetTester tester, {
      Units? units,
      Size size = const Size(390, 844),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final unitsCubit = UnitsCubit(
        UnitsService(),
        countryCode: units == Units.imperial ? 'US' : 'CA',
      );
      addTearDown(unitsCubit.close);
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider.value(value: shown),
            BlocProvider.value(value: unitsCubit),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  ShownHikeCardLayer(
                    bottom: 90,
                    onFit: () => fits++,
                    onBack: () => backs++,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('nothing shown: no card', (tester) async {
      await pumpCard(tester);
      expect(_k('shown-hike-card'), findsNothing);
    });

    testWidgets('shows name, Back, X and the four stats (metric)', (
      tester,
    ) async {
      shown.show(_hike(kcal: 412.4));
      await pumpCard(tester);
      expect(_k('shown-hike-card'), findsOneWidget);
      expect(find.text('Ridge Loop'), findsOneWidget);
      expect(find.text('Back'), findsOneWidget);
      expect(_k('shown-hike-close'), findsOneWidget);
      expect(tester.widget<Text>(_k('shown-hike-duration')).data, '1:00:00');
      expect(tester.widget<Text>(_k('shown-hike-distance')).data, '5.00 km');
      expect(
        tester.widget<Text>(_k('shown-hike-elevation')).data,
        '↑30 m ↓0 m',
      );
      expect(tester.widget<Text>(_k('shown-hike-calories')).data, '412 kcal');
      expect(tester.takeException(), isNull);
    });

    testWidgets('stats follow imperial units', (tester) async {
      shown.show(_hike(kcal: 412.4));
      await pumpCard(tester, units: Units.imperial);
      expect(tester.widget<Text>(_k('shown-hike-distance')).data, '3.11 mi');
      expect(
        tester.widget<Text>(_k('shown-hike-elevation')).data,
        '↑98 ft ↓0 ft',
      );
    });

    testWidgets('legacy hike without stored calories shows an estimate', (
      tester,
    ) async {
      final legacy = _hike();
      expect(legacy.caloriesKcal, isNull);
      shown.show(legacy);
      await pumpCard(tester);
      final text = tester.widget<Text>(_k('shown-hike-calories')).data!;
      expect(text, endsWith(' kcal'));
      expect(text, isNot('-- kcal'));
      expect(
        HikeCalorieCalculator.formatKcal(null),
        '-- kcal',
      );
    });

    testWidgets('small phone width does not overflow', (tester) async {
      shown.show(_hike(name: 'A very long saved hike name for overflow'));
      await pumpCard(tester, size: const Size(320, 640));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a rename or calorie recalculation updates the card', (
      tester,
    ) async {
      shown.show(_hike(kcal: 400));
      await pumpCard(tester);
      shown.refresh(_hike(kcal: 455).withName('Summit'));
      await tester.pump();
      expect(find.text('Summit'), findsOneWidget);
      expect(tester.widget<Text>(_k('shown-hike-calories')).data, '455 kcal');
    });

    testWidgets('Back opens the hike page, body re-fits, X removes the hike', (
      tester,
    ) async {
      shown.show(_hike());
      await pumpCard(tester);

      await tester.tap(_k('shown-hike-back'));
      expect(backs, 1);
      expect(shown.isShown('h1'), isTrue);

      await tester.tap(_k('shown-hike-fit'));
      expect(fits, 1);
      expect(shown.isShown('h1'), isTrue);

      await tester.tap(_k('shown-hike-close'));
      await tester.pump();
      expect(shown.track, isNull);
      expect(_k('shown-hike-card'), findsNothing);
    });
  });

  test('saved hike overlay colour differs from the live recording track', () {
    // The live hike track line and dots are teal (_hiking.dart).
    expect(shownHikeOverlayColor, isNot(Colors.teal));
    expect(shownHikeOverlayColor, Colors.orange);
  });

  test('showing and closing a saved hike leaves a recording hike alone', () async {
    final location = _FakeLocationSource();
    final hikes = HikeTrackCubit(
      service: HikeTrackService(),
      location: location,
    );
    addTearDown(() async {
      await hikes.close();
      await location.close();
    });
    await hikes.start();
    expect(hikes.state, isA<HikeTrackRecording>());

    final shown = ShownHikeCubit();
    addTearDown(shown.close);
    shown.show(_hike());
    expect(shown.isShown('h1'), isTrue);
    expect(hikes.state, isA<HikeTrackRecording>());

    // X on the card / Remove from Map.
    shown.hide();
    expect(shown.track, isNull);
    expect(hikes.state, isA<HikeTrackRecording>());
  });
}

class _FakeLocationSource implements HikeLocationSource {
  final _ctrl = StreamController<Position>.broadcast();

  Future<void> close() => _ctrl.close();

  @override
  Future<String?> ensureReady() async => null;

  @override
  Stream<Position> positions() => _ctrl.stream;
}
