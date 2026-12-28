import 'dart:io';

import 'package:atlix/services/gps_hud_prefs.dart';
import 'package:atlix/services/low_power_prefs.dart';
import 'package:atlix/widgets/gps_hud.dart';
import 'package:atlix/widgets/low_power_indicator.dart';
import 'package:atlix/widgets/settings_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart' as geo;
import 'package:hive/hive.dart';

void main() {
  group('LowPowerTuning location settings', () {
    test('live map stream: 5 m normally, 20 m in Low Power Mode', () {
      final normal = LowPowerTuning.mapLocationSettings(false);
      final low = LowPowerTuning.mapLocationSettings(true);
      expect(normal.accuracy, geo.LocationAccuracy.high);
      expect(normal.distanceFilter, 5);
      expect(low.accuracy, geo.LocationAccuracy.high);
      expect(low.distanceFilter, 20);
    });

    test('hike stream on iOS keeps background flags, 2 m -> 15 m', () {
      final normal =
          LowPowerTuning.hikeLocationSettings(lowPower: false, android: false)
              as geo.AppleSettings;
      final low =
          LowPowerTuning.hikeLocationSettings(lowPower: true, android: false)
              as geo.AppleSettings;
      expect(normal.distanceFilter, 2);
      expect(low.distanceFilter, 15);
      for (final s in [normal, low]) {
        expect(s.accuracy, geo.LocationAccuracy.high);
        expect(s.allowBackgroundLocationUpdates, isTrue);
        expect(s.showBackgroundLocationIndicator, isTrue);
        expect(s.pauseLocationUpdatesAutomatically, isFalse);
        expect(s.activityType, geo.ActivityType.fitness);
      }
    });

    test('hike stream on Android keeps the foreground service, adds 10 s', () {
      final normal =
          LowPowerTuning.hikeLocationSettings(lowPower: false, android: true)
              as geo.AndroidSettings;
      final low =
          LowPowerTuning.hikeLocationSettings(lowPower: true, android: true)
              as geo.AndroidSettings;
      expect(normal.distanceFilter, 2);
      expect(normal.intervalDuration, isNull);
      expect(low.distanceFilter, 15);
      expect(low.intervalDuration, const Duration(seconds: 10));
      for (final s in [normal, low]) {
        expect(s.accuracy, geo.LocationAccuracy.high);
        expect(s.foregroundNotificationConfig, isNotNull);
        expect(s.foregroundNotificationConfig!.enableWakeLock, isTrue);
      }
    });

    test('GPS panel refresh is 5 s normally, 20 s in Low Power Mode', () {
      expect(
        LowPowerTuning.gpsHudRefreshInterval(false),
        const Duration(seconds: 5),
      );
      expect(
        LowPowerTuning.gpsHudRefreshInterval(true),
        const Duration(seconds: 20),
      );
    });

    test('compass throttle only applies in Low Power Mode', () {
      final t0 = DateTime(2026, 12, 28, 12);
      // Normal mode: every event is applied.
      expect(
        LowPowerTuning.shouldApplyCompass(
          lowPower: false,
          now: t0.add(const Duration(milliseconds: 20)),
          lastAppliedAt: t0,
          heading: 10.1,
          lastHeading: 10,
        ),
        isTrue,
      );
      // Low power: too soon.
      expect(
        LowPowerTuning.shouldApplyCompass(
          lowPower: true,
          now: t0.add(const Duration(milliseconds: 300)),
          lastAppliedAt: t0,
          heading: 40,
          lastHeading: 10,
        ),
        isFalse,
      );
      // Low power: after 1 s but barely moved.
      expect(
        LowPowerTuning.shouldApplyCompass(
          lowPower: true,
          now: t0.add(const Duration(seconds: 2)),
          lastAppliedAt: t0,
          heading: 11,
          lastHeading: 10,
        ),
        isFalse,
      );
      // Low power: after 1 s and moved enough (wrap-around past north).
      expect(
        LowPowerTuning.shouldApplyCompass(
          lowPower: true,
          now: t0.add(const Duration(seconds: 2)),
          lastAppliedAt: t0,
          heading: 2,
          lastHeading: 358,
        ),
        isTrue,
      );
      // First event always applies.
      expect(
        LowPowerTuning.shouldApplyCompass(
          lowPower: true,
          now: t0,
          lastAppliedAt: null,
          heading: 2,
          lastHeading: null,
        ),
        isTrue,
      );
    });
  });

  group('LowPowerPrefs persistence', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('atlix_low_power_');
      Hive.init(dir.path);
      LowPowerPrefs.instance.resetForTest();
    });

    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
      LowPowerPrefs.instance.resetForTest();
    });

    test('defaults to off, saves and reloads the choice', () async {
      final prefs = LowPowerPrefs.instance;
      await prefs.load();
      expect(prefs.enabled, isFalse);

      var notified = 0;
      prefs.addListener(() => notified++);
      await prefs.setEnabled(true);
      expect(prefs.enabled, isTrue);
      expect(notified, 1);
      final box = await Hive.openBox(LowPowerPrefs.boxName);
      expect(box.get(LowPowerPrefs.enabledKey), isTrue);

      prefs.resetForTest();
      await prefs.load();
      expect(prefs.enabled, isTrue);

      await prefs.setEnabled(false);
      expect(box.get(LowPowerPrefs.enabledKey), isFalse);
      prefs.removeListener(() {});
    });
  });

  group('Settings toggle and confirmation dialog', () {
    setUp(() {
      LowPowerPrefs.instance.resetForTest();
    });
    tearDown(() {
      LowPowerPrefs.instance.resetForTest();
    });

    Widget app() => const MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: LowPowerSettingsSection()),
      ),
    );

    bool switchValue(WidgetTester tester) => tester
        .widget<SwitchListTile>(
          find.byKey(const Key('settings-low-power-toggle')),
        )
        .value;

    testWidgets('shows the toggle with its subtitle, off by default', (
      tester,
    ) async {
      await tester.pumpWidget(app());
      expect(find.text('Low Power Mode'), findsOneWidget);
      expect(find.text(kLowPowerToggleSubtitle), findsOneWidget);
      expect(switchValue(tester), isFalse);
    });

    testWidgets('turning on shows the dialog; Cancel leaves it off', (
      tester,
    ) async {
      await tester.pumpWidget(app());
      await tester.tap(find.byKey(const Key('settings-low-power-toggle')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('low-power-confirm-dialog')), findsOneWidget);
      expect(find.text(kLowPowerDialogTitle), findsOneWidget);
      expect(find.text(kLowPowerDialogIntro), findsOneWidget);
      for (final e in kLowPowerDialogEffects) {
        expect(find.text(e), findsOneWidget);
      }
      expect(find.text(kLowPowerDialogBenefit), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.text('Turn on'), findsOneWidget);
      expect(LowPowerPrefs.instance.enabled, isFalse);

      await tester.tap(find.byKey(const Key('low-power-confirm-cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('low-power-confirm-dialog')), findsNothing);
      expect(LowPowerPrefs.instance.enabled, isFalse);
      expect(switchValue(tester), isFalse);
    });

    testWidgets('Turn on enables it; turning off needs no dialog', (
      tester,
    ) async {
      await tester.pumpWidget(app());
      await tester.tap(find.byKey(const Key('settings-low-power-toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('low-power-confirm-turn-on')));
      await tester.pumpAndSettle();
      expect(LowPowerPrefs.instance.enabled, isTrue);
      expect(switchValue(tester), isTrue);

      await tester.tap(find.byKey(const Key('settings-low-power-toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('low-power-confirm-dialog')), findsNothing);
      expect(LowPowerPrefs.instance.enabled, isFalse);
      expect(switchValue(tester), isFalse);

      // Each time it is switched on, the dialog appears again.
      await tester.tap(find.byKey(const Key('settings-low-power-toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('low-power-confirm-dialog')), findsOneWidget);
    });
  });

  group('map indicator', () {
    setUp(() {
      LowPowerPrefs.instance.resetForTest();
      GpsHudPrefs.instance.resetForTest();
    });
    tearDown(() {
      LowPowerPrefs.instance.resetForTest();
      GpsHudPrefs.instance.resetForTest();
    });

    Widget app({Size size = const Size(393, 852)}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: size, padding: const EdgeInsets.only(top: 59)),
        child: const Scaffold(
          body: Stack(children: [LowPowerMapIndicatorSlot()]),
        ),
      ),
    );

    testWidgets('hidden when Low Power Mode is off', (tester) async {
      await tester.pumpWidget(app());
      expect(find.byKey(kLowPowerIndicatorKey), findsNothing);
    });

    testWidgets('shown just right of the GPS panel when on', (tester) async {
      LowPowerPrefs.instance.resetForTest(enabled: true);
      GpsHudPrefs.instance.resetForTest(visible: true);
      await tester.pumpWidget(app());
      await tester.pump();
      final badge = find.byKey(kLowPowerIndicatorKey);
      expect(badge, findsOneWidget);
      final rect = tester.getRect(badge);
      const padding = EdgeInsets.only(top: 59);
      const size = Size(393, 852);
      final hudRight =
          gpsHudLeft(padding) +
          gpsHudWidth(size, padding, reserveRight: kLowPowerIndicatorBand);
      expect(rect.left, closeTo(hudRight + kLowPowerIndicatorGap, 0.01));
      // Level with the compass / GPS panel row.
      expect(rect.top, greaterThanOrEqualTo(59));
      expect(rect.bottom, lessThanOrEqualTo(59 + 48));
      // Clear of the top-right weather pill reserve.
      expect(rect.right, lessThanOrEqualTo(size.width - 150 + 0.01));
    });

    testWidgets('sits just right of the compass when the GPS panel is hidden', (
      tester,
    ) async {
      LowPowerPrefs.instance.resetForTest(enabled: true);
      GpsHudPrefs.instance.resetForTest(visible: false);
      await tester.pumpWidget(app());
      await tester.pump();
      final rect = tester.getRect(find.byKey(kLowPowerIndicatorKey));
      expect(rect.left, closeTo(gpsHudLeft(const EdgeInsets.only(top: 59)), 0.01));
    });

    testWidgets('fits on a small phone without reaching the weather pill', (
      tester,
    ) async {
      LowPowerPrefs.instance.resetForTest(enabled: true);
      GpsHudPrefs.instance.resetForTest(visible: true);
      const size = Size(320, 568);
      await tester.pumpWidget(app(size: size));
      await tester.pump();
      final rect = tester.getRect(find.byKey(kLowPowerIndicatorKey));
      expect(rect.right, lessThanOrEqualTo(size.width - 150 + 0.01));
      expect(rect.left, greaterThan(40));
    });

    testWidgets('appears and disappears live when the setting changes', (
      tester,
    ) async {
      await tester.pumpWidget(app());
      expect(find.byKey(kLowPowerIndicatorKey), findsNothing);
      await LowPowerPrefs.instance.setEnabled(true);
      await tester.pump();
      expect(find.byKey(kLowPowerIndicatorKey), findsOneWidget);
      await LowPowerPrefs.instance.setEnabled(false);
      await tester.pump();
      expect(find.byKey(kLowPowerIndicatorKey), findsNothing);
    });

    testWidgets('tapping the indicator explains the mode', (tester) async {
      LowPowerPrefs.instance.resetForTest(enabled: true);
      await tester.pumpWidget(app());
      await tester.pump();
      await tester.tap(find.byKey(kLowPowerIndicatorKey));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('low-power-info-dialog')), findsOneWidget);
    });
  });
}

