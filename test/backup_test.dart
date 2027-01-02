import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:atlix/services/backup/backup_container.dart';
import 'package:atlix/services/backup/backup_service.dart';
import 'package:atlix/services/saved_photo_store.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'backup_fixtures.dart';

const _pass = 'correct horse battery staple';
const _app = BackupAppInfo(version: '1.0.25', build: '30', platform: 'ios');
// Small KDF + chunk size keep the tests fast and exercise many chunks.
const _fastKdf = BackupKdfParams(memoryKiB: 64, iterations: 1, parallelism: 1);

String _hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

void main() {
  late Directory root;
  late Directory docs;
  late Directory tmp;
  late Directory support;
  late SavedPhotoStore ids;
  late SavedPhotoStore wps;
  late BackupService service;
  var spaceOk = true;

  BackupService newService() => BackupService(
    photos: ids,
    waypointPhotos: wps,
    tempDir: () async => tmp,
    supportDir: () async => support,
    freeSpaceCheck: (dir, bytes) async => spaceOk,
    kdf: _fastKdf,
    chunkSize: 4096,
  );

  setUp(() async {
    spaceOk = true;
    root = Directory.systemTemp.createTempSync('atlix_backup_');
    docs = Directory('${root.path}/Documents')..createSync(recursive: true);
    tmp = Directory('${root.path}/tmp')..createSync(recursive: true);
    support = Directory('${root.path}/support')..createSync(recursive: true);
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
    service = newService();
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
    await putList('waypoint_folders', 'folders', [
      waypointFolderJson('folder-1', name: 'North 40'),
    ]);
    await putList('stand_groups', 'groups', [
      {
        'id': 'group-1',
        'name': 'North Ridge Area',
        'standPoiIds': ['wp-1'],
        'createdAt': '2026-12-30T10:00:00.000Z',
        'updatedAt': '2026-12-30T10:00:00.000Z',
      },
    ]);
    await putList('poi_pins', 'pins', [
      {
        ...poiJson(
          'wp-1',
          name: 'North stand',
          photos: ['wp-1_1.jpg', 'wp-1_2.jpg'],
          note: 'Morning wind',
        ),
        'color': '#FF8800',
        'hikeId': 'hike-1',
      },
      poiJson('wp-2', name: 'Camp', timestamp: '2026-09-01T10:00:00.000'),
    ]);
    await photo(wps, 'wp-1_1.jpg', 9000);
    await photo(wps, 'wp-1_2.jpg', 5000);
    await putList('track_results', 'results', [trackJson('tr-1', 'tr-1.jpg')]);
    await photo(ids, 'tr-1.jpg', 12000);
    await putList('plant_results', 'results', [plantJson('pl-1', 'pl-1.jpg')]);
    await photo(ids, 'pl-1.jpg', 7000);
    await putList('trips', 'trips', [tripJson('trip-1')]);
    await putList('hike_tracks', 'tracks', [hikeJson('hike-1')]);
    await putList('saved_lines', 'lines', [lineJson('line-1')]);
    await putList('profiles', 'profile_list', [
      rifleJson('rf-1'),
      shotgunJson('sg-1'),
    ]);
    await putList('weather_profiles', 'profiles', [weatherJson('wx-1')]);
    final gpx = await Hive.openBox<String>('gpx_routes');
    await gpx.put('route:r-1', jsonEncode(gpxRouteJson('r-1')));
    await gpx.put('active_route_id', 'r-1');
    final cal = await Hive.openBox<String>('shotgun_calibrations');
    await cal.put('cal_sg-1', calJson());
    await cal.put('sessions_sg-1', sessionsJson());
    final myCamps = await Hive.openBox<String>('camping_my_camps_v1');
    await myCamps.put(
      'camp-1',
      jsonEncode(myCampJson('camp-1', photoPath: 'camp-1.jpg')),
    );
    await photo(wps, 'camp-1.jpg', 6000);
    final campTrips = await Hive.openBox<String>('camping_trips_v1');
    await campTrips.put('ctrip-1', jsonEncode(campingTripJson('ctrip-1')));
    final spots = await Hive.openBox<String>('hunting_spots_v1');
    await spots.put(
      'spot-1',
      jsonEncode({
        'id': 'spot-1',
        'standPoiId': 'p1',
        'name': 'North Stand Spot',
        'visibility': {
          'showScentCone': true,
          'showGoodWindTicks': true,
          'showWalkInRoute': true,
          'showParking': true,
          'showLinkedPois': true,
          'showMeasurements': true,
          'showBallistics': true,
        },
        'createdAt': '2026-10-01T10:00:00.000Z',
        'updatedAt': '2026-10-01T10:00:00.000Z',
      }),
    );
    final settings = await Hive.openBox('settings');
    await settings.put('units_system', 'metric');
    await settings.put('units_temperature', 'celsius');
    await settings.put('activity_profile', 'hunting');
    await settings.put(
      'back_to_camp_target',
      jsonEncode({'latitude': 45.0, 'longitude': -63.0, 'name': 'Truck'}),
    );
    await settings.put('directions_maps_app', 'google');
    await settings.put('hike_calorie_body_weight_kg', 82.5);
    await settings.put('hike_calorie_pack_weight_kg', 12.0);
    await settings.put('hike_calorie_terrain', 'lightBrush');
    await settings.put('gps_hud_visible', false);
    await settings.put('gps_hud_collapsed', false);
    // Excluded on purpose: never exported.
    await settings.put('setback_disclaimer_vintage', '2026-01');
    final profiles = await Hive.openBox<String>('profiles');
    await profiles.put('active_index', '1');
    final wp = await Hive.openBox<String>('waypoint_prefs');
    await wp.put('recent_types', jsonEncode(['tree_stand', 'camp']));
    final pp = await Hive.openBox<List<String>>('pattern_prefs');
    await pp.put('hidden_circles', ['10', '20']);
    File(
      '${docs.path}/star_finder_prefs_v1.json',
    ).writeAsStringSync(jsonEncode(starFinderPrefsJson()));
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

  /// Everything a restore could touch, for before/after comparisons.
  Future<Map<String, Object?>> deviceState() async => {
    'data': await service.readAll(),
    'photos': await photoFiles(),
    'dirs':
        (docs.listSync().map((e) => SavedPhotoStore.fileName(e.path)).toList()
          ..sort()),
    'restoreDir': Directory('${support.path}/backup_restore').existsSync(),
  };

  Future<void> wipe() async {
    await Hive.deleteFromDisk();
    for (final s in [ids, wps]) {
      final dir = await s.photosDir();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
    final starPrefs = File('${docs.path}/star_finder_prefs_v1.json');
    if (starPrefs.existsSync()) starPrefs.deleteSync();
    Hive.init('${root.path}/hive');
  }

  List<int> dom(String id, List<Object?> records) => utf8.encode(
    jsonEncode({'domain': id, 'schemaVersion': 1, 'records': records}),
  );

  /// A hand-built backup. Counts are derived from the data entries unless
  /// [counts] is given.
  Future<File> craft(
    Map<String, List<int>> files, {
    bool includePhotos = true,
    Map<String, int>? counts,
  }) async {
    final entries = <String, dynamic>{};
    final derived = <String, int>{};
    final archive = Archive();
    files.forEach((name, bytes) {
      entries[name] = {
        'sha256': _hex(Sha256().toSync().hashSync(bytes).bytes),
        'bytes': bytes.length,
      };
      archive.addFile(ArchiveFile.bytes(name, bytes));
      if (name.startsWith('data/')) {
        try {
          final j = jsonDecode(utf8.decode(bytes)) as Map;
          derived['${j['domain']}'] = (j['records'] as List).length;
        } catch (_) {}
      }
    });
    final manifest = {
      'format': 'atlix-backup',
      'schemaVersion': 1,
      'includesPhotos': includePhotos,
      'counts': counts ?? derived,
      'entries': entries,
    };
    archive.addFile(
      ArchiveFile.bytes('manifest.json', utf8.encode(jsonEncode(manifest))),
    );
    final zip = File('${root.path}/crafted.zip')
      ..writeAsBytesSync(ZipEncoder().encode(archive));
    final out = File('${root.path}/crafted.atlix');
    await encryptBackupFile(
      plain: zip,
      out: out,
      passphrase: _pass,
      params: _fastKdf,
      chunkSize: 4096,
      headerFields: {
        'format': 'atlix-backup',
        'schemaVersion': 1,
        'includesPhotos': includePhotos,
      },
    );
    return out;
  }

  test('round trip: export, wipe, Replace restores everything', () async {
    await seed();
    final before = await service.readAll();
    final photosBefore = await photoFiles();
    expect(before.keys.toSet(), BackupDomains.allIds.toSet());
    for (final id in BackupDomains.allIds) {
      expect(before[id], isNotEmpty, reason: 'seed covers $id');
    }
    expect(photosBefore, hasLength(5));

    final file = await service.export(passphrase: _pass, app: _app);
    expect(file.path, endsWith('.atlix'));
    final raw = file.readAsBytesSync();
    expect(raw.sublist(0, 6), BackupContainer.magic);
    expect(latin1.decode(raw).contains('North stand'), isFalse);
    expect(tmp.listSync().whereType<Directory>(), isEmpty);
    final header = await readBackupHeader(file);
    expect(header.json['app'], {'version': '1.0.25', 'build': '30'});
    expect(header.kdf['name'], 'argon2id');
    expect(header.cipher['name'], 'aes-256-gcm');
    expect(header.includesPhotos, isTrue);

    await wipe();
    expect(await photoFiles(), isEmpty);

    final session = await service.open(file, _pass);
    expect(session.counts['waypoints'], 2);
    expect(session.counts['shotgun_calibrations'], 2);
    expect(session.photoCount, 5);
    final result = await service.apply(session, BackupImportMode.replace);
    await session.dispose();
    expect(result.photosRestored, 5);

    expect(await service.readAll(), before);
    expect(await photoFiles(), photosBefore);
    final settings = await Hive.openBox('settings');
    expect(settings.containsKey('setback_disclaimer_vintage'), isFalse);
    // Transaction files and folder swaps are cleaned up.
    expect(Directory('${support.path}/backup_restore').existsSync(), isFalse);
    expect(
      docs.listSync().map((e) => SavedPhotoStore.fileName(e.path)).toSet(),
      {'identification_photos', 'star_finder_prefs_v1.json', 'waypoint_photos'},
    );
  });

  test(
    'Replace keeps excluded keys and drops data not in the backup',
    () async {
      await seed();
      final file = await service.export(passphrase: _pass, app: _app);
      final before = await service.readAll();
      await putList('poi_pins', 'pins', [poiJson('local-only')]);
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

    await putList('poi_pins', 'pins', [
      poiJson(
        'wp-2',
        name: 'Camp (renamed locally)',
        timestamp: '2026-09-01T10:00:00.000',
      ),
      poiJson('wp-local', timestamp: '2026-12-01T00:00:00.000'),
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

    final s2 = await service.open(file, _pass);
    final r2 = await service.apply(s2, BackupImportMode.merge);
    await s2.dispose();
    expect(r2.added.values.every((v) => v == 0), isTrue);
  });

  group('Merge keeps the active weapon profile', () {
    test('local [A, B] with B active, merged with [C]', () async {
      final p = await Hive.openBox<String>('profiles');
      await p.put(
        'profile_list',
        jsonEncode([
          rifleJson('A', name: 'Local A'),
          rifleJson('B', name: 'Local B'),
        ]),
      );
      await p.put('active_index', '1');
      final f = await craft({
        'data/weapon_profiles.json': dom('weapon_profiles', [
          rifleJson('C', name: 'Backup C'),
        ]),
        'data/settings.json': dom('settings', [
          {'box': 'profiles', 'key': 'active_index', 'value': '0'},
        ]),
      });
      final s = await service.open(f, _pass);
      await service.apply(s, BackupImportMode.merge);
      await s.dispose();
      final list = jsonDecode(p.get('profile_list')!) as List;
      final idx = int.parse(p.get('active_index')!);
      expect(list.map((e) => (e as Map)['id']).toList(), ['A', 'B', 'C']);
      expect((list[idx] as Map)['id'], 'B');
    });

    test('no local profiles: the backup active profile is used', () async {
      final f = await craft({
        'data/weapon_profiles.json': dom('weapon_profiles', [
          rifleJson('C'),
          rifleJson('D'),
        ]),
        'data/settings.json': dom('settings', [
          {'box': 'profiles', 'key': 'active_index', 'value': '1'},
        ]),
      });
      final s = await service.open(f, _pass);
      await service.apply(s, BackupImportMode.merge);
      await s.dispose();
      final p = await Hive.openBox<String>('profiles');
      final list = jsonDecode(p.get('profile_list')!) as List;
      expect((list[int.parse(p.get('active_index')!)] as Map)['id'], 'D');
    });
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
      // Corrupt open leaves no temp dirs.
      expect(tmp.listSync().whereType<Directory>(), isEmpty);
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
    b[7] = BackupContainer.maxContainerVersion + 1;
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

  test(
    'Replace from a no-photos backup keeps referenced local photos',
    () async {
      await seed();
      final file = await service.export(
        passphrase: _pass,
        app: _app,
        includePhotos: false,
      );
      await photo(ids, 'orphan-unreferenced.jpg', 100);
      final s = await service.open(file, _pass);
      await service.apply(s, BackupImportMode.replace);
      await s.dispose();
      final photos = await photoFiles();
      // Identification records still reference their photos: kept.
      expect(photos.keys, contains('identification_photos/tr-1.jpg'));
      expect(photos.keys, contains('identification_photos/pl-1.jpg'));
      expect(
        photos.keys,
        isNot(contains('identification_photos/orphan-unreferenced.jpg')),
      );
      // Waypoints came back without photos, so theirs are gone.
      expect(
        photos.keys.where((k) => k.startsWith('waypoint_photos/')),
        isEmpty,
      );
    },
  );

  test('estimate reports data and photo sizes', () async {
    await seed();
    final e = await service.estimate();
    expect(e.photoCount, 5);
    expect(e.photoBytes, 9000 + 5000 + 6000 + 12000 + 7000);
    expect(e.total(false), e.dataBytes);
  });

  test('export finds photos left at an old absolute path', () async {
    final old = File('${root.path}/old_container/tr-9.jpg')
      ..createSync(recursive: true)
      ..writeAsBytesSync(List.filled(321, 3));
    await putList('track_results', 'results', [trackJson('tr-9', old.path)]);
    final f = await service.export(passphrase: _pass, app: _app);
    final s = await service.open(f, _pass);
    expect(s.media.keys, contains('tr-9.jpg'));
    await s.dispose();
  });

  test('recommended KDF parameters', () {
    expect(BackupKdfParams.recommended.memoryKiB, 32768);
    expect(BackupKdfParams.recommended.iterations, 3);
    expect(BackupKdfParams.recommended.parallelism, 1);
  });

  group('Replace all is validated up front and atomic', () {
    test('a malformed record is rejected before anything changes', () async {
      await seed();
      final before = await deviceState();
      final f = await craft({
        'data/waypoints.json': dom('waypoints', [poiJson('b-wp')]),
        'data/trips.json': dom('trips', ['not-a-map']),
      });
      await expectLater(
        service.open(f, _pass),
        throwsA(isA<BackupCorruptException>()),
      );
      expect(await deviceState(), before);
    });

    test('a record that fails the model decode is rejected', () async {
      await seed();
      final before = await deviceState();
      final f = await craft({
        'data/waypoints.json': dom('waypoints', [
          poiJson('ok'),
          {'id': 'bad', 'name': 'no coordinates'},
        ]),
      });
      await expectLater(
        service.open(f, _pass),
        throwsA(isA<BackupCorruptException>()),
      );
      expect(await deviceState(), before);
    });

    test(
      'bad setting values, count mismatches and missing photos are rejected',
      () async {
        for (final files in <Map<String, List<int>>>[
          {
            'data/settings.json': dom('settings', [
              {'box': 'settings', 'key': 'units_system', 'value': 42},
            ]),
          },
          {
            'data/settings.json': dom('settings', [
              {'box': 'settings', 'key': 'units_system', 'value': 'furlongs'},
            ]),
          },
          {
            'data/waypoints.json': dom('waypoints', [
              poiJson('p', photos: ['missing.jpg']),
            ]),
          },
          {
            'data/trips.json': utf8.encode(
              jsonEncode({'domain': 'waypoints', 'records': []}),
            ),
          },
        ]) {
          final f = await craft(files);
          await expectLater(
            service.open(f, _pass),
            throwsA(isA<BackupCorruptException>()),
            reason: files.keys.join(),
          );
        }
        final f = await craft(
          {
            'data/trips.json': dom('trips', [tripJson('t')]),
          },
          counts: {'trips': 2},
        );
        await expectLater(
          service.open(f, _pass),
          throwsA(isA<BackupCorruptException>()),
        );
      },
    );

    test('unknown domains are ignored', () async {
      final f = await craft({
        'data/future_thing.json': dom('future_thing', [
          {'x': 1},
        ]),
        'data/trips.json': dom('trips', [tripJson('t')]),
      });
      final s = await service.open(f, _pass);
      expect(s.domains.keys, ['trips']);
      await s.dispose();
    });

    test('a domain missing from the backup is preserved', () async {
      await seed();
      final tripsBefore = (await Hive.openBox<String>('trips')).get('trips');
      final photosBefore = await photoFiles();
      final f = await craft({'data/waypoints.json': dom('waypoints', [])});
      final s = await service.open(f, _pass);
      await service.apply(s, BackupImportMode.replace);
      await s.dispose();
      expect((await Hive.openBox<String>('trips')).get('trips'), tripsBefore);
      expect((await Hive.openBox<String>('poi_pins')).get('pins'), isNull);
      final photos = await photoFiles();
      // Identification photos belong to domains not in the backup: kept.
      expect(
        photos['identification_photos/tr-1.jpg'],
        photosBefore['identification_photos/tr-1.jpg'],
      );
      // My Camps (missing from the backup) keeps its photo in waypoint_photos/.
      expect(
        photos.keys.where((k) => k.startsWith('waypoint_photos/')).toList(),
        ['waypoint_photos/camp-1.jpg'],
      );
    });

    test('a failure part-way through rolls back fully', () async {
      await seed();
      final file = await service.export(passphrase: _pass, app: _app);
      await putList('poi_pins', 'pins', [
        poiJson('local', photos: ['local_1.jpg']),
      ]);
      await photo(wps, 'local_1.jpg', 400);
      await putList('trips', 'trips', [tripJson('local-trip', name: 'Mine')]);
      final before = await deviceState();
      service.debugStageHook = (stage) async {
        if (stage == 'write:3') throw const FileSystemException('disk full');
      };
      final s = await service.open(file, _pass);
      await expectLater(
        service.apply(s, BackupImportMode.replace),
        throwsA(isA<BackupRestoreFailedException>()),
      );
      await s.dispose();
      expect(await deviceState(), before);
    });

    test('Merge failures roll back too', () async {
      await seed();
      final file = await service.export(passphrase: _pass, app: _app);
      await wipe();
      await putList('trips', 'trips', [tripJson('local-trip')]);
      final before = await deviceState();
      service.debugStageHook = (stage) async {
        if (stage == 'write:1') throw StateError('boom');
      };
      final s = await service.open(file, _pass);
      await expectLater(
        service.apply(s, BackupImportMode.merge),
        throwsA(isA<BackupRestoreFailedException>()),
      );
      await s.dispose();
      expect(await deviceState(), before);
    });

    for (final stage in ['photos', 'write:2', 'before-commit']) {
      test('an interrupted restore ($stage) is recovered at startup', () async {
        await seed();
        final file = await service.export(passphrase: _pass, app: _app);
        await putList('poi_pins', 'pins', [
          poiJson('local', photos: ['local_1.jpg']),
        ]);
        await photo(wps, 'local_1.jpg', 400);
        final before = await deviceState();
        service.debugStageHook = (s) async {
          if (s == stage) throw const BackupSimulatedCrash();
        };
        final s = await service.open(file, _pass);
        await expectLater(
          service.apply(s, BackupImportMode.replace),
          throwsA(isA<BackupSimulatedCrash>()),
        );
        await s.dispose();
        expect(await deviceState(), isNot(before));
        // "Next launch": Hive reopened, recovery runs before any service.
        await Hive.close();
        Hive.init('${root.path}/hive');
        final next = newService();
        expect(await next.recoverInterruptedRestore(), isTrue);
        expect(await deviceState(), before);
        expect(await next.recoverInterruptedRestore(), isFalse);
      });
    }

    test('not enough free space: nothing changes', () async {
      await seed();
      final file = await service.export(passphrase: _pass, app: _app);
      final before = await deviceState();
      final s = await service.open(file, _pass);
      spaceOk = false;
      await expectLater(
        service.apply(s, BackupImportMode.replace),
        throwsA(isA<BackupInsufficientSpaceException>()),
      );
      await s.dispose();
      expect(await deviceState(), before);
      await expectLater(
        service.export(passphrase: _pass, app: _app),
        throwsA(isA<BackupInsufficientSpaceException>()),
      );
    });
  });

  test('path traversal in archive and records stays inside app dirs', () async {
    final f = await craft({
      'media/../../escape1.jpg': [1, 2, 3],
      'media/..\\..\\escape2.jpg': [4, 5, 6],
      'media/sub/dir/ok.jpg': [7],
      '/abs/escape3.jpg': [8],
      '../escape4.json': [9],
      'data/waypoints.json': dom('waypoints', [
        poiJson(
          'w1',
          photos: ['../../escape1.jpg', '/etc/escape2.jpg', 'ok.jpg'],
        ),
      ]),
    });
    final s = await service.open(f, _pass);
    await service.apply(s, BackupImportMode.merge);
    await s.dispose();
    final all = root
        .listSync(recursive: true)
        .whereType<File>()
        .map((e) => e.path.replaceFirst(root.path, ''))
        .where((p) => p.contains('escape') || p.contains('ok.jpg'))
        .toList();
    expect(all, isNotEmpty);
    for (final p in all) {
      expect(p.startsWith('/Documents/waypoint_photos/'), isTrue, reason: p);
    }
    for (final bad in ['media/..', 'media/.hidden']) {
      final g = await craft({
        bad: [1],
      });
      await expectLater(
        service.open(g, _pass),
        throwsA(isA<BackupCorruptException>()),
      );
    }
  });

  test('startup sweep keeps the file that launched the app', () async {
    final inbox = File('${docs.path}/Inbox/Atlix-share.atlix')
      ..createSync(recursive: true);
    await Process.run('touch', ['-d', '3 hours ago', inbox.path]);
    expect(await service.sweepLeftovers(keep: inbox.path), 0);
    expect(inbox.existsSync(), isTrue);
  });

  test('startup sweep can leave the iOS Inbox for a later pass', () async {
    final inbox = File('${docs.path}/Inbox/Atlix-share-late.atlix')
      ..createSync(recursive: true);
    await Process.run('touch', ['-d', '3 hours ago', inbox.path]);
    await service.sweepLeftovers(sweepInbox: false);
    expect(inbox.existsSync(), isTrue);
    await service.sweepLeftovers(keep: inbox.path);
    expect(inbox.existsSync(), isTrue);
    await service.sweepLeftovers();
    expect(inbox.existsSync(), isFalse);
  });

  test('startup sweep removes old leftovers only', () async {
    final oldExport = Directory('${tmp.path}/atlix_export_x')..createSync();
    File('${oldExport.path}/payload.zip').writeAsStringSync('plain');
    final oldImport = Directory('${tmp.path}/atlix_import_y')..createSync();
    final oldAtlix = File('${tmp.path}/Atlix-backup-2026-01-01.atlix')
      ..writeAsStringSync('x');
    final incoming = File('${tmp.path}/incoming_backups/incoming-1.atlix')
      ..createSync(recursive: true);
    final inbox = File('${docs.path}/Inbox/Atlix-backup.atlix')
      ..createSync(recursive: true);
    final fresh = File('${tmp.path}/Atlix-backup-2026-12-13.atlix')
      ..writeAsStringSync('new');
    final unrelated = File('${tmp.path}/route.gpx')..writeAsStringSync('g');
    for (final p in [
      oldExport.path,
      oldImport.path,
      oldAtlix.path,
      incoming.path,
      inbox.path,
      unrelated.path,
    ]) {
      await Process.run('touch', ['-d', '3 hours ago', p]);
    }
    final removed = await service.sweepLeftovers();
    expect(removed, 5);
    expect(oldExport.existsSync(), isFalse);
    expect(oldImport.existsSync(), isFalse);
    expect(oldAtlix.existsSync(), isFalse);
    expect(incoming.existsSync(), isFalse);
    expect(inbox.existsSync(), isFalse);
    expect(fresh.existsSync(), isTrue);
    expect(unrelated.existsSync(), isTrue);
  });

  group('re-review (Bill, round 2)', () {
    Future<void> crashAt(
      String stage, {
      BackupImportMode mode = BackupImportMode.replace,
    }) async {
      final file = await service.export(passphrase: _pass, app: _app);
      await putList('poi_pins', 'pins', [
        poiJson('local', photos: ['local_1.jpg']),
      ]);
      await photo(wps, 'local_1.jpg', 400);
      service.debugStageHook = (s) async {
        if (s == stage) throw const BackupSimulatedCrash();
      };
      final s = await service.open(file, _pass);
      await expectLater(
        service.apply(s, mode),
        throwsA(isA<BackupSimulatedCrash>()),
      );
      await s.dispose();
    }

    Future<BackupService> relaunch() async {
      await Hive.close();
      Hive.init('${root.path}/hive');
      return newService();
    }

    List<String> docNames() =>
        docs.listSync().map((e) => SavedPhotoStore.fileName(e.path)).toList()
          ..sort();

    test(
      'B1 mid-swap crash (live renamed away, staging not yet live) recovers',
      () async {
        await seed();
        final file = await service.export(passphrase: _pass, app: _app);
        await putList('poi_pins', 'pins', [
          poiJson('local', photos: ['local_1.jpg']),
        ]);
        await photo(wps, 'local_1.jpg', 400);
        final before = await deviceState();
        service.debugStageHook = (s) async {
          if (s == 'photos') throw const BackupSimulatedCrash();
        };
        final s = await service.open(file, _pass);
        await expectLater(
          service.apply(s, BackupImportMode.replace),
          throwsA(isA<BackupSimulatedCrash>()),
        );
        await s.dispose();
        final live = Directory('${docs.path}/waypoint_photos');
        live.renameSync('${live.path}.staging');
        final next = await relaunch();
        expect(await next.recoverInterruptedRestore(), isTrue);
        expect(await deviceState(), before);
      },
    );

    test(
      'B2 crash after commit, before cleanup: data kept, leftovers removed',
      () async {
        await seed();
        await crashAt('before-commit');
        final afterData = await service.readAll();
        File(
          '${support.path}/backup_restore/journal.json',
        ).writeAsStringSync(jsonEncode({'state': 'committed'}));
        final next = await relaunch();
        expect(await next.recoverInterruptedRestore(), isFalse);
        expect(await next.readAll(), afterData);
        expect(
          docNames().where(
            (n) => n.endsWith('.rollback') || n.endsWith('.staging'),
          ),
          isEmpty,
        );
        expect(
          Directory('${support.path}/backup_restore').existsSync(),
          isFalse,
        );
        expect(await next.recoverInterruptedRestore(), isFalse);
      },
    );

    test('B3 torn (empty) journal after all writes rolls back', () async {
      await seed();
      await putList('poi_pins', 'pins', []);
      final file = await service.export(passphrase: _pass, app: _app);
      await seed();
      final before = await deviceState();
      service.debugStageHook = (s) async {
        if (s == 'before-commit') throw const BackupSimulatedCrash();
      };
      final s = await service.open(file, _pass);
      await expectLater(
        service.apply(s, BackupImportMode.replace),
        throwsA(isA<BackupSimulatedCrash>()),
      );
      await s.dispose();
      File('${support.path}/backup_restore/journal.json').writeAsStringSync('');
      final next = await relaunch();
      expect(await next.recoverInterruptedRestore(), isTrue);
      expect(await deviceState(), before);
    });

    test(
      'B4 corrupt rollback.json with journal=applying never throws',
      () async {
        await seed();
        await crashAt('write:2');
        File(
          '${support.path}/backup_restore/rollback.json',
        ).writeAsStringSync('{"entr');
        final next = await relaunch();
        Object? err1, err2;
        try {
          await next.recoverInterruptedRestore();
        } catch (e) {
          err1 = e;
        }
        try {
          await next.recoverInterruptedRestore();
        } catch (e) {
          err2 = e;
        }
        expect(
          err1,
          isNull,
          reason: 'a throw here would stop main() before runApp',
        );
        expect(err2, isNull);
        // The photo folders come back from *.rollback and nothing is left over.
        expect(docNames(), [
          'identification_photos',
          'star_finder_prefs_v1.json',
          'waypoint_photos',
        ]);
        final photos = await photoFiles();
        expect(photos.keys, contains('waypoint_photos/local_1.jpg'));
        expect(photos.keys, contains('identification_photos/tr-1.jpg'));
        expect(
          Directory('${support.path}/backup_restore').existsSync(),
          isFalse,
        );
      },
    );

    test(
      'a rollback step that keeps failing is retried, then dropped',
      () async {
        await seed();
        await crashAt('photos');
        // A file where a .rollback folder must be renamed to makes that step
        // fail: the live folder can't be removed while it's a read-only parent.
        final rb = Directory('${docs.path}/waypoint_photos.rollback');
        expect(rb.existsSync(), isTrue);
        final live = Directory('${docs.path}/waypoint_photos');
        Process.runSync('chmod', ['555', live.path]);
        addTearDown(() => Process.runSync('chmod', ['-R', '755', docs.path]));
        final journal = File('${support.path}/backup_restore/journal.json');
        for (var i = 1; i < BackupService.maxRecoveryAttempts; i++) {
          final next = await relaunch();
          expect(await next.recoverInterruptedRestore(), isTrue);
          if (!journal.existsSync()) break; // chmod not enforced (root)
          expect(
            (jsonDecode(journal.readAsStringSync()) as Map)['attempts'],
            i,
          );
        }
        final last = await relaunch();
        await last.recoverInterruptedRestore();
        expect(
          Directory('${support.path}/backup_restore').existsSync(),
          isFalse,
        );
        expect(await last.recoverInterruptedRestore(), isFalse);
      },
    );

    test('B5 recovery after a crash at every write index', () async {
      await seed();
      final file = await service.export(passphrase: _pass, app: _app);
      await putList('poi_pins', 'pins', [
        poiJson('local', photos: ['local_1.jpg']),
      ]);
      await photo(wps, 'local_1.jpg', 400);
      await putList('trips', 'trips', [tripJson('local-trip', name: 'Mine')]);
      final before = await deviceState();
      var i = 0;
      while (true) {
        final svc = newService();
        var hit = false;
        svc.debugStageHook = (s) async {
          if (s == 'write:$i') {
            hit = true;
            throw const BackupSimulatedCrash();
          }
        };
        final s = await svc.open(file, _pass);
        try {
          await svc.apply(s, BackupImportMode.replace);
        } on BackupSimulatedCrash {
          // expected
        }
        await s.dispose();
        if (!hit) break;
        final next = await relaunch();
        expect(
          await next.recoverInterruptedRestore(),
          isTrue,
          reason: 'write:$i',
        );
        expect(await deviceState(), before, reason: 'write:$i');
        i++;
      }
      expect(i, greaterThan(10));
    });

    test(
      'B6 Merge with duplicate profile ids keeps the picked profile',
      () async {
        await putList('profiles', 'profile_list', [
          rifleJson('dup', name: 'A'),
          rifleJson('dup', name: 'B'),
        ]);
        await (await Hive.openBox<String>('profiles')).put('active_index', '1');
        final f = await craft({
          'data/weapon_profiles.json': dom('weapon_profiles', [
            rifleJson('c', name: 'C'),
          ]),
          'data/settings.json': dom('settings', [
            {'box': 'profiles', 'key': 'active_index', 'value': '0'},
          ]),
        });
        final s = await service.open(f, _pass);
        await service.apply(s, BackupImportMode.merge);
        await s.dispose();
        final p = await Hive.openBox<String>('profiles');
        expect(p.get('active_index'), '1');
        expect(jsonDecode(p.get('profile_list')!) as List, hasLength(3));
      },
    );

    test(
      'B7 Merge into empty profiles uses backup active; empty backup is a no-op',
      () async {
        final f = await craft({
          'data/weapon_profiles.json': dom('weapon_profiles', [
            rifleJson('c', name: 'C'),
            rifleJson('d', name: 'D'),
          ]),
          'data/settings.json': dom('settings', [
            {'box': 'profiles', 'key': 'active_index', 'value': '1'},
          ]),
        });
        final s = await service.open(f, _pass);
        await service.apply(s, BackupImportMode.merge);
        await s.dispose();
        final p = await Hive.openBox<String>('profiles');
        expect(p.get('active_index'), '1');
        final g = await craft({
          'data/weapon_profiles.json': dom('weapon_profiles', []),
        });
        final s2 = await service.open(g, _pass);
        await service.apply(s2, BackupImportMode.merge);
        await s2.dispose();
        expect(p.get('active_index'), '1');
        expect(jsonDecode(p.get('profile_list')!) as List, hasLength(2));
      },
    );

    test(
      'B8 Replace from a no-photos export keeps local identification photos',
      () async {
        await seed();
        final file = await service.export(
          passphrase: _pass,
          app: _app,
          includePhotos: false,
        );
        final s = await service.open(file, _pass);
        await service.apply(s, BackupImportMode.replace);
        await s.dispose();
        final p = await photoFiles();
        expect(p.containsKey('identification_photos/tr-1.jpg'), isTrue);
        expect(p.containsKey('identification_photos/pl-1.jpg'), isTrue);
      },
    );

    test(
      'B9 Replace with settings but no owning domain keeps the active pointers',
      () async {
        await seed(); // profiles [rf-1, sg-1], active 1; active route r-1
        final f = await craft({
          'data/settings.json': dom('settings', [
            {'box': 'profiles', 'key': 'active_index', 'value': '0'},
            {'box': 'gpx_routes', 'key': 'active_route_id', 'value': 'other'},
            {'box': 'settings', 'key': 'units_system', 'value': 'imperial'},
          ]),
        });
        final s = await service.open(f, _pass);
        await service.apply(s, BackupImportMode.replace);
        await s.dispose();
        expect(
          (await Hive.openBox<String>('profiles')).get('active_index'),
          '1',
        );
        expect(
          (await Hive.openBox<String>('gpx_routes')).get('active_route_id'),
          'r-1',
        );
        expect(
          (await Hive.openBox('settings')).get('units_system'),
          'imperial',
        );
      },
    );

    test(
      'Replace with the owning domains but no settings resets the pointers',
      () async {
        await seed();
        final f = await craft({
          'data/weapon_profiles.json': dom('weapon_profiles', [rifleJson('x')]),
          'data/gpx_routes.json': dom('gpx_routes', [
            {'key': 'route:r-2', 'value': gpxRouteJson('r-2')},
          ]),
        });
        final s = await service.open(f, _pass);
        await service.apply(s, BackupImportMode.replace);
        await s.dispose();
        expect(
          (await Hive.openBox<String>('profiles')).containsKey('active_index'),
          isFalse,
        );
        expect(
          (await Hive.openBox<String>(
            'gpx_routes',
          )).containsKey('active_route_id'),
          isFalse,
        );
        // Other settings are untouched: the settings domain isn't in the backup.
        expect((await Hive.openBox('settings')).get('units_system'), 'metric');
      },
    );

    test('B10 Merge crash at photos removes added files on recovery', () async {
      await seed();
      final file = await service.export(passphrase: _pass, app: _app);
      await wipe();
      await putList('trips', 'trips', [tripJson('local-trip')]);
      final before = await deviceState();
      service.debugStageHook = (s) async {
        if (s == 'photos') throw const BackupSimulatedCrash();
      };
      final s = await service.open(file, _pass);
      await expectLater(
        service.apply(s, BackupImportMode.merge),
        throwsA(isA<BackupSimulatedCrash>()),
      );
      await s.dispose();
      final next = await relaunch();
      expect(await next.recoverInterruptedRestore(), isTrue);
      expect(await deviceState(), before);
    });

    test('a cleanup failure after commit is still a success', () async {
      await seed();
      final file = await service.export(passphrase: _pass, app: _app);
      final expected = await service.readAll();
      await wipe();
      service.debugStageHook = (s) async {
        if (s == 'after-commit') throw const FileSystemException('busy');
      };
      final s = await service.open(file, _pass);
      final r = await service.apply(s, BackupImportMode.replace);
      await s.dispose();
      expect(r.photosRestored, 5);
      expect(await service.readAll(), expected);
      // The committed journal is left for the next launch to clean up.
      final next = await relaunch();
      expect(await next.recoverInterruptedRestore(), isFalse);
      expect(await next.readAll(), expected);
      expect(Directory('${support.path}/backup_restore').existsSync(), isFalse);
    });

    test('state files are written atomically (no .tmp left behind)', () async {
      await seed();
      await crashAt('write:1');
      final names = Directory(
        '${support.path}/backup_restore',
      ).listSync().map((e) => SavedPhotoStore.fileName(e.path)).toSet();
      expect(names, {'rollback.json', 'journal.json'});
    });

    test('manifest counts are checked before migrations', () async {
      final f = await craft({
        'data/trips.json': dom('trips', [tripJson('t1')]),
      });
      service.debugSchemaTarget = 2;
      service.debugMigrations = {
        // A future migration that splits every trip in two.
        1: (d) => {
          ...d,
          'trips': [
            for (final t in d['trips']!) ...[
              t,
              {...(t as Map), 'id': '${t['id']}-b'},
            ],
          ],
        },
      };
      final s = await service.open(f, _pass);
      expect(s.domains['trips'], hasLength(2));
      await s.dispose();
    });

    test(
      'default free-space check never leaves probe files in Documents',
      () async {
        final svc = BackupService(
          photos: ids,
          waypointPhotos: wps,
          tempDir: () async => tmp,
          supportDir: () async => support,
          kdf: _fastKdf,
          chunkSize: 4096,
        );
        await seed();
        final file = await svc.export(passphrase: _pass, app: _app);
        final s = await svc.open(file, _pass);
        await svc.apply(s, BackupImportMode.replace);
        await s.dispose();
        expect(
          docNames().where((n) => n.startsWith('.atlix_space_probe_')),
          isEmpty,
        );
        final old = File('${docs.path}/.atlix_space_probe_123')
          ..writeAsStringSync('0');
        await Process.run('touch', ['-d', '3 hours ago', old.path]);
        await svc.sweepLeftovers();
        expect(old.existsSync(), isFalse);
      },
    );
  });
}
