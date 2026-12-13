import 'package:atlix/blocs/shown_hike_cubit.dart';
import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/models/hike_track.dart';
import 'package:atlix/screens/hike_summary_screen.dart';
import 'package:atlix/services/units.dart';
import 'package:atlix/services/units_service.dart';
import 'package:atlix/widgets/shown_hike_pill.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

HikeTrack _hike({String id = 'h1', String name = 'Ridge Loop'}) => HikeTrack(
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
      expect(find.text('Show on Main Map'), findsOneWidget);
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
      expect(find.text('Show on Main Map'), findsNothing);

      await tester.tap(_k('shown-hike-button'));
      await tester.pump();

      expect(shown.track, isNull);
      expect(find.byType(HikeSummaryScreen), findsOneWidget);
      await tester.pump();
      expect(find.text('Show on Main Map'), findsOneWidget);
      expect(find.text('Hike removed from map'), findsOneWidget);
    });
  });

  group('ShownHikePillLayer', () {
    late ShownHikeCubit shown;
    var fits = 0;
    setUp(() {
      shown = ShownHikeCubit();
      fits = 0;
    });
    tearDown(() => shown.close());

    Future<void> pumpPill(WidgetTester tester, {Units? units}) async {
      final unitsCubit = UnitsCubit(
        UnitsService(),
        countryCode: units == Units.metric ? 'CA' : 'US',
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
                children: [ShownHikePillLayer(top: 82, onFit: () => fits++)],
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('nothing shown: no pill', (tester) async {
      await pumpPill(tester);
      expect(_k('shown-hike-pill'), findsNothing);
    });

    testWidgets('shows name and distance in the user units', (tester) async {
      shown.show(_hike());
      await pumpPill(tester, units: Units.metric);
      expect(find.textContaining('Ridge Loop · '), findsOneWidget);
      expect(find.textContaining('5.0 km'), findsOneWidget);
    });

    testWidgets('a rename updates the pill', (tester) async {
      shown.show(_hike());
      await pumpPill(tester);
      shown.refresh(_hike().withName('Summit'));
      await tester.pump();
      expect(find.textContaining('Summit · '), findsOneWidget);
    });

    testWidgets('tapping the body re-fits, the X removes the hike', (
      tester,
    ) async {
      shown.show(_hike());
      await pumpPill(tester);

      await tester.tap(_k('shown-hike-fit'));
      expect(fits, 1);
      expect(shown.isShown('h1'), isTrue);

      await tester.tap(_k('shown-hike-close'));
      await tester.pump();
      expect(shown.track, isNull);
      expect(_k('shown-hike-pill'), findsNothing);
    });
  });
}
