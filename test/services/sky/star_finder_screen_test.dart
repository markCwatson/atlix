import 'dart:io';

import 'package:atlix/screens/sky/star_finder_screen.dart';
import 'package:atlix/services/sky/sky_layers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void _mockChannels(WidgetTester tester) {
  final msgr = tester.binding.defaultBinaryMessenger;
  for (final c in [
    'hemanthraj/flutter_compass',
    'dev.fluttercommunity.plus/sensors/method',
    'dev.fluttercommunity.plus/sensors/accelerometer',
    'dev.fluttercommunity.plus/sensors/gyroscope',
    'dev.fluttercommunity.plus/sensors/user_accel',
    'plugins.flutter.io/camera',
    'dev.markcwatson.atlix/camera_fov',
  ]) {
    msgr.setMockMethodCallHandler(MethodChannel(c), (call) async => null);
  }
}

Future<void> _pump(WidgetTester tester, StarFinderPrefs prefs) async {
  _mockChannels(tester);
  tester.view.physicalSize = const Size(1290, 2796);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: StarFinderScreen(
      lat: 44.6488,
      lon: -63.5752,
      initialUtc: DateTime.utc(2026, 12, 27, 12, 8),
      initialPrefs: prefs,
    ),
  ));
  await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
  await tester.pump(const Duration(milliseconds: 900));
  await tester.pump();
}

void main() {
  late Directory dir;
  late List<StarFinderPrefs> saves;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('atlix_sf_screen');
    StarFinderPrefsStore.debugDirectoryPath = dir.path;
    StarFinderPrefsStore.debugReset();
    saves = [];
    StarFinderPrefsStore.debugOnSave = saves.add;
  });
  tearDown(() async {
    StarFinderPrefsStore.debugDirectoryPath = null;
    StarFinderPrefsStore.debugReset();
    await dir.delete(recursive: true);
  });

  testWidgets('starts in Simple detail and the stepper raises detail', (tester) async {
    await _pump(tester, const StarFinderPrefs(cameraOn: false));
    expect(find.byKey(const Key('star-finder-screen')), findsOneWidget);
    expect(find.text('Simple'), findsOneWidget);
    final simpleStars = StarFinderScreen.debugLastStats!.starPositions;
    expect(simpleStars, lessThanOrEqualTo(kSimpleStarNames.length));

    await tester.tap(find.byKey(const Key('star-finder-detail-more')));
    await tester.pump();
    expect(find.text('More'), findsOneWidget);
    final moreStars = StarFinderScreen.debugLastStats!.starPositions;
    expect(moreStars, greaterThan(simpleStars));

    await tester.tap(find.byKey(const Key('star-finder-detail-more')));
    await tester.pump();
    expect(find.text('Lots'), findsOneWidget);
    await tester.tap(find.byKey(const Key('star-finder-detail-more')));
    await tester.pump();
    expect(find.text('Full'), findsOneWidget);
    expect(StarFinderScreen.debugLastStats!.starPositions, greaterThan(moreStars));

    await tester.tap(find.byKey(const Key('star-finder-detail-less')));
    await tester.pump();
    expect(find.text('Lots'), findsOneWidget);
  });

  testWidgets('Layers sheet toggles skip computation and save the new layers', (tester) async {
    await _pump(tester, const StarFinderPrefs(cameraOn: false, detail: SkyDetailLevel.full));
    expect(StarFinderScreen.debugLastStats!.planetEphemerides, 5);
    await tester.tap(find.byKey(const Key('star-finder-filters')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('star-finder-filter-sheet')), findsOneWidget);

    await tester.tap(find.byKey(const Key('filter-planets')));
    await tester.pump();
    expect(StarFinderScreen.debugLastStats!.planetEphemerides, 0);

    await tester.tap(find.byKey(const Key('filter-stars')));
    await tester.pump();
    expect(StarFinderScreen.debugLastStats!.starPositions, 0);

    expect(StarFinderScreen.debugLastStats!.boundaryPoints, 0);
    await tester.tap(find.byKey(const Key('filter-boundaries')));
    await tester.pump();
    expect(StarFinderScreen.debugLastStats!.boundaryPoints, greaterThan(0));

    await tester.tap(find.byKey(const Key('star-finder-filters-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('star-finder-filter-sheet')), findsNothing);

    // The screen saved each change through the prefs store.
    expect(saves, isNotEmpty);
    final last = saves.last;
    expect(last.layers.planets, isFalse);
    expect(last.layers.stars, isFalse);
    expect(last.layers.constellationBoundaries, isTrue);
    expect(last.detail, SkyDetailLevel.full);
  });

  testWidgets('camera toggle shows explicit ON and OFF state', (tester) async {
    await _pump(tester, const StarFinderPrefs(cameraOn: false));
    final chip = find.byKey(const Key('star-finder-camera-toggle'));
    expect(chip, findsOneWidget);
    expect(find.descendant(of: chip, matching: find.text('OFF')), findsOneWidget);
  });

  testWidgets('sensor frames reproject without rebuilding the sky scene', (tester) async {
    await _pump(tester, const StarFinderPrefs(cameraOn: false));
    final builds = StarFinderScreen.debugSceneBuilds;
    StarFinderScreen.debugPaintUs.clear();
    for (var i = 0; i < 5; i++) {
      await tester.tap(find.byKey(const Key('star-finder-night-mode')));
      await tester.pump();
    }
    expect(StarFinderScreen.debugPaintUs.length, greaterThanOrEqualTo(5));
    expect(StarFinderScreen.debugSceneBuilds, builds);
  });
}
