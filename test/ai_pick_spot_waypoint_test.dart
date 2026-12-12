import 'dart:convert';
import 'dart:io';

import 'package:atlix/models/detection.dart';
import 'package:atlix/models/plant_result.dart';
import 'package:atlix/models/poi.dart';
import 'package:atlix/models/track_result.dart';
import 'package:atlix/services/ai_waypoint_service.dart';
import 'package:atlix/services/poi_service.dart';
import 'package:atlix/services/saved_photo_store.dart';
import 'package:atlix/widgets/ai_placement_banner.dart';
import 'package:atlix/widgets/app_notification.dart';
import 'package:atlix/widgets/drop_pin_button.dart';
import 'package:atlix/widgets/poi_photo_thumbnail.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

final _now = DateTime(2026, 12, 11, 21, 30);

// 1x1 transparent PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

TrackResult track(TraceType type, String name, String imagePath) => TrackResult(
  id: 't1',
  imagePath: imagePath,
  traceType: type,
  detections: [
    Detection(x1: 0, y1: 0, x2: 0, y2: 0, className: name, confidence: 0.82),
  ],
  timestamp: _now,
  imageWidth: 10,
  imageHeight: 10,
  // The photo's own GPS must NOT decide where the waypoint goes any more.
  latitude: 10,
  longitude: 20,
);

PlantResult plant(String imagePath) => PlantResult(
  id: 'p1',
  imagePath: imagePath,
  plantPart: PlantPart.leaf,
  predictions: const [
    PlantPrediction(className: 'acer_rubrum', confidence: 0.7),
  ],
  timestamp: _now,
  imageWidth: 10,
  imageHeight: 10,
  latitude: 10,
  longitude: 20,
);

/// Lets real file I/O finish while the widget tester's clock is faked.
Future<void> settleIo(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }
}

/// In-memory store so widget tests never touch Hive or the disk.
class _FakePoiService extends PoiService {
  final List<Poi> saved = [];

  @override
  Future<String> savePhoto(String sourcePath, String poiId) async =>
      '/docs/waypoint_photos/${poiId}_copy.jpg';

  @override
  Future<void> deletePhoto(String? photoPath) async {}

  @override
  Future<void> save(Poi poi) async => saved.add(poi);

  @override
  Future<List<Poi>> loadAll() async => List.of(saved);
}

