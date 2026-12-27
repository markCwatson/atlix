import 'dart:async';
import 'dart:io';

import 'package:atlix/services/gnss_status_service.dart';
import 'package:atlix/services/gps_fix_store.dart';
import 'package:atlix/services/gps_hud_prefs.dart';
import 'package:atlix/services/units.dart';
import 'package:atlix/widgets/gps_hud.dart';
import 'package:atlix/widgets/gps_hud_format.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart' as geo;
import 'package:hive/hive.dart';

geo.Position _pos({
  double lat = 44.6488,
  double lon = -63.5752,
  double accuracy = 4,
}) => geo.Position(
  latitude: lat,
  longitude: lon,
  timestamp: DateTime.now(),
  accuracy: accuracy,
  altitude: 32,
  altitudeAccuracy: 3,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

Widget _app(Widget child) => MaterialApp(
  home: Scaffold(
    body: Align(alignment: Alignment.topLeft, child: child),
  ),
);

void main() {
  group('format helpers', () {
    test('latitude shows N/S with 5 decimals', () {
      expect(formatHudLatitude(44.6488), '44.64880° N');
      expect(formatHudLatitude(-33.85681), '33.85681° S');
      expect(formatHudLatitude(0), '0.00000° N');
    });

    test('longitude shows E/W, padded to 3 degree digits', () {
      expect(formatHudLongitude(-63.5752), '063.57520° W');
      expect(formatHudLongitude(151.2153), '151.21530° E');
      expect(formatHudLongitude(-7.5), '007.50000° W');
    });

    test('copy text is plain signed decimal degrees', () {
      expect(formatHudCopyText(44.6488, -63.5752), '44.64880, -63.57520');
    });

    test('accuracy and altitude follow metric / imperial units', () {
      expect(formatHudAccuracy(4, Units.metric), '±4.0 m');
      expect(formatHudAccuracy(18, Units.metric), '±18 m');
      expect(formatHudAccuracy(4, Units.imperial), '±13 ft');
      expect(formatHudAccuracy(null, Units.metric), '±--');
      expect(formatHudAccuracy(0, Units.metric), '±--');
      expect(formatHudAltitude(100, Units.metric), '100 m');
      expect(formatHudAltitude(100, Units.imperial), '328 ft');
      expect(formatHudAltitude(null, Units.metric), '--');
    });

    test('speed converts m/s and treats creep as standing still', () {
      expect(formatHudSpeed(1, Units.metric), '3.6 km/h');
      expect(formatHudSpeed(1, Units.imperial), '2.2 mph');
      expect(formatHudSpeed(0.1, Units.metric), '0.0 km/h');
      expect(formatHudSpeed(null, Units.metric), '--');
    });

    test('heading and age formatting', () {
      expect(formatHudHeading(214), '214° SW');
      expect(formatHudHeading(null), '--');
      expect(formatHudHeading(-1), '--');
      expect(formatHudAge(Duration.zero), 'now');
      expect(formatHudAge(const Duration(seconds: 12)), '12s');
      expect(formatHudAge(const Duration(minutes: 3)), '3m');
      expect(formatHudAge(const Duration(hours: 2)), '2h');
    });
  });

  group('signal bars from accuracy', () {
    test('thresholds: <=5 excellent, <=10 good, <=25 fair, else poor', () {
      expect(qualityFromAccuracy(3), GpsSignalQuality.excellent);
      expect(qualityFromAccuracy(5), GpsSignalQuality.excellent);
      expect(qualityFromAccuracy(5.1), GpsSignalQuality.good);
      expect(qualityFromAccuracy(10), GpsSignalQuality.good);
      expect(qualityFromAccuracy(10.5), GpsSignalQuality.fair);
      expect(qualityFromAccuracy(25), GpsSignalQuality.fair);
      expect(qualityFromAccuracy(25.1), GpsSignalQuality.poor);
      expect(qualityFromAccuracy(80), GpsSignalQuality.poor);
    });

    test('unknown accuracy gives no signal', () {
      expect(qualityFromAccuracy(null), GpsSignalQuality.none);
      expect(qualityFromAccuracy(0), GpsSignalQuality.none);
      expect(qualityFromAccuracy(double.nan), GpsSignalQuality.none);
    });

    test('bars per quality', () {
      expect(barsForQuality(GpsSignalQuality.none), 0);
      expect(barsForQuality(GpsSignalQuality.poor), 1);
      expect(barsForQuality(GpsSignalQuality.fair), 2);
      expect(barsForQuality(GpsSignalQuality.good), 4);
      expect(barsForQuality(GpsSignalQuality.excellent), 5);
    });
  });

  group('signal bars from C/N0', () {
    test('>=40 excellent, >=35 good, >=25 fair, below 25 poor', () {
      expect(qualityFromCn0(45), GpsSignalQuality.excellent);
      expect(qualityFromCn0(40), GpsSignalQuality.excellent);
      expect(qualityFromCn0(39.9), GpsSignalQuality.good);
      expect(qualityFromCn0(35), GpsSignalQuality.good);
      expect(qualityFromCn0(34.9), GpsSignalQuality.fair);
      expect(qualityFromCn0(25), GpsSignalQuality.fair);
      expect(qualityFromCn0(24.9), GpsSignalQuality.poor);
      expect(qualityFromCn0(null), GpsSignalQuality.none);
    });
  });

  group('SAT row', () {
    setUp(() {
      GpsHudPrefs.instance.resetForTest();
      GpsFixStore.instance.reset();
      GpsFixStore.instance.report(_pos());
      GnssStatusService.instance.status.value = const GnssSnapshot(
        inView: 14,
        usedInFix: 9,
        avgCn0: 36,
      );
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      GnssStatusService.debugIsAndroid = null;
      GnssStatusService.instance.status.value = null;
      GpsFixStore.instance.reset();
    });

    testWidgets('hidden on iOS', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await tester.pumpWidget(_app(GpsHud(fetchPosition: () async => _pos())));
      expect(find.byKey(kGpsHudKey), findsOneWidget);
      expect(find.byKey(kGpsHudSatRowKey), findsNothing);
      expect(find.text('SAT'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('shown on Android with satellites used/in view', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.pumpWidget(_app(GpsHud(fetchPosition: () async => _pos())));
      expect(find.byKey(kGpsHudSatRowKey), findsOneWidget);
      expect(find.text('SAT'), findsOneWidget);
      expect(find.textContaining('09/14'), findsOneWidget);
      expect(find.textContaining('36dB'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('collapse persistence', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('atlix_gps_hud_');
      Hive.init(dir.path);
      GpsHudPrefs.instance.resetForTest();
      GpsFixStore.instance.reset();
    });

    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
      GpsHudPrefs.instance.resetForTest();
    });

    test(
      'defaults to collapsed when no choice is saved, honours a saved one',
      () async {
        final prefs = GpsHudPrefs.instance;
        final box = await Hive.openBox(GpsHudPrefs.boxName);
        await box.delete(GpsHudPrefs.collapsedKey);
        prefs.resetForTest(collapsed: GpsHudPrefs.defaultCollapsed);
        await prefs.load();
        expect(prefs.collapsed, isTrue);

        // User expanded it earlier: the saved choice wins.
        await box.put(GpsHudPrefs.collapsedKey, false);
        prefs.resetForTest(collapsed: GpsHudPrefs.defaultCollapsed);
        await prefs.load();
        expect(prefs.collapsed, isFalse);

        await box.put(GpsHudPrefs.collapsedKey, true);
        prefs.resetForTest(collapsed: false);
        await prefs.load();
        expect(prefs.collapsed, isTrue);
      },
    );

    test(
      'panel position helpers put it right of the compass, level with it',
      () {
        const pad = EdgeInsets.only(top: 59);
        expect(gpsHudTop(pad), 59 + 8);
        expect(gpsHudLeft(pad), 8 + 40 + 6);
        // iPhone 16e (390 pt) and wider keep the full width.
        expect(gpsHudWidth(const Size(390, 844), pad), kGpsHudWidth);
        expect(gpsHudWidth(const Size(402, 874), pad), kGpsHudWidth);
        // Narrow phones shrink it so the weather pill still fits beside it.
        // 320 - 54 (left edge) - 150 (right reserve) = 116.
        expect(gpsHudWidth(const Size(320, 568), pad), 116);
        expect(
          gpsHudLeft(pad) + gpsHudWidth(const Size(320, 568), pad),
          lessThanOrEqualTo(320 - kGpsHudRightReserve),
        );
        // Right edge stays clear of the reserved weather-pill space on 16e.
        expect(
          gpsHudLeft(pad) + gpsHudWidth(const Size(390, 844), pad),
          lessThanOrEqualTo(390 - kGpsHudRightReserve),
        );
        expect(gpsHudBandBelowCompass(0), 0);
        // Collapsed panel (~41 pt) does not push the scale bar down.
        expect(gpsHudBandBelowCompass(41), 1);
        // Expanded panel does.
        expect(gpsHudBandBelowCompass(176), 176 + 6 - 40 - 6);
      },
    );

    test('collapsed state is written to the settings box', () async {
      final prefs = GpsHudPrefs.instance;
      expect(prefs.collapsed, isFalse);
      await prefs.setCollapsed(true);
      final box = await Hive.openBox(GpsHudPrefs.boxName);
      expect(box.get(GpsHudPrefs.collapsedKey), isTrue);
      await prefs.setCollapsed(false);
      expect(box.get(GpsHudPrefs.collapsedKey), isFalse);
    });

    testWidgets('tapping the header collapses the panel and saves it', (
      tester,
    ) async {
      await tester.pumpWidget(_app(GpsHud(fetchPosition: () async => _pos())));
      expect(find.byKey(kGpsHudCoordsKey), findsOneWidget);
      await tester.tap(find.byKey(kGpsHudHeaderKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(kGpsHudCoordsKey), findsNothing);
      expect(GpsHudPrefs.instance.collapsed, isTrue);
      // The Hive write itself is checked in the test above (real async);
      // awaiting Hive inside a widget test's fake async would hang.
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('standing-still refresh', () {
    late int calls;

    Future<geo.Position> fetch() async {
      calls++;
      return _pos(lat: 45.0 + calls / 1000);
    }

    setUp(() {
      calls = 0;
      GpsHudPrefs.instance.resetForTest();
      GpsFixStore.instance.reset();
    });

    tearDown(() {
      GpsHudPrefs.instance.resetForTest();
      GpsFixStore.instance.reset();
    });

    testWidgets('refreshes about every 5 s while visible and expanded', (
      tester,
    ) async {
      await tester.pumpWidget(_app(GpsHud(fetchPosition: fetch)));
      await tester.pump(const Duration(seconds: 4));
      expect(calls, 0);
      await tester.pump(const Duration(seconds: 1));
      expect(calls, 1);
      await tester.pump(const Duration(seconds: 10));
      expect(calls, 3);
      expect(GpsFixStore.instance.latest!.latitude, closeTo(45.003, 1e-9));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('stops when collapsed, resumes when expanded', (tester) async {
      await tester.pumpWidget(_app(GpsHud(fetchPosition: fetch)));
      await tester.pump(const Duration(seconds: 5));
      expect(calls, 1);
      GpsHudPrefs.instance.setCollapsed(true);
      await tester.pump();
      await tester.pump(const Duration(seconds: 20));
      expect(calls, 1);
      GpsHudPrefs.instance.setCollapsed(false);
      await tester.pump();
      // Expanding refreshes immediately...
      expect(calls, 2);
      // ...then every 5 s again.
      await tester.pump(const Duration(seconds: 5));
      expect(calls, 3);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('expanding after a long collapse refreshes immediately', (
      tester,
    ) async {
      await tester.pumpWidget(_app(GpsHud(fetchPosition: fetch)));
      await tester.tap(find.byKey(kGpsHudHeaderKey));
      await tester.pump();
      await tester.pump(const Duration(seconds: 49));
      expect(calls, 0);
      await tester.tap(find.byKey(kGpsHudHeaderKey));
      await tester.pump();
      expect(GpsHudPrefs.instance.collapsed, isFalse);
      expect(calls, 1);
      await tester.pump();
      expect(GpsFixStore.instance.latest!.latitude, closeTo(45.001, 1e-9));
      await tester.pump(const Duration(seconds: 5));
      expect(calls, 2);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('expanding does not overlap a request still in flight', (
      tester,
    ) async {
      final pending = <Completer<geo.Position>>[];
      Future<geo.Position> slow() {
        calls++;
        final c = Completer<geo.Position>();
        pending.add(c);
        return c.future;
      }

      await tester.pumpWidget(_app(GpsHud(fetchPosition: slow)));
      await tester.pump(const Duration(seconds: 5));
      expect(calls, 1);
      // Collapse while the request is still running, then expand again.
      GpsHudPrefs.instance.setCollapsed(true);
      await tester.pump();
      await tester.pump(const Duration(seconds: 20));
      GpsHudPrefs.instance.setCollapsed(false);
      await tester.pump();
      expect(calls, 1);
      // Once the earlier request finishes, the next tick asks again.
      pending.single.complete(_pos(lat: 46));
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      expect(calls, 2);
      pending.last.complete(_pos());
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('expanding while backgrounded waits for the foreground', (
      tester,
    ) async {
      await tester.pumpWidget(_app(GpsHud(fetchPosition: fetch)));
      GpsHudPrefs.instance.setCollapsed(true);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      GpsHudPrefs.instance.setCollapsed(false);
      await tester.pump();
      await tester.pump(const Duration(seconds: 20));
      expect(calls, 0);
      // Resume while expanded refreshes immediately.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(calls, 1);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('stops when the panel is hidden in Settings', (tester) async {
      await tester.pumpWidget(_app(GpsHud(fetchPosition: fetch)));
      GpsHudPrefs.instance.setVisible(false);
      await tester.pump();
      await tester.pump(const Duration(seconds: 20));
      expect(calls, 0);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a slow request is not overlapped by later ticks', (
      tester,
    ) async {
      final pending = <Completer<geo.Position>>[];
      Future<geo.Position> slow() {
        calls++;
        final c = Completer<geo.Position>();
        pending.add(c);
        return c.future;
      }

      await tester.pumpWidget(_app(GpsHud(fetchPosition: slow)));
      await tester.pump(const Duration(seconds: 5));
      expect(calls, 1);
      // Past the 10 s wait and several more ticks: still one request.
      await tester.pump(const Duration(seconds: 30));
      expect(calls, 1);
      // Once it finishes (late), the next tick may ask again.
      pending.single.complete(_pos(lat: 46));
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      expect(calls, 2);
      pending.last.complete(_pos());
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('an older cached fix does not replace a newer one', (
      tester,
    ) async {
      final newer = _pos(lat: 47);
      GpsFixStore.instance.report(newer);
      final old = geo.Position(
        latitude: 40,
        longitude: -63.5752,
        timestamp: newer.timestamp.subtract(const Duration(minutes: 5)),
        accuracy: 50,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: 0,
        headingAccuracy: 0,
        speed: 0,
        speedAccuracy: 0,
      );
      await tester.pumpWidget(_app(GpsHud(fetchPosition: () async => old)));
      await tester.pump(const Duration(seconds: 5));
      expect(GpsFixStore.instance.latest!.latitude, 47);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('stops while the app is backgrounded', (tester) async {
      await tester.pumpWidget(_app(GpsHud(fetchPosition: fetch)));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 20));
      expect(calls, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      // Resume refreshes immediately, then every 5 s.
      expect(calls, 1);
      await tester.pump(const Duration(seconds: 5));
      expect(calls, 2);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
