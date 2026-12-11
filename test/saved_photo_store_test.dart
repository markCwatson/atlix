import 'dart:convert';
import 'dart:io';

import 'package:atlix/models/detection.dart';
import 'package:atlix/models/plant_result.dart';
import 'package:atlix/models/track_result.dart';
import 'package:atlix/services/photo_cleanup.dart';
import 'package:atlix/services/plant_service.dart';
import 'package:atlix/services/saved_photo_store.dart';
import 'package:atlix/services/track_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  late Directory root; // stands in for the iOS app container
  late Directory docs;
  late Directory tmp;
  late SavedPhotoStore store;

  SavedPhotoStore storeFor(Directory d) =>
      SavedPhotoStore(documentsDir: () async => d, tempDir: () async => tmp);

  setUp(() async {
    root = Directory.systemTemp.createTempSync('atlix_photos_');
    docs = Directory('${root.path}/container1/Documents')
      ..createSync(recursive: true);
    tmp = Directory('${root.path}/container1/tmp')..createSync(recursive: true);
    Hive.init(docs.path);
    store = storeFor(docs);
  });

  tearDown(() async {
    await Hive.close();
    root.deleteSync(recursive: true);
  });

  File write(String path, [String body = 'jpeg-bytes']) {
    final f = File(path)..createSync(recursive: true);
    f.writeAsStringSync(body);
    return f;
  }

  TrackResult track(String id, String imagePath) => TrackResult(
    id: id,
    imagePath: imagePath,
    traceType: TraceType.feces,
    detections: const [
      Detection(x1: 0, y1: 0, x2: 0, y2: 0, className: 'Deer', confidence: 0.9),
    ],
    timestamp: DateTime(2026, 12, 1),
    imageWidth: 10,
    imageHeight: 10,
  );

  PlantResult plant(String id, String imagePath) => PlantResult(
    id: id,
    imagePath: imagePath,
    plantPart: PlantPart.leaf,
    predictions: const [],
    timestamp: DateTime(2026, 12, 1),
    imageWidth: 10,
    imageHeight: 10,
  );

  Future<List<dynamic>> rawRecords(String box) async {
    final b = await Hive.openBox<String>(box);
    return jsonDecode(b.get('results')!) as List;
  }

  group('SavedPhotoStore', () {
    test('importPhoto copies the file and returns only a file name', () async {
      final src = write('${tmp.path}/IMG_1.JPG', 'abc');
      final name = await store.importPhoto(src.path, 'id-1');
      expect(name, 'id-1.JPG');
      expect(SavedPhotoStore.isRelative(name), isTrue);
      final f = await store.find(name);
      expect(f!.readAsStringSync(), 'abc');
      expect(f.path, startsWith(docs.path));
    });

    test('importPhoto fails loudly when the source is gone', () async {
      expect(
        store.importPhoto('${tmp.path}/nope.jpg', 'id-2'),
        throwsA(isA<FileSystemException>()),
      );
    });

    test('a stored name still resolves after the container moves', () async {
      final name = await store.importPhoto(
        write('${tmp.path}/a.jpg').path,
        'x',
      );
      // iOS update: same data, new container path.
      final moved = Directory('${root.path}/container2/Documents')
        ..createSync(recursive: true);
      Directory(
        '${docs.path}/${SavedPhotoStore.folderName}',
      ).renameSync('${moved.path}/${SavedPhotoStore.folderName}');
      final store2 = storeFor(moved);
      final f = await store2.find(name);
      expect(f, isNotNull);
      expect(f!.path, startsWith(moved.path));
    });

    test(
      'adopt finds a legacy-folder photo by file name and moves it',
      () async {
        write('${docs.path}/plants/p1.jpg', 'legacy');
        // The record still holds the old container's absolute path.
        final name = await store.adopt(
          '/old/container/Documents/plants/p1.jpg',
          'p1',
        );
        expect(name, 'p1.jpg');
        expect(
          File(
            '${docs.path}/${SavedPhotoStore.folderName}/p1.jpg',
          ).readAsStringSync(),
          'legacy',
        );
        expect(File('${docs.path}/plants/p1.jpg').existsSync(), isFalse);
      },
    );

    test('adopt falls back to the old absolute path, then tmp', () async {
      final old = write('${root.path}/elsewhere/p2.jpg', 'old-abs');
      expect(await store.adopt(old.path, 'p2'), 'p2.jpg');
      write('${tmp.path}/p3.jpg', 'from-tmp');
      expect(await store.adopt('/gone/p3.jpg', 'p3'), 'p3.jpg');
      expect(
        File(
          '${docs.path}/${SavedPhotoStore.folderName}/p3.jpg',
        ).readAsStringSync(),
        'from-tmp',
      );
    });

    test('adopt returns null when the photo is gone everywhere', () async {
      expect(await store.adopt('/gone/none.jpg', 'none'), isNull);
    });

    test('delete removes every stored copy', () async {
      write('${docs.path}/${SavedPhotoStore.folderName}/d.jpg');
      write('${docs.path}/tracks/d.jpg');
      await store.delete('/old/Documents/tracks/d.jpg');
      expect(await store.find('d.jpg'), isNull);
    });

    test('deleteOrphans removes only unreferenced files', () async {
      write('${docs.path}/${SavedPhotoStore.folderName}/keep.jpg');
      write('${docs.path}/${SavedPhotoStore.folderName}/orphan.jpg');
      write('${docs.path}/tracks/old-orphan.jpg');
      final removed = await store.deleteOrphans({'keep.jpg'});
      expect(removed, 2);
      expect(await store.find('keep.jpg'), isNotNull);
      expect(await store.find('orphan.jpg'), isNull);
    });
  });

  group('TrackService', () {
    test('save stores a file name, not an absolute path', () async {
      final svc = TrackService(photos: store);
      final saved = await svc.saveResult(
        track('t1', write('${tmp.path}/cam.jpg').path),
      );
      expect(File(saved.imagePath).existsSync(), isTrue);
      expect(File(saved.imagePath).path, startsWith(docs.path));
      final raw = await rawRecords('track_results');
      expect(raw.single['imagePath'], 't1.jpg');
    });

    test('the photo survives a changed container path', () async {
      final svc = TrackService(photos: store);
      await svc.saveResult(track('t2', write('${tmp.path}/lib.jpg').path));
      await Hive.close();

      final moved = Directory('${root.path}/container2/Documents')
        ..createSync(recursive: true);
      for (final e in docs.listSync()) {
        e.renameSync(
          '${moved.path}/${e.uri.pathSegments.where((s) => s.isNotEmpty).last}',
        );
      }
      Hive.init(moved.path);
      final loaded = await TrackService(photos: storeFor(moved)).loadResults();
      expect(loaded.single.imagePath, startsWith(moved.path));
      expect(File(loaded.single.imagePath).existsSync(), isTrue);
    });

    test(
      'migrates an old absolute-path record (photo in legacy folder)',
      () async {
        write('${docs.path}/tracks/old1.jpg', 'legacy-track');
        final box = await Hive.openBox<String>('track_results');
        final legacy = track(
          'old1',
          '/var/mobile/Containers/OLD/Documents/tracks/old1.jpg',
        );
        await box.put('results', jsonEncode([legacy.toJson()]));

        final loaded = await TrackService(photos: store).loadResults();
        expect(
          File(loaded.single.imagePath).readAsStringSync(),
          'legacy-track',
        );
        expect(loaded.single.imagePath, contains(SavedPhotoStore.folderName));
        expect(
          (await rawRecords('track_results')).single['imagePath'],
          'old1.jpg',
        );
        expect(File('${docs.path}/tracks/old1.jpg').existsSync(), isFalse);
      },
    );

    test(
      'keeps the record, with a missing file, when the photo is gone',
      () async {
        final box = await Hive.openBox<String>('track_results');
        final gone = track('gone', '/var/mobile/OLD/Documents/tracks/gone.jpg');
        await box.put('results', jsonEncode([gone.toJson()]));
        final loaded = await TrackService(photos: store).loadResults();
        expect(loaded, hasLength(1));
        expect(File(loaded.single.imagePath).existsSync(), isFalse);
      },
    );

    test('delete removes the stored photo; delete-all leaves none', () async {
      final svc = TrackService(photos: store);
      final a = await svc.saveResult(
        track('a', write('${tmp.path}/a.jpg').path),
      );
      final b = await svc.saveResult(
        track('b', write('${tmp.path}/b.jpg').path),
      );
      await svc.deleteResult('a');
      expect(File(a.imagePath).existsSync(), isFalse);
      expect(File(b.imagePath).existsSync(), isTrue);
      for (final r in await svc.loadResults()) {
        await svc.deleteResult(r.id);
      }
      expect(
        Directory('${docs.path}/${SavedPhotoStore.folderName}').listSync(),
        isEmpty,
      );
    });

    test('deleting a migrated legacy record also removes its photo', () async {
      write('${docs.path}/tracks/m.jpg');
      final box = await Hive.openBox<String>('track_results');
      await box.put(
        'results',
        jsonEncode([track('m', '/OLD/Documents/tracks/m.jpg').toJson()]),
      );
      final svc = TrackService(photos: store);
      await svc.deleteResult('m');
      expect(await store.find('m.jpg'), isNull);
    });
  });

  group('PlantService', () {
    test('save, migrate and delete mirror the track behaviour', () async {
      final svc = PlantService(photos: store);
      final saved = await svc.saveResult(
        plant('pl1', write('${tmp.path}/leaf.jpeg').path),
      );
      expect(
        (await rawRecords('plant_results')).single['imagePath'],
        'pl1.jpeg',
      );
      expect(File(saved.imagePath).existsSync(), isTrue);

      // Old-style record next to it.
      write('${docs.path}/plants/pl0.jpg', 'legacy-plant');
      final box = await Hive.openBox<String>('plant_results');
      final all = (jsonDecode(box.get('results')!) as List)
          .cast<Map<String, dynamic>>();
      all.add(plant('pl0', '/OLD/Documents/plants/pl0.jpg').toJson());
      await box.put('results', jsonEncode(all));

      final loaded = await svc.loadResults();
      expect(loaded, hasLength(2));
      expect(loaded.every((r) => File(r.imagePath).existsSync()), isTrue);
      expect(
        (await rawRecords('plant_results')).map((r) => r['imagePath']),
        containsAll(['pl1.jpeg', 'pl0.jpg']),
      );

      await svc.deleteResult('pl0');
      await svc.deleteResult('pl1');
      expect(
        Directory('${docs.path}/${SavedPhotoStore.folderName}').listSync(),
        isEmpty,
      );
    });
  });

  group('cleanupOrphanPhotos', () {
    test('removes unreferenced photos and keeps referenced ones', () async {
      final tracks = TrackService(photos: store);
      final plants = PlantService(photos: store);
      final t = await tracks.saveResult(
        track('t', write('${tmp.path}/t.jpg').path),
      );
      final p = await plants.saveResult(
        plant('p', write('${tmp.path}/p.jpg').path),
      );
      final orphan = write(
        '${docs.path}/${SavedPhotoStore.folderName}/zzz.jpg',
      );

      final removed = await cleanupOrphanPhotos(
        plants: plants,
        tracks: tracks,
        photos: store,
      );
      expect(removed, 1);
      expect(orphan.existsSync(), isFalse);
      expect(File(t.imagePath).existsSync(), isTrue);
      expect(File(p.imagePath).existsSync(), isTrue);
    });

    test('does nothing when the records cannot be read', () async {
      final box = await Hive.openBox<String>('track_results');
      await box.put('results', 'not json');
      final orphan = write(
        '${docs.path}/${SavedPhotoStore.folderName}/keep.jpg',
      );
      final removed = await cleanupOrphanPhotos(
        plants: PlantService(photos: store),
        tracks: TrackService(photos: store),
        photos: store,
      );
      expect(removed, 0);
      expect(orphan.existsSync(), isTrue);
    });
  });
}
