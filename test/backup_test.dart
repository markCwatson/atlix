import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:atlix/services/backup/backup_container.dart';
import 'package:atlix/services/backup/backup_service.dart';
import 'package:atlix/services/saved_photo_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

const _pass = 'correct horse battery staple';
const _app = BackupAppInfo(version: '1.0.25', build: '30', platform: 'ios');
// Small KDF + chunk size keep the tests fast and exercise many chunks.
const _fastKdf = BackupKdfParams(memoryKiB: 64, iterations: 1, parallelism: 1);

void main() {
  late Directory root;
  late Directory docs;
  late Directory tmp;
  late SavedPhotoStore ids;
  late SavedPhotoStore wps;
  late BackupService service;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('atlix_backup_');
    docs = Directory('${root.path}/Documents')..createSync(recursive: true);
    tmp = Directory('${root.path}/tmp')..createSync(recursive: true);
    Hive.init('${root.path}/hive');
    ids = SavedPhotoStore(
      documentsDir: () async => docs,
      tempDir: () async => tmp,
    );
    wps = SavedPhotoStore(
      documentsDir: () async => docs,
      tempDir: () async => tmp,
      folder: SavedPhotoStore.waypointFolderName,
      legacy: SavedPhotoStore.waypointLegacyFolders,
    );
    service = BackupService(
      photos: ids,
      waypointPhotos: wps,
      tempDir: () async => tmp,
      kdf: _fastKdf,
      chunkSize: 4096,
    );
  });

  tearDown(() async {
    await Hive.close();
    root.deleteSync(recursive: true);
  });

  Future<void> photo(SavedPhotoStore s, String name, int size) async {
    final dir = await s.photosDir(create: true);
    final bytes = Uint8List.fromList(
      List.generate(size, (i) => (i * 31 + name.length) & 0xff),
    );
    File('${dir.path}/$name').writeAsBytesSync(bytes);
  }

  Future<void> putList(String box, String key, List<Object?> list) async {
    final b = await Hive.openBox<String>(box);
    await b.put(key, jsonEncode(list));
  }

  Future<void> seed() async {
    await putList('poi_pins', 'pins', [
      {
        'id': 'wp-1',
        'type': 'stand',
        'typeId': 'tree_stand',
        'name': 'North stand',
        'latitude': 45.1,
        'longitude': -63.2,
        'note': 'Morning wind',
        'photoPath': 'wp-1_1.jpg',
        'photoPaths': ['wp-1_1.jpg', 'wp-1_2.jpg'],
        'color': '#FF8800',
        'timestamp': '2026-10-01T10:00:00.000',
        'hikeId': 'hike-1',
      },
      {
        'id': 'wp-2',
        'typeId': 'camp',
        'name': 'Camp',
        'latitude': 45.2,
        'longitude': -63.3,
        'note': null,
        'photoPath': null,
        'photoPaths': <String>[],
        'timestamp': '2026-09-01T10:00:00.000',
      },
    ]);
    await photo(wps, 'wp-1_1.jpg', 9000);
    await photo(wps, 'wp-1_2.jpg', 5000);
    await putList('track_results', 'results', [
      {
        'id': 'tr-1',
        'imagePath': 'tr-1.jpg',
        'kind': 'scat',
        'detections': [
          {'label': 'white_tailed_deer', 'confidence': 0.91},
          {'label': 'moose', 'confidence': 0.05},
        ],
        'latitude': 45.0,
        'longitude': -63.0,
        'timestamp': '2026-10-02T08:30:00.000',
        'imageWidth': 1024,
        'imageHeight': 768,
        'hikeId': 'hike-1',
      },
    ]);
    await photo(ids, 'tr-1.jpg', 12000);
    await putList('plant_results', 'results', [
      {
        'id': 'pl-1',
        'imagePath': 'pl-1.jpg',
        'top': [
          {'species': 'Vaccinium angustifolium', 'confidence': 0.87},
        ],
        'timestamp': '2026-08-15T14:00:00.000',
      },
    ]);
    await photo(ids, 'pl-1.jpg', 7000);
    await putList('trips', 'trips', [
      {
        'id': 'trip-1',
        'name': 'Rut week',
        'startDate': '2026-11-01T00:00:00.000',
        'hikeIds': ['hike-1'],
        'waypointIds': ['wp-1'],
        'items': [
          {'id': 'it-1', 'name': 'Rangefinder', 'checked': true},
        ],
      },
    ]);
    await putList('hike_tracks', 'tracks', [
      {
        'id': 'hike-1',
        'startTime': '2026-10-01T06:00:00.000',
        'points': [
          {'lat': 45.0, 'lng': -63.0, 'timestamp': '2026-10-01T06:00:00.000'},
          {'lat': 45.01, 'lng': -63.01, 'timestamp': '2026-10-01T06:10:00.000'},
        ],
      },
    ]);
    await putList('saved_lines', 'lines', [
      {
        'id': 'line-1',
        'name': 'Shot lane',
        'points': [
          [45.0, -63.0],
          [45.1, -63.1],
        ],
      },
    ]);
    await putList('profiles', 'profile_list', [
      {
        'id': 'rf-1',
        'name': '.308 Win',
        'weaponType': 'rifle',
        'zeroYards': 100,
      },
      {'id': 'sg-1', 'name': '12 ga', 'weaponType': 'shotgun', 'choke': 'IM'},
    ]);
    await putList('weather_profiles', 'profiles', [
      {'id': 'wx-1', 'name': 'Ridge', 'windSpeed': 12.5},
    ]);
    final gpx = await Hive.openBox<String>('gpx_routes');
    await gpx.put(
      'route:r-1',
      jsonEncode({
        'id': 'r-1',
        'name': 'Loop',
        'importedAt': '2026-07-01T00:00:00.000',
      }),
    );
    await gpx.put('active_route_id', 'r-1');
    final cal = await Hive.openBox<String>('shotgun_calibrations');
    await cal.put('cal_sg-1', jsonEncode({'version': 2, 'sigmaScale': 1.1}));
    await cal.put(
      'sessions_sg-1',
      jsonEncode([
        {
          'distanceYards': 30,
          'pelletCoordinates': [
            [1.0, 2.0],
          ],
        },
      ]),
    );
    final settings = await Hive.openBox('settings');
    await settings.put('units_system', 'metric');
    await settings.put('units_temperature', 'celsius');
    await settings.put('activity_profile', 'hiking');
    await settings.put(
      'back_to_camp_target',
      jsonEncode({'lat': 45.0, 'lng': -63.0, 'name': 'Truck'}),
    );
    await settings.put('directions_maps_app', 'google');
    // Excluded on purpose: never exported.
    await settings.put('setback_disclaimer_vintage', '2026-01');
    final profiles = await Hive.openBox<String>('profiles');
    await profiles.put('active_index', '1');
    final wp = await Hive.openBox<String>('waypoint_prefs');
    await wp.put('recent_types', jsonEncode(['tree_stand', 'camp']));
    final pp = await Hive.openBox<List<String>>('pattern_prefs');
    await pp.put('hidden_circles', ['10', '20']);
  }

  Future<Map<String, String>> photoFiles() async {
    final out = <String, String>{};
    for (final s in [ids, wps]) {
      final dir = await s.photosDir();
      if (!dir.existsSync()) continue;
      for (final f in dir.listSync().whereType<File>()) {
        out['${s.folder}/${SavedPhotoStore.fileName(f.path)}'] = base64Encode(
          f.readAsBytesSync(),
        );
      }
    }
    return out;
  }

  Future<void> wipe() async {
    await Hive.deleteFromDisk();
    for (final s in [ids, wps]) {
      final dir = await s.photosDir();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  }

  test('round trip: export, wipe, Replace restores everything', () async {
    await seed();
    final before = await service.readAll();
    final photosBefore = await photoFiles();
    expect(before.keys.toSet(), BackupDomains.allIds.toSet());
    for (final id in BackupDomains.allIds) {
      expect(before[id], isNotEmpty, reason: 'seed covers $id');
    }
    expect(photosBefore, hasLength(4));

    final file = await service.export(passphrase: _pass, app: _app);
    expect(file.path, endsWith('.atlix'));
    final raw = file.readAsBytesSync();
    expect(raw.sublist(0, 6), BackupContainer.magic);
    // No plaintext record data and no temp zip left behind.
    expect(latin1.decode(raw).contains('North stand'), isFalse);
    expect(tmp.listSync().whereType<Directory>(), isEmpty);
    final header = await readBackupHeader(file);
    expect(header.json['app'], {'version': '1.0.25', 'build': '30'});
    expect(header.kdf['name'], 'argon2id');
    expect(header.cipher['name'], 'aes-256-gcm');
    expect(header.includesPhotos, isTrue);

    await wipe();
    Hive.init('${root.path}/hive');
    expect(await photoFiles(), isEmpty);

    final session = await service.open(file, _pass);
    expect(session.counts['waypoints'], 2);
    expect(session.counts['shotgun_calibrations'], 2);
    expect(session.photoCount, 4);
    final result = await service.apply(session, BackupImportMode.replace);
    await session.dispose();
    expect(result.photosRestored, 4);

    expect(await service.readAll(), before);
    expect(await photoFiles(), photosBefore);
    final settings = await Hive.openBox('settings');
    expect(settings.containsKey('setback_disclaimer_vintage'), isFalse);
  });

  test(
    'Replace keeps excluded keys and drops data not in the backup',
    () async {
      await seed();
      final file = await service.export(passphrase: _pass, app: _app);
      final before = await service.readAll();
      await putList('poi_pins', 'pins', [
        {
          'id': 'local-only',
          'name': 'x',
          'timestamp': '2026-12-01T00:00:00.000',
          'photoPaths': <String>[],
        },
      ]);
      final s = await service.open(file, _pass);
      await service.apply(s, BackupImportMode.replace);
      await s.dispose();
      expect(await service.readAll(), before);
      final settings = await Hive.openBox('settings');
      expect(settings.get('setback_disclaimer_vintage'), '2026-01');
    },
  );

  test('Merge skips duplicates by id and keeps local data', () async {
    await seed();
    final file = await service.export(passphrase: _pass, app: _app);

    // Local changes after the export.
    await putList('poi_pins', 'pins', [
      {
        'id': 'wp-2',
        'typeId': 'camp',
        'name': 'Camp (renamed locally)',
        'latitude': 45.2,
        'longitude': -63.3,
        'photoPaths': <String>[],
        'timestamp': '2026-09-01T10:00:00.000',
      },
      {
        'id': 'wp-local',
        'name': 'New local pin',
        'photoPaths': <String>[],
        'timestamp': '2026-12-01T00:00:00.000',
      },
    ]);
    final wpDir = await wps.photosDir();
    wpDir.deleteSync(recursive: true);
    final settings = await Hive.openBox('settings');
    await settings.put('units_system', 'imperial');
    await settings.delete('directions_maps_app');
    final gpx = await Hive.openBox<String>('gpx_routes');
    await gpx.delete('route:r-1');

    final s = await service.open(file, _pass);
    final r = await service.apply(s, BackupImportMode.merge);
    await s.dispose();

    final pins =
        jsonDecode((await Hive.openBox<String>('poi_pins')).get('pins')!)
            as List;
    final byId = {for (final p in pins) (p as Map)['id']: p};
    expect(pins, hasLength(3));
    expect(byId['wp-2']!['name'], 'Camp (renamed locally)');
    // Newest first after merging.
    expect(pins.map((p) => (p as Map)['id']).toList(), [
      'wp-local',
      'wp-1',
      'wp-2',
    ]);
    expect(r.added['waypoints'], 1);
    expect(r.skipped['waypoints'], 1);
    expect(File('${wpDir.path}/wp-1_1.jpg').existsSync(), isTrue);
    expect(r.skipped['trips'], 1);
    expect(settings.get('units_system'), 'imperial');
    expect(settings.get('directions_maps_app'), 'google');
    expect(gpx.get('route:r-1'), isNotNull);

    // Merging the same file again adds nothing.
    final s2 = await service.open(file, _pass);
    final r2 = await service.apply(s2, BackupImportMode.merge);
    await s2.dispose();
    expect(r2.added.values.every((v) => v == 0), isTrue);
  });

  test('wrong passphrase is reported as such', () async {
    await seed();
    final file = await service.export(passphrase: _pass, app: _app);
    await expectLater(
      service.open(file, 'not the passphrase'),
      throwsA(isA<BackupWrongPassphraseException>()),
    );
    expect(tmp.listSync().whereType<Directory>(), isEmpty);
  });

  group('tampering', () {
    late File file;
    late Uint8List bytes;
    setUp(() async {
      await seed();
      file = await service.export(passphrase: _pass, app: _app);
      bytes = file.readAsBytesSync();
    });

    test('a flipped ciphertext byte is detected', () async {
      final b = Uint8List.fromList(bytes);
      b[b.length - 100] ^= 0x01;
      file.writeAsBytesSync(b);
      await expectLater(
        service.open(file, _pass),
        throwsA(isA<BackupCorruptException>()),
      );
    });

    test('an edited header is detected', () async {
      final text = latin1.decode(bytes);
      final i = text.indexOf('"platform":"ios"');
      expect(i, greaterThan(0));
      final b = Uint8List.fromList(bytes);
      b.setRange(i, i + 16, latin1.encode('"platform":"iOs"'));
      file.writeAsBytesSync(b);
      await expectLater(
        service.open(file, _pass),
        throwsA(isA<BackupCorruptException>()),
      );
    });

    test('a truncated file is detected', () async {
      file.writeAsBytesSync(bytes.sublist(0, bytes.length - 4096 - 16));
      await expectLater(
        service.open(file, _pass),
        throwsA(isA<BackupCorruptException>()),
      );
    });

    test('a non-backup file is rejected', () async {
      file.writeAsStringSync('<gpx></gpx>');
      await expectLater(
        service.open(file, _pass),
        throwsA(isA<BackupNotAtlixFileException>()),
      );
    });
  });

  test('a newer container version is unsupported', () async {
    await seed();
    final file = await service.export(passphrase: _pass, app: _app);
    final b = file.readAsBytesSync();
    b[6] = 0;
    b[7] = 2;
    file.writeAsBytesSync(b);
    await expectLater(
      service.open(file, _pass),
      throwsA(isA<BackupUnsupportedVersionException>()),
    );
  });

  test('schema migrations: newer is unsupported, older is upgraded', () {
    expect(
      () => BackupMigrations.migrate(backupSchemaVersion + 1, {}),
      throwsA(isA<BackupUnsupportedVersionException>()),
    );
    expect(BackupMigrations.migrate(1, {'trips': []}), {'trips': []});
    final upgraded = BackupMigrations.migrate(
      1,
      {
        'trips': [
          {'id': 't', 'title': 'Old'},
        ],
      },
      to: 2,
      using: {
        1: (d) => {
          ...d,
          'trips': [
            for (final t in d['trips']!)
              {'id': (t as Map)['id'], 'name': t['title']},
          ],
        },
      },
    );
    expect(upgraded['trips'], [
      {'id': 't', 'name': 'Old'},
    ]);
    expect(
      () => BackupMigrations.migrate(1, {}, to: 3, using: {1: (d) => d}),
      throwsA(isA<BackupUnsupportedVersionException>()),
    );
  });

  test('export without photos', () async {
    await seed();
    final withPhotos = await service.export(passphrase: _pass, app: _app);
    final fullSize = withPhotos.lengthSync();
    final file = await service.export(
      passphrase: _pass,
      app: _app,
      includePhotos: false,
    );
    expect(file.lengthSync(), lessThan(fullSize - 30000));
    expect((await readBackupHeader(file)).includesPhotos, isFalse);
    final s = await service.open(file, _pass);
    expect(s.photoCount, 0);
    final wp = s.domains['waypoints']!.cast<Map>().firstWhere(
      (p) => p['id'] == 'wp-1',
    );
    expect(wp['photoPaths'], isEmpty);
    expect(wp['photoPath'], isNull);
    expect(wp['note'], 'Morning wind');
    final tr = s.domains['track_ids']!.single as Map;
    expect(tr['imagePath'], 'tr-1.jpg');
    await s.dispose();
  });

  test('estimate reports data and photo sizes', () async {
    await seed();
    final e = await service.estimate();
    expect(e.photoCount, 4);
    expect(e.photoBytes, 9000 + 5000 + 12000 + 7000);
    expect(e.total(false), e.dataBytes);
  });

  test('recommended KDF parameters', () {
    expect(BackupKdfParams.recommended.memoryKiB, 32768);
    expect(BackupKdfParams.recommended.iterations, 3);
    expect(BackupKdfParams.recommended.parallelism, 1);
  });
}
