import 'dart:io';

import 'package:atlix/models/campsite.dart';
import 'package:atlix/screens/camping/my_camp_editor_sheet.dart';
import 'package:atlix/screens/camping/my_camps_screen.dart';
import 'package:atlix/services/camping/camping_storage_service.dart';
import 'package:atlix/services/camping/my_camp_pick_controller.dart';
import 'package:atlix/widgets/camping/my_camp_pick_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

const _camp = Campsite(
  id: 'my_1',
  source: CampsiteSource.myCamp,
  name: 'Ridge camp',
  type: CampsiteType.primitiveDispersed,
  fee: CampsiteFee.free,
  lat: 44.65,
  lon: -63.57,
  agency: 'My Camp',
  notes: 'Flat',
  rating: 4,
);

/// Advances frames without pumpAndSettle (Hive futures complete via runAsync).
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 400));
  }
}

void main() {
  group('MyCampPickController', () {
    test('begin / finish toggles pick mode and returns the request', () {
      final c = MyCampPickController();
      var notified = 0;
      c.addListener(() => notified++);
      expect(c.active, isFalse);
      const req = MyCampPickRequest(
        draft: null,
        startLat: 1,
        startLon: 2,
        returnToList: true,
      );
      c.begin(req);
      expect(c.active, isTrue);
      expect(c.request!.isNewCamp, isTrue);
      expect(c.finish(), same(req));
      expect(c.active, isFalse);
      expect(c.finish(), isNull);
      expect(notified, 2);
    });

    test('draft movedTo keeps everything but the position', () {
      final d = MyCampDraft.fromCamp(_camp).movedTo(45.0, -64.0);
      expect(d.lat, 45.0);
      expect(d.lon, -64.0);
      expect(d.name, 'Ridge camp');
      expect(d.notes, 'Flat');
      expect(d.rating, 4);
      expect(d.id, 'my_1');
      expect(d.isNew, isFalse);
      final fresh = MyCampDraft.fresh(id: 'my_x', lat: 1, lon: 2);
      expect(fresh.isNew, isTrue);
      expect(
        const MyCampPickRequest(
          draft: null,
          startLat: 0,
          startLon: 0,
          returnToList: false,
        ).isNewCamp,
        isTrue,
      );
    });
  });

  group('Pick mode widgets', () {
    testWidgets('banner shows the prompt, live coords, Use This Spot, Cancel', (
      tester,
    ) async {
      var used = 0;
      var cancelled = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MyCampPickBanner(
              moving: false,
              lat: 44.64812,
              lon: -63.57521,
              onUseSpot: () => used++,
              onCancel: () => cancelled++,
            ),
          ),
        ),
      );
      expect(find.text('Move the map to your camp spot'), findsOneWidget);
      expect(find.text('Add My Camp'), findsOneWidget);
      expect(find.text('44.64812, -63.57521'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('my-camp-pick-use')));
      await tester.tap(find.byKey(const ValueKey('my-camp-pick-cancel')));
      expect(used, 1);
      expect(cancelled, 1);
      expect(find.text('Use This Spot'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
    });

    testWidgets('banner says Move your camp when relocating', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MyCampPickBanner(
              moving: true,
              lat: null,
              lon: null,
              onUseSpot: () {},
              onCancel: () {},
            ),
          ),
        ),
      );
      expect(find.text('Move your camp'), findsOneWidget);
      expect(find.byKey(const ValueKey('my-camp-pick-coords')), findsNothing);
    });

    testWidgets('crosshair ignores pointers so the map can be moved', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: MyCampPickCrosshair())),
      );
      final ignore = tester.widget<IgnorePointer>(
        find.byKey(const ValueKey('my-camp-pick-crosshair')),
      );
      expect(ignore.ignoring, isTrue);
    });
  });

  group('Long-press Save as My Camp', () {
    Future<CampLongPressAction?> open(
      WidgetTester tester, {
      required bool isPro,
      String existing = 'Add waypoint',
    }) async {
      CampLongPressAction? result;
      var done = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await CampLongPressSheet.show(
                    context,
                    existingLabel: existing,
                    existingIcon: Icons.add_location_alt,
                    isPro: isPro,
                    lat: 44.65,
                    lon: -63.57,
                  );
                  done = true;
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Save as My Camp'), findsOneWidget);
      expect(find.text(existing), findsOneWidget);
      expect(done, isFalse);
      return result;
    }

    testWidgets('offers the existing action and Save as My Camp', (
      tester,
    ) async {
      await open(tester, isPro: true);
      expect(find.byIcon(Icons.lock), findsNothing);
      await tester.tap(find.byKey(const Key('long-press-save-my-camp')));
      await tester.pumpAndSettle();
      // Re-open and choose the existing action instead.
    });

    testWidgets('choosing Save as My Camp returns saveMyCamp', (tester) async {
      CampLongPressAction? got;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  got = await CampLongPressSheet.show(
                    context,
                    existingLabel: 'Ballistics to this point',
                    existingIcon: Icons.gps_fixed,
                    isPro: true,
                    lat: 44.65,
                    lon: -63.57,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Ballistics to this point'), findsOneWidget);
      await tester.tap(find.byKey(const Key('long-press-save-my-camp')));
      await tester.pumpAndSettle();
      expect(got, CampLongPressAction.saveMyCamp);
    });

    testWidgets('choosing the existing action keeps the old behaviour', (
      tester,
    ) async {
      CampLongPressAction? got;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  got = await CampLongPressSheet.show(
                    context,
                    existingLabel: 'Add waypoint',
                    existingIcon: Icons.add_location_alt,
                    isPro: false,
                    lat: 44.65,
                    lon: -63.57,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      // Free users see the Pro lock on Save as My Camp.
      expect(find.byIcon(Icons.lock), findsOneWidget);
      await tester.tap(find.byKey(const Key('long-press-existing-action')));
      await tester.pumpAndSettle();
      expect(got, CampLongPressAction.existing);
    });
  });

  group('My Camp editor location', () {
    testWidgets('shows the chosen location and saves it', (tester) async {
      MyCampEditorResult? result;
      final draft = MyCampDraft.fresh(id: 'my_new', lat: 45.12345, lon: -64.5);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showMyCampEditor(context, draft);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Add My Camp'), findsOneWidget);
      expect(find.text('45.12345, -64.50000'), findsOneWidget);
      expect(find.text('Change location'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('my-camp-name-field')),
        'Lake spot',
      );
      await tester.tap(find.byKey(const Key('save-my-camp-btn')));
      await tester.pumpAndSettle();
      expect(result, isNotNull);
      expect(result!.changeLocation, isFalse);
      expect(result!.camp!.lat, 45.12345);
      expect(result!.camp!.lon, -64.5);
      expect(result!.camp!.name, 'Lake spot');
      expect(result!.camp!.id, 'my_new');
      expect(result!.camp!.isMyCamp, isTrue);
    });

    testWidgets(
      'editing shows the saved location; Change location keeps edits',
      (tester) async {
        MyCampEditorResult? result;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    result = await showMyCampEditor(
                      context,
                      MyCampDraft.fromCamp(_camp),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(find.text('Edit My Camp'), findsOneWidget);
        expect(find.text('44.65000, -63.57000'), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('my-camp-name-field')),
          'Renamed ridge',
        );
        await tester.tap(find.byKey(const Key('my-camp-change-location')));
        await tester.pumpAndSettle();
        expect(result, isNotNull);
        expect(result!.changeLocation, isTrue);
        expect(result!.camp, isNull);
        expect(result!.draft.name, 'Renamed ridge');
        expect(result!.draft.lat, 44.65);
        expect(result!.draft.existing!.id, 'my_1');
      },
    );

    testWidgets('moved draft saves the new coordinates and keeps the id', (
      tester,
    ) async {
      MyCampEditorResult? result;
      final moved = MyCampDraft.fromCamp(_camp).movedTo(46.1, -60.2);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showMyCampEditor(context, moved);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('46.10000, -60.20000'), findsOneWidget);
      await tester.tap(find.byKey(const Key('save-my-camp-btn')));
      await tester.pumpAndSettle();
      expect(result!.camp!.lat, 46.1);
      expect(result!.camp!.lon, -60.2);
      expect(result!.camp!.id, 'my_1');
      expect(result!.camp!.name, 'Ridge camp');
      expect(result!.camp!.createdAt, isNotNull);
    });
  });

  group('My Camps list', () {
    late Directory tmpDir;
    late CampingStorageService storage;
    late MyCampPickController pick;
    final dirs = <Directory>[];

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('atlix_my_camps_');
      Hive.init(tmpDir.path);
      storage = CampingStorageService(
        boxPrefix: 'mc_${DateTime.now().microsecondsSinceEpoch}_',
      );
      pick = MyCampPickController();
    });

    // Hive.close() never completes after a tap-triggered write unless frames
    // keep being pumped, and a later Hive.close() in the same file can hang
    // for good. So each list test closes only its own box while pumping (see
    // closeHiveWhilePumping), and the temp dirs are deleted in tearDownAll,
    // after every box is closed.
    tearDown(() async {
      dirs.add(tmpDir);
    });

    Future<void> closeHiveWhilePumping(WidgetTester tester) async {
      final names = tmpDir
          .listSync()
          .whereType<File>()
          .map((f) => f.uri.pathSegments.last)
          .where((n) => n.endsWith('.hive'))
          .map((n) => n.substring(0, n.length - '.hive'.length))
          .where(Hive.isBoxOpen)
          .toList();
      for (final name in names) {
        var done = false;
        final closing = Hive.box<String>(
          name,
        ).close().whenComplete(() => done = true);
        for (var i = 0; i < 100 && !done; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.runAsync(() => closing);
      }
    }

    Future<void> pumpList(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => MyCampsScreen(
                      defaultLat: 44.0,
                      defaultLon: -63.0,
                      storage: storage,
                      pickController: pick,
                      onShowOnMap: (_) {},
                    ),
                  ),
                ),
                child: const Text('list'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('list'));
      await settle(tester);
      // Hive loads complete outside the fake async zone.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await settle(tester);
    }

    testWidgets('Add Camp starts pick mode on the map instead of the editor', (
      tester,
    ) async {
      try {
        await pumpList(tester);
        expect(find.text('My Camps'), findsOneWidget);
        await tester.tap(find.byKey(const Key('add-my-camp-btn')));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(pick.active, isTrue);
        expect(pick.request!.draft, isNull);
        expect(pick.request!.startLat, 44.0);
        expect(pick.request!.startLon, -63.0);
        expect(pick.request!.returnToList, isTrue);
        // The list closed so the map is visible, and no editor opened.
        expect(find.text('My Camps'), findsNothing);
        expect(find.byKey(const Key('my-camp-name-field')), findsNothing);
      } finally {
        await closeHiveWhilePumping(tester);
      }
    });

    testWidgets(
      'editing a camp and choosing Change location starts pick mode at the camp',
      (tester) async {
        try {
          await tester.runAsync(() => storage.saveMyCamp(_camp));
          await pumpList(tester);
          expect(find.text('Ridge camp'), findsOneWidget);
          expect(find.text('44.65000, -63.57000'), findsOneWidget);
          await tester.tap(find.byIcon(Icons.edit_outlined));
          await settle(tester);
          expect(find.text('Edit My Camp'), findsOneWidget);
          await tester.tap(find.byKey(const Key('my-camp-change-location')));
          await settle(tester);
          expect(pick.active, isTrue);
          expect(pick.request!.draft!.existing!.id, 'my_1');
          expect(pick.request!.startLat, 44.65);
          expect(pick.request!.startLon, -63.57);
          expect(pick.request!.returnToList, isTrue);
          expect(find.text('My Camps'), findsNothing);
        } finally {
          await closeHiveWhilePumping(tester);
        }
      },
    );

    testWidgets('editing and saving without moving keeps the location', (
      tester,
    ) async {
      try {
        await tester.runAsync(() => storage.saveMyCamp(_camp));
        await pumpList(tester);
        await tester.tap(find.byIcon(Icons.edit_outlined));
        await settle(tester);
        await tester.enterText(
          find.byKey(const Key('my-camp-name-field')),
          'Ridge camp 2',
        );
        await tester.tap(find.byKey(const Key('save-my-camp-btn')));
        await settle(tester);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await settle(tester);
        final camps = await tester.runAsync(() => storage.loadMyCamps());
        expect(camps!.single.name, 'Ridge camp 2');
        expect(camps.single.lat, 44.65);
        expect(camps.single.lon, -63.57);
        expect(pick.active, isFalse);
      } finally {
        await closeHiveWhilePumping(tester);
      }
    });

    tearDownAll(() async {
      for (final d in dirs) {
        if (d.existsSync()) d.deleteSync(recursive: true);
      }
    });
  });
}
