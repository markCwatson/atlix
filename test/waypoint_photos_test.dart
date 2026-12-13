import 'dart:convert';
import 'dart:io';

import 'package:atlix/models/poi.dart';
import 'package:atlix/screens/map/waypoint_editor_sheet.dart';
import 'package:atlix/services/photo_cleanup.dart';
import 'package:atlix/services/plant_service.dart';
import 'package:atlix/services/poi_service.dart';
import 'package:atlix/services/saved_photo_store.dart';
import 'package:atlix/services/track_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:image_picker/image_picker.dart';

void main() {
  group('PoiService photos', () {
    late Directory root;
    late Directory docs;
    late Directory tmp;
    late SavedPhotoStore store;

    SavedPhotoStore storeFor(Directory d) => SavedPhotoStore(
      documentsDir: () async => d,
      tempDir: () async => tmp,
      folder: SavedPhotoStore.waypointFolderName,
      legacy: SavedPhotoStore.waypointLegacyFolders,
    );

    String wpDir(Directory d) =>
        '${d.path}/${SavedPhotoStore.waypointFolderName}';

    setUp(() {
      root = Directory.systemTemp.createTempSync('atlix_wp_');
      docs = Directory('${root.path}/c1/Documents')
        ..createSync(recursive: true);
      tmp = Directory('${root.path}/c1/tmp')..createSync(recursive: true);
      Hive.init(docs.path);
      store = storeFor(docs);
    });

    tearDown(() async {
      await Hive.close();
      root.deleteSync(recursive: true);
    });

    File write(String path, [String body = 'jpeg']) => File(path)
      ..createSync(recursive: true)
      ..writeAsStringSync(body);

    Poi pin(String id, {String? photoPath, String? note}) => Poi(
      id: id,
      typeId: 'location',
      name: 'Pin $id',
      latitude: 44.65,
      longitude: -63.57,
      timestamp: DateTime(2026, 12, 1),
      note: note,
      photoPath: photoPath,
    );

    Future<List<dynamic>> raw() async {
      final b = await Hive.openBox<String>('poi_pins');
      return jsonDecode(b.get('pins')!) as List;
    }

    test(
      'savePhoto copies into waypoint_photos; record stores file name only',
      () async {
        final svc = PoiService(photos: store);
        final path = await svc.savePhoto(
          write('${tmp.path}/pick.jpg', 'x').path,
          'p1',
        );
        expect(path, startsWith(wpDir(docs)));
        expect(File(path).readAsStringSync(), 'x');
        await svc.save(pin('p1', photoPath: path));
        final stored = (await raw()).single['photoPath'] as String;
        expect(SavedPhotoStore.isRelative(stored), isTrue);
        expect(stored, startsWith('p1_'));
      },
    );

    test('savePhoto refuses a missing source (nothing is persisted)', () async {
      final svc = PoiService(photos: store);
      expect(
        svc.savePhoto('${tmp.path}/gone.jpg', 'p'),
        throwsA(isA<FileSystemException>()),
      );
    });

    test('photo still resolves after the container moves', () async {
      final svc = PoiService(photos: store);
      final path = await svc.savePhoto(write('${tmp.path}/a.jpg').path, 'm');
      await svc.save(pin('m', photoPath: path));
      await Hive.close();
      final moved = Directory('${root.path}/c2/Documents')
        ..createSync(recursive: true);
      for (final e in docs.listSync()) {
        e.renameSync(
          '${moved.path}/${e.uri.pathSegments.where((s) => s.isNotEmpty).last}',
        );
      }
      Hive.init(moved.path);
      final loaded = await PoiService(photos: storeFor(moved)).loadAll();
      expect(loaded.single.photoPath, startsWith(moved.path));
      expect(File(loaded.single.photoPath!).existsSync(), isTrue);
    });

    test(
      'migrates an old absolute path in pois/ and removes the legacy copy',
      () async {
        write('${docs.path}/pois/old.jpg', 'legacy');
        final box = await Hive.openBox<String>('poi_pins');
        await box.put(
          'pins',
          jsonEncode([
            pin(
              'old',
              photoPath: '/var/mobile/OLD/Documents/pois/old.jpg',
            ).toJson(),
          ]),
        );
        final loaded = await PoiService(photos: store).loadAll();
        expect(File(loaded.single.photoPath!).readAsStringSync(), 'legacy');
        expect(loaded.single.photoPath, startsWith(wpDir(docs)));
        expect((await raw()).single['photoPath'], 'old.jpg');
        expect(File('${docs.path}/pois/old.jpg').existsSync(), isFalse);
      },
    );

    test('migrates from tmp when that is the only copy left', () async {
      write('${tmp.path}/t.jpg', 'tmp');
      final box = await Hive.openBox<String>('poi_pins');
      await box.put(
        'pins',
        jsonEncode([pin('t', photoPath: '/gone/t.jpg').toJson()]),
      );
      final loaded = await PoiService(photos: store).loadAll();
      expect(File(loaded.single.photoPath!).readAsStringSync(), 'tmp');
    });

    test(
      'a pin whose photo is truly gone is kept, with a missing file',
      () async {
        final box = await Hive.openBox<String>('poi_pins');
        await box.put(
          'pins',
          jsonEncode([pin('g', photoPath: '/gone/g.jpg').toJson()]),
        );
        final loaded = await PoiService(photos: store).loadAll();
        expect(loaded, hasLength(1));
        expect(File(loaded.single.photoPath!).existsSync(), isFalse);
      },
    );

    test('pins without photos load without touching photo storage', () async {
      final svc = PoiService(photos: store);
      await svc.save(pin('n', note: 'stand'));
      final loaded = await svc.loadAll();
      expect(loaded.single.photoPath, isNull);
      expect(loaded.single.note, 'stand');
    });

    test(
      'replacePhoto saves the new photo, then deletes the old one',
      () async {
        final svc = PoiService(photos: store);
        final first = await svc.savePhoto(
          write('${tmp.path}/1.jpg', 'one').path,
          'r',
        );
        await svc.save(pin('r', photoPath: first));
        final p = (await svc.loadAll()).single;
        final updated = await svc.replacePhoto(
          p,
          write('${tmp.path}/2.jpg', 'two').path,
        );
        expect(File(first).existsSync(), isFalse);
        expect(File(updated.photoPath!).readAsStringSync(), 'two');
        final reloaded = (await svc.loadAll()).single;
        expect(File(reloaded.photoPath!).readAsStringSync(), 'two');
        expect(Directory(wpDir(docs)).listSync(), hasLength(1));
      },
    );

    test('replacePhoto(null) removes the photo and its stored file', () async {
      final svc = PoiService(photos: store);
      final path = await svc.savePhoto(write('${tmp.path}/x.jpg').path, 'x');
      await svc.save(pin('x', photoPath: path));
      final updated = await svc.replacePhoto(
        (await svc.loadAll()).single,
        null,
      );
      expect(updated.photoPath, isNull);
      expect(File(path).existsSync(), isFalse);
      expect((await raw()).single['photoPath'], isNull);
    });

    test('deleting a pin deletes its photo, including a legacy copy', () async {
      final svc = PoiService(photos: store);
      final path = await svc.savePhoto(write('${tmp.path}/d.jpg').path, 'd');
      await svc.save(pin('d', photoPath: path));
      write('${docs.path}/pois/l.jpg');
      final all = (await raw()).cast<Map<String, dynamic>>()
        ..add(pin('l', photoPath: '/OLD/Documents/pois/l.jpg').toJson());
      await (await Hive.openBox<String>(
        'poi_pins',
      )).put('pins', jsonEncode(all));

      await svc.delete('d');
      await svc.delete('l');
      expect(File(path).existsSync(), isFalse);
      expect(await store.find('l.jpg'), isNull);
      expect(Directory(wpDir(docs)).listSync(), isEmpty);
      expect(await svc.loadAll(), isEmpty);
    });

    test('startup cleanup removes unreferenced waypoint photos only', () async {
      final svc = PoiService(photos: store);
      final keep = await svc.savePhoto(write('${tmp.path}/k.jpg').path, 'k');
      await svc.save(pin('k', photoPath: keep));
      final orphan = write('${wpDir(docs)}/orphan.jpg');
      final legacyOrphan = write('${docs.path}/pois/stale.jpg');
      final idStore = SavedPhotoStore(
        documentsDir: () async => docs,
        tempDir: () async => tmp,
      );
      final removed = await cleanupOrphanPhotos(
        plants: PlantService(photos: idStore),
        tracks: TrackService(photos: idStore),
        pois: svc,
        photos: idStore,
        waypointPhotos: store,
      );
      expect(removed, 2);
      expect(orphan.existsSync(), isFalse);
      expect(legacyOrphan.existsSync(), isFalse);
      expect(File(keep).existsSync(), isTrue);
    });

    test(
      'startup cleanup skips waypoint photos if pins cannot be read',
      () async {
        await (await Hive.openBox<String>('poi_pins')).put('pins', 'not json');
        final orphan = write('${wpDir(docs)}/keep.jpg');
        final idStore = SavedPhotoStore(
          documentsDir: () async => docs,
          tempDir: () async => tmp,
        );
        await cleanupOrphanPhotos(
          plants: PlantService(photos: idStore),
          tracks: TrackService(photos: idStore),
          pois: PoiService(photos: store),
          photos: idStore,
          waypointPhotos: store,
        );
        expect(orphan.existsSync(), isTrue);
      },
    );
  });

  group('WaypointEditorSheet photo + description', () {
    Widget host({
      required ValueChanged<WaypointEditResult?> onResult,
      required WaypointPhotoPicker picker,
      String? initialPhotoPath,
      String? initialNote,
    }) {
      return MaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async => onResult(
                  await WaypointEditorSheet.show(
                    context,
                    initialName: 'Stand',
                    initialTypeId: 'location',
                    recentTypeIds: const [
                      'location',
                      'cabin',
                      'photo',
                      'hazard',
                    ],
                    initialPhotoPath: initialPhotoPath,
                    initialNote: initialNote,
                    pickPhoto: picker,
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
    }

    void phone(WidgetTester tester) {
      tester.view.physicalSize = const Size(1179, 2556);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
    }

    testWidgets(
      'Add Waypoint shows Camera / Library and Description up front',
      (tester) async {
        phone(tester);
        final sources = <ImageSource>[];
        WaypointEditResult? result;
        await tester.pumpWidget(
          host(
            onResult: (r) => result = r,
            picker: (s) async {
              sources.add(s);
              return '/tmp/picked.jpg';
            },
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();

        expect(find.text('Add a Photo'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('waypoint-photo-empty')),
          findsOneWidget,
        );
        expect(find.text('Camera'), findsOneWidget);
        expect(find.text('Library'), findsOneWidget);
        expect(find.text('Description'), findsOneWidget);
        expect(find.text('Icon'), findsOneWidget);

        await tester.tap(find.text('Library'));
        await tester.pump();
        expect(sources, [ImageSource.gallery]);
        expect(
          find.byKey(const ValueKey('waypoint-photo-strip')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('waypoint-photo-remove-0')),
          findsOneWidget,
        );

        final note = find.byKey(const ValueKey('waypoint-note'));
        await tester.ensureVisible(note);
        await tester.enterText(note, '  Fresh rub on a pine  ');
        await tester.tap(find.text('Save').last);
        await tester.pumpAndSettle();
        expect(result?.newPhotoPath, '/tmp/picked.jpg');
        expect(result?.note, 'Fresh rub on a pine');
        expect(result?.removePhoto, isFalse);
      },
    );

    testWidgets('Camera button asks the camera', (tester) async {
      phone(tester);
      final sources = <ImageSource>[];
      await tester.pumpWidget(
        host(
          onResult: (_) {},
          picker: (s) async {
            sources.add(s);
            return null; // cancelled
          },
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Camera'));
      await tester.pump();
      expect(sources, [ImageSource.camera]);
      expect(
        find.byKey(const ValueKey('waypoint-photo-empty')),
        findsOneWidget,
      );
    });

    testWidgets('editing: existing photo can be removed; note cleared', (
      tester,
    ) async {
      phone(tester);
      WaypointEditResult? result;
      await tester.pumpWidget(
        host(
          onResult: (r) => result = r,
          picker: (_) async => null,
          initialPhotoPath: '/tmp/existing.jpg',
          initialNote: 'old note',
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('waypoint-photo-strip')),
        findsOneWidget,
      );
      expect(find.text('old note'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('waypoint-photo-remove-0')));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('waypoint-photo-empty')),
        findsOneWidget,
      );
      final note = find.byKey(const ValueKey('waypoint-note'));
      await tester.ensureVisible(note);
      await tester.enterText(note, '');
      await tester.tap(find.text('Save').last);
      await tester.pumpAndSettle();
      expect(result?.removePhoto, isTrue);
      expect(result?.newPhotoPath, isNull);
      expect(result?.note, isNull);
    });

    testWidgets('editing without touching the photo changes nothing', (
      tester,
    ) async {
      phone(tester);
      WaypointEditResult? result;
      await tester.pumpWidget(
        host(
          onResult: (r) => result = r,
          picker: (_) async => null,
          initialPhotoPath: '/tmp/existing.jpg',
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save').last);
      await tester.pumpAndSettle();
      expect(result?.removePhoto, isFalse);
      expect(result?.newPhotoPath, isNull);
    });
  });
}