void main() {
  late Directory root;
  late Directory docs;
  late Directory tmp;
  late PoiService poiService;
  late AiWaypointService svc;
  late _FakePoiService fake;
  late List<Poi> drawn;
  late AiWaypointMapHooks hooks;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('atlix_pick_');
    docs = Directory('${root.path}/Documents')..createSync(recursive: true);
    tmp = Directory('${root.path}/tmp')..createSync(recursive: true);
    Hive.init(docs.path);
    poiService = PoiService(
      photos: SavedPhotoStore(
        documentsDir: () async => docs,
        tempDir: () async => tmp,
        folder: SavedPhotoStore.waypointFolderName,
        legacy: SavedPhotoStore.waypointLegacyFolders,
      ),
    );
    svc = AiWaypointService(poiService: poiService, clock: () => _now);
    drawn = [];
    hooks = AiWaypointMapHooks(onAdded: (p) async => drawn.add(p));
    svc.attachMap(hooks);
  });

  tearDown(() async {
    await Hive.close();
    root.deleteSync(recursive: true);
  });

  String photo([String name = 'id.jpg']) {
    final f = File('${tmp.path}/$name')..writeAsBytesSync(_png);
    return f.path;
  }

  group('AiWaypointService placement', () {
    test(
      'Add waypoint on a track result starts picking, saves nothing',
      () async {
        for (final type in TraceType.values) {
          final start = svc.beginPlaceTrack(track(type, 'Elk', photo()));
          expect(start, AiPlacementStart.started, reason: '$type');
          expect(svc.placement.active, isTrue);
          expect(svc.placement.hasSpot, isFalse, reason: 'no auto spot');
          expect(await poiService.loadAll(), isEmpty);
          expect(drawn, isEmpty);
          svc.placement.cancel();
        }
      },
    );

    test('plant ID starts the same picking flow', () async {
      expect(svc.beginPlacePlant(plant(photo())), AiPlacementStart.started);
      expect(svc.placement.request!.typeId, isNotEmpty);
      expect(await poiService.loadAll(), isEmpty);
    });

    test(
      'confirm saves at the PICKED spot with label, type and note',
      () async {
        svc.beginPlaceTrack(track(TraceType.footprint, 'Elk', photo()));
        svc.placement.setSpot(50.1, -123.9); // BC mountains
        svc.placement.setSpot(50.2, -123.0); // moved before confirming
        final r = await svc.confirmPlacement(hikeId: 'hike-7');
        expect(r.ok, isTrue);
        final poi = (await poiService.loadAll()).single;
        expect(poi.latitude, 50.2);
        expect(poi.longitude, -123.0);
        expect(poi.name, 'Elk');
        expect(poi.typeId, 'track');
        expect(poi.note, contains('AI ID: Footprint'));
        expect(poi.note, contains('82%'));
        expect(poi.note, isNot(contains('map center')));
        expect(poi.hikeId, 'hike-7');
        expect(drawn.single.id, poi.id);
        expect(svc.placement.active, isFalse, reason: 'leaves placement mode');
      },
    );

    test('scat and animal photo keep their categories', () async {
      svc.beginPlaceTrack(track(TraceType.feces, 'Moose', photo()));
      svc.placement.setSpot(1, 2);
      expect((await svc.confirmPlacement()).poi!.typeId, 'scat');
      svc.beginPlaceTrack(track(TraceType.animal, 'Moose', photo()));
      svc.placement.setSpot(1, 2);
      expect((await svc.confirmPlacement()).poi!.typeId, 'moose');
    });

    test('confirm needs a spot; cancel saves nothing', () async {
      svc.beginPlaceTrack(track(TraceType.animal, 'Elk', photo()));
      final early = await svc.confirmPlacement();
      expect(early.failure, AiPinFailure.noLocation);
      expect(svc.placement.active, isTrue, reason: 'still placing');

      svc.placement.setSpot(50, -123);
      svc.placement.cancel();
      expect(svc.placement.active, isFalse);
      expect(svc.placement.spot, isNull);
      expect(await poiService.loadAll(), isEmpty);
      expect(drawn, isEmpty);
      expect(
        (await svc.confirmPlacement()).failure,
        AiPinFailure.nothingIdentified,
      );
    });

    test('nothing identified or no map: placement does not start', () {
      final empty = TrackResult(
        id: 'e',
        imagePath: '/x.jpg',
        traceType: TraceType.animal,
        detections: const [],
        timestamp: _now,
        imageWidth: 1,
        imageHeight: 1,
      );
      expect(svc.beginPlaceTrack(empty), AiPlacementStart.nothingIdentified);
      svc.detachMap(hooks);
      expect(
        svc.beginPlaceTrack(track(TraceType.animal, 'Elk', photo())),
        AiPlacementStart.mapUnavailable,
      );
      expect(svc.placement.active, isFalse);
    });
  });

  group('identification photo on the waypoint', () {
    test('photo is copied to durable storage and linked to the pin', () async {
      final source = photo('pick-cache.jpg');
      svc.beginPlaceTrack(track(TraceType.footprint, 'Elk', source));
      svc.placement.setSpot(50, -123);
      final r = await svc.confirmPlacement();
      final saved = r.poi!;
      expect(saved.photoPath, isNotNull);
      expect(saved.photoPath, isNot(source));
      expect(
        saved.photoPath,
        startsWith('${docs.path}/${SavedPhotoStore.waypointFolderName}'),
      );
      expect(File(saved.photoPath!).readAsBytesSync(), _png);

      // Survives a reload and the original temp file going away.
      File(source).deleteSync();
      final reloaded = (await poiService.loadAll()).single;
      expect(reloaded.photoPath, saved.photoPath);
      expect(File(reloaded.photoPath!).existsSync(), isTrue);
    });

    test('plant waypoints keep their photo too', () async {
      svc.beginPlacePlant(plant(photo('leaf.jpg')));
      svc.placement.setSpot(50, -123);
      final poi = (await svc.confirmPlacement()).poi!;
      expect(File(poi.photoPath!).existsSync(), isTrue);
    });

    test('a missing source photo still saves the waypoint', () async {
      svc.beginPlaceTrack(track(TraceType.animal, 'Elk', '/gone/none.jpg'));
      svc.placement.setSpot(50, -123);
      final r = await svc.confirmPlacement();
      expect(r.ok, isTrue);
      expect(r.poi!.photoPath, isNull);
    });

    testWidgets('detail sheet photo renders; missing file falls back', (
      tester,
    ) async {
      final file = File('${tmp.path}/shown.png')..writeAsBytesSync(_png);
      var opened = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PoiPhotoThumbnail(
              photoPath: file.path,
              onTap: () => opened++,
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('poi-photo')), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('poi-photo')));
      expect(opened, 1, reason: 'tap opens the full photo');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PoiPhotoThumbnail(
              photoPath: '${tmp.path}/nope.png',
              onTap: () {},
            ),
          ),
        ),
      );
      await settleIo(tester);
      expect(find.byKey(const ValueKey('missing-photo')), findsOneWidget);
    });
  });

  group('result screen → map placement flow (widgets)', () {
    setUp(() {
      fake = _FakePoiService();
      svc = AiWaypointService(poiService: fake, clock: () => _now);
      svc.attachMap(hooks);
    });

    /// A stand-in map: the real one needs Mapbox, so a tappable area feeds
    /// the same controller and banner the map screen uses.
    Widget app() => MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Stack(
            children: [
              GestureDetector(
                key: const ValueKey('fake-map'),
                behavior: HitTestBehavior.opaque,
                onTap: () => svc.placement.setSpot(50.06, -123.1),
                child: const SizedBox.expand(),
              ),
              Positioned(
                top: 60,
                left: 12,
                right: 12,
                child: AiPlacementBanner(
                  controller: svc.placement,
                  onUseMyLocation: () => svc.placement.setSpot(44.65, -63.57),
                  onConfirm: () async {
                    final r = await svc.confirmPlacement();
                    if (context.mounted && r.ok) {
                      AppNotification.success(
                        context,
                        'Waypoint "${r.poi!.displayName}" added to map',
                      );
                    }
                  },
                  onCancel: svc.placement.cancel,
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: TextButton(
                  key: const ValueKey('open-result'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => Scaffold(
                        appBar: AppBar(
                          actions: [
                            DropPinButton(
                              onStart: () => svc.beginPlaceTrack(
                                track(TraceType.footprint, 'Elk', photo()),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  child: const Text('result'),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    Future<void> startFromResult(WidgetTester tester) async {
      await tester.pumpWidget(app());
      await tester.tap(find.byKey(const ValueKey('open-result')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('drop-pin')));
      await tester.pumpAndSettle();
    }

    testWidgets('Add waypoint returns to the map in spot-picking mode', (
      tester,
    ) async {
      await startFromResult(tester);
      expect(
        find.byKey(const ValueKey('drop-pin')),
        findsNothing,
        reason: 'result screen closed',
      );
      expect(find.byKey(const ValueKey('ai-place-banner')), findsOneWidget);
      expect(find.text('Tap the map to place "Elk"'), findsOneWidget);
      final confirm = tester.widget<FilledButton>(
        find.byKey(const ValueKey('ai-place-confirm')),
      );
      expect(confirm.onPressed, isNull, reason: 'no spot yet');
      expect(fake.saved, isEmpty, reason: 'nothing auto-saved at the GPS spot');
    });

    testWidgets('pick a spot, confirm: saved there with a toast', (
      tester,
    ) async {
      await startFromResult(tester);
      await tester.tap(find.byKey(const ValueKey('fake-map')));
      await tester.pump();
      expect(find.text('Tap the map to move "Elk"'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ai-place-confirm')));
      await tester.pump();
      await tester.pump();

      final saved = fake.saved.single;
      expect(saved.latitude, 50.06);
      expect(saved.longitude, -123.1);
      expect(saved.photoPath, isNotNull);
      expect(
        find.byKey(const ValueKey('ai-place-banner')),
        findsNothing,
        reason: 'banner closes after confirm',
      );
      expect(find.text('Waypoint "Elk" added to map'), findsOneWidget);
    });

    testWidgets('My location only sets the pin; cancel saves nothing', (
      tester,
    ) async {
      await startFromResult(tester);
      await tester.tap(find.byKey(const ValueKey('ai-place-my-location')));
      await tester.pump();
      expect(svc.placement.spot, (44.65, -63.57));
      expect(fake.saved, isEmpty, reason: 'still needs Place here');

      await tester.tap(find.byKey(const ValueKey('ai-place-cancel')));
      await tester.pump();
      expect(find.byKey(const ValueKey('ai-place-banner')), findsNothing);
      expect(svc.placement.active, isFalse);
      expect(fake.saved, isEmpty);
      expect(drawn, isEmpty);
    });
  });
}
