import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:atlix/blocs/activity_profile_cubit.dart';
import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/models/activity_profile.dart';
import 'package:atlix/services/activity_profile_service.dart';
import 'package:atlix/services/units_service.dart';
import 'package:atlix/widgets/settings_sheet.dart';
import 'package:atlix/widgets/toolbar_sheets.dart';

void main() {
  settingsBackTests();
  group('ActivityProfile', () {
    test('labels and descriptions', () {
      expect(ActivityProfile.all.label, 'All');
      expect(ActivityProfile.hunting.label, 'Hunting');
      expect(ActivityProfile.hikingCamping.label, 'Hiking & Camping');
      for (final p in ActivityProfile.values) {
        expect(p.description, isNotEmpty);
        expect(p.description.contains('\n'), isFalse);
      }
    });

    test('ballistics and setback hidden only for Hiking & Camping', () {
      expect(ActivityProfile.all.showBallistics, isTrue);
      expect(ActivityProfile.all.showSetback, isTrue);
      expect(ActivityProfile.hunting.showBallistics, isTrue);
      expect(ActivityProfile.hunting.showSetback, isTrue);
      expect(ActivityProfile.hikingCamping.showBallistics, isFalse);
      expect(ActivityProfile.hikingCamping.showSetback, isFalse);
    });

    test('shared tools stay visible in every profile', () {
      const shared = [
        MapTool.land,
        MapTool.wind,
        MapTool.hike,
        MapTool.ai,
        MapTool.waypoints,
        MapTool.offlineMaps,
      ];
      for (final p in ActivityProfile.values) {
        for (final tool in shared) {
          expect(p.shows(tool), isTrue, reason: '${p.name} hides $tool');
        }
        expect(p.shows(MapTool.ballistics), p.showBallistics);
        expect(p.shows(MapTool.setback), p.showSetback);
      }
    });

    test('fromName falls back to all', () {
      expect(ActivityProfile.fromName('hunting'), ActivityProfile.hunting);
      expect(
        ActivityProfile.fromName('hikingCamping'),
        ActivityProfile.hikingCamping,
      );
      expect(ActivityProfile.fromName(null), ActivityProfile.all);
      expect(ActivityProfile.fromName('bogus'), ActivityProfile.all);
    });
  });

  group('persistence', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('atlix_hive_');
      Hive.init(dir.path);
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    test('defaults to all when nothing is saved', () async {
      expect(await ActivityProfileService().load(), ActivityProfile.all);
      final cubit = ActivityProfileCubit(ActivityProfileService());
      expect(cubit.state, ActivityProfile.all);
      await cubit.load();
      expect(cubit.state, ActivityProfile.all);
      await cubit.close();
    });

    test('select persists across a restart', () async {
      final cubit = ActivityProfileCubit(ActivityProfileService());
      await cubit.select(ActivityProfile.hikingCamping);
      expect(cubit.state, ActivityProfile.hikingCamping);
      await cubit.close();

      await Hive.close();
      Hive.init(dir.path);
      final reloaded = ActivityProfileCubit(ActivityProfileService());
      await reloaded.load();
      expect(reloaded.state, ActivityProfile.hikingCamping);
      final box = await Hive.openBox(ActivityProfileService.boxName);
      expect(box.get(ActivityProfileService.key), 'hikingCamping');
      await reloaded.close();
    });

    test('switching emits each new profile once', () async {
      final cubit = ActivityProfileCubit(ActivityProfileService());
      final emitted = <ActivityProfile>[];
      final sub = cubit.stream.listen(emitted.add);
      await cubit.select(ActivityProfile.hunting);
      await cubit.select(ActivityProfile.hunting); // no-op
      await cubit.select(ActivityProfile.hikingCamping);
      await cubit.select(ActivityProfile.all);
      await Future<void>.delayed(Duration.zero);
      expect(emitted, [
        ActivityProfile.hunting,
        ActivityProfile.hikingCamping,
        ActivityProfile.all,
      ]);
      await sub.cancel();
      await cubit.close();
    });
  });

  group('SettingsSheet', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('atlix_hive_');
      Hive.init(dir.path);
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    // A stand-in toolbar that reads the cubit like the map screen does.
    Widget toolbar(ActivityProfile p) => Column(
      children: [
        const Text('Land'),
        if (p.showSetback) const Text('Setback'),
        const Text('Wind'),
        const Text('Hike'),
        const Text('AI'),
        if (p.showBallistics) const Text('Weapon profile'),
      ],
    );

    testWidgets('lists the three profiles and switches in one tap', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(430, 932));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final cubit = ActivityProfileCubit(ActivityProfileService());
      addTearDown(cubit.close);
      final unitsCubit = UnitsCubit(UnitsService(), countryCode: 'US');
      addTearDown(unitsCubit.close);

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider.value(value: cubit),
            BlocProvider.value(value: unitsCubit),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: Builder(
              builder: (context) => Scaffold(
                body: Column(
                  children: [
                    BlocBuilder<ActivityProfileCubit, ActivityProfile>(
                      builder: (_, p) => toolbar(p),
                    ),
                    ElevatedButton(
                      onPressed: () => showToolbarSheet<void>(
                        context,
                        builder: (_) => SettingsSheet(
                          current: cubit.state,
                          onSelect: cubit.select,
                        ),
                      ),
                      child: const Text('settings'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Setback'), findsOneWidget);
      expect(find.text('Weapon profile'), findsOneWidget);

      await tester.tap(find.text('settings'));
      await tester.pumpAndSettle();
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('ACTIVITY PROFILE'), findsOneWidget);
      for (final p in ActivityProfile.values) {
        expect(find.text(p.label), findsOneWidget);
        expect(find.text(p.description), findsOneWidget);
      }
      // Current profile is marked.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('activity-all')),
          matching: find.byIcon(Icons.check_circle),
        ),
        findsOneWidget,
      );

      await tester.runAsync(() async {
        await tester.tap(find.text('Hiking & Camping'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pumpAndSettle();

      // Sheet closes, hunting-only tools disappear, shared tools stay.
      expect(find.text('ACTIVITY PROFILE'), findsNothing);
      expect(cubit.state, ActivityProfile.hikingCamping);
      expect(find.text('Setback'), findsNothing);
      expect(find.text('Weapon profile'), findsNothing);
      for (final t in ['Land', 'Wind', 'Hike', 'AI']) {
        expect(find.text(t), findsOneWidget);
      }

      // Reopen: Hiking & Camping is now the checked option.
      await tester.tap(find.text('settings'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('activity-hikingCamping')),
          matching: find.byIcon(Icons.check_circle),
        ),
        findsOneWidget,
      );
      await tester.runAsync(() async {
        await tester.tap(find.text('Hunting'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pumpAndSettle();
      expect(cubit.state, ActivityProfile.hunting);
      expect(find.text('Setback'), findsOneWidget);
      expect(find.text('Weapon profile'), findsOneWidget);
    });
  });
}

// Settings close affordances (Mark, 2026-12-27: Settings had no way out).
void settingsBackTests() {
  group('Settings sheet can be closed', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('atlix_hive_close_');
      Hive.init(dir.path);
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    Future<void> open(WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 932));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final cubit = ActivityProfileCubit(ActivityProfileService());
      addTearDown(cubit.close);
      final unitsCubit = UnitsCubit(UnitsService(), countryCode: 'US');
      addTearDown(unitsCubit.close);
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider.value(value: cubit),
            BlocProvider.value(value: unitsCubit),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => showToolbarSheet<void>(
                      context,
                      builder: (_) => SettingsSheet(
                        current: cubit.state,
                        onSelect: cubit.select,
                      ),
                    ),
                    child: const Text('open settings'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open settings'));
      await tester.pumpAndSettle();
      expect(find.text('ACTIVITY PROFILE'), findsOneWidget);
    }

    testWidgets('close button in the Settings title bar leaves Settings', (
      tester,
    ) async {
      await open(tester);
      final close = find.byKey(const Key('toolbar-sheet-close'));
      expect(close, findsOneWidget);
      expect(find.byTooltip('Close'), findsOneWidget);
      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(find.text('ACTIVITY PROFILE'), findsNothing);
      expect(find.text('open settings'), findsOneWidget);
    });

    testWidgets(
      'close button stays pinned and works after scrolling Settings to the '
      'bottom',
      (tester) async {
        await open(tester);
        final close = find.byKey(const Key('toolbar-sheet-close'));
        expect(close, findsOneWidget);
        final before = tester.getRect(close);

        final scrollable = find
            .descendant(
              of: find.byType(ToolbarSheetScaffold),
              matching: find.byType(Scrollable),
            )
            .first;
        final position = tester.state<ScrollableState>(scrollable).position;
        await tester.drag(scrollable, const Offset(0, -3000));
        await tester.pumpAndSettle();
        expect(
          position.pixels,
          greaterThan(0),
          reason: 'Settings content should have scrolled',
        );
        expect(position.pixels, position.maxScrollExtent);
        // The X did not scroll away with the content.
        expect(tester.getRect(close), before);
        expect(close.hitTestable(), findsOneWidget);
        // Full 48 pt tap target: tap near the bottom edge of the button.
        final rect = tester.getRect(close);
        await tester.tapAt(Offset(rect.center.dx, rect.bottom - 2));
        await tester.pumpAndSettle();
        expect(find.text('ACTIVITY PROFILE'), findsNothing);
        expect(find.text('open settings'), findsOneWidget);
      },
    );

    testWidgets('system back (Android back / predictive back) leaves Settings', (
      tester,
    ) async {
      await open(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('ACTIVITY PROFILE'), findsNothing);
      expect(find.text('open settings'), findsOneWidget);
    });

  });
}
