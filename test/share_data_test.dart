import 'dart:convert';
import 'dart:io';

import 'package:atlix/models/camping_trip.dart';
import 'package:atlix/services/backup/backup_container.dart';
import 'package:atlix/services/backup/backup_service.dart';
import 'package:atlix/services/backup/share_data.dart';
import 'package:atlix/services/saved_photo_store.dart';
import 'package:atlix/services/sky/sky_layers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'backup_fixtures.dart';

const _pass = 'correct horse battery staple';
const _app = BackupAppInfo(version: '1.0.29', build: '60', platform: 'ios');
const _fastKdf = BackupKdfParams(memoryKiB: 64, iterations: 1, parallelism: 1);

class _Device {
  final Directory root = Directory.systemTemp.createTempSync('atlix_share_');
  late final Directory docs = Directory('${root.path}/Documents')
    ..createSync(recursive: true);
  late final Directory tmp = Directory('${root.path}/tmp')
    ..createSync(recursive: true);
  late final Directory support = Directory('${root.path}/support')
    ..createSync(recursive: true);
  late final SavedPhotoStore ids = SavedPhotoStore(
    documentsDir: () async => docs,
    tempDir: () async => tmp,
  );
  late final SavedPhotoStore wps = SavedPhotoStore(
    documentsDir: () async => docs,
    tempDir: () async => tmp,
    folder: SavedPhotoStore.waypointFolderName,
    legacy: SavedPhotoStore.waypointLegacyFolders,
  );
  late final BackupService service = BackupService(
    photos: ids,
    waypointPhotos: wps,
    tempDir: () async => tmp,
    supportDir: () async => support,
    freeSpaceCheck: (_, _) async => true,
    kdf: _fastKdf,
    chunkSize: 4096,
  );

  Future<void> use() async {
    await Hive.close();
    Hive.init('${root.path}/hive');
  }

  Future<void> list(String box, String key, List<Map> records) async {
    final b = await Hive.openBox<String>(box);
    await b.put(key, jsonEncode(records));
  }

  Future<void> put(String box, String key, Map record) async {
    final b = await Hive.openBox<String>(box);
    await b.put(key, jsonEncode(record));
  }

  Future<void> photo(String name, int fill, {bool id = false}) async {
    final dir = await (id ? ids : wps).photosDir(create: true);
    File('${dir.path}/$name').writeAsBytesSync(List.filled(64, fill));
  }

  Future<int> photoByte(String name) async =>
      (await wps.find(name))!.readAsBytesSync().first;

  Future<Map<String, Map<String, dynamic>>> records(String d) async {
    final all = await service.readAll();
    return {
      for (final e in all[d]!)
        ShareDomains.idOf(d, e): ShareDomains.recordOf(d, e),
    };
  }
}

Map<String, dynamic> _fullTrip(String id) => {
  ...campingTripJson(id),
  'routeIds': ['r1'],
  'hikeIds': ['h1'],
  'waypointIds': ['w1', 'w2'],
  'days': [
    {
      'dayNumber': 1,
      'note': 'Walk in',
      'routeIds': ['r1'],
      'hikeIds': ['h1'],
    },
  ],
  'photoPaths': ['trip.jpg'],
  'offlineRegionId': 'region-a',
};

Future<void> _seedSender(_Device a) async {
  await a.use();
  await a.photo('w1.jpg', 1);
  await a.photo('camp.jpg', 2);
  await a.photo('trip.jpg', 3);
  await a.photo('trk.jpg', 4, id: true);
  await a.list('poi_pins', 'pins', [
    poiJson('w1', name: 'Parking', photos: ['w1.jpg']),
    poiJson('w2', name: 'Creek'),
    poiJson('w3', name: 'Private stand'),
    {...poiJson('w4', name: 'On hike'), 'hikeId': 'h1'},
  ]);
  await a.list('hike_tracks', 'tracks', [hikeJson('h1'), hikeJson('h2')]);
  await a.list('track_results', 'results', [
    {...trackJson('t1', 'trk.jpg'), 'hikeId': 'h1'},
  ]);
  await a.put('gpx_routes', 'route:r1', gpxRouteJson('r1'));
  await a.put('gpx_routes', 'route:r2', gpxRouteJson('r2'));
  await a.put(
    'camping_my_camps_v1',
    'camp-1',
    myCampJson('camp-1', photoPath: 'camp.jpg'),
  );
  await a.put('camping_my_camps_v1', 'camp-2', myCampJson('camp-2'));
  await a.put('camping_trips_v1', 'ct1', _fullTrip('ct1'));
}

void main() {
  late _Device a;
  late _Device b;

  setUp(() {
    a = _Device();
    b = _Device();
    StarFinderPrefsStore.debugReset();
  });

  tearDown(() async {
    await Hive.close();
    StarFinderPrefsStore.debugReset();
    a.root.deleteSync(recursive: true);
    b.root.deleteSync(recursive: true);
  });

  Future<File> share(ShareSelection s, {String pass = ''}) =>
      a.service.export(passphrase: pass, app: _app, share: s);

  Future<BackupImportResult> importOnB(File f, {String? pass}) async {
    final s = pass == null
        ? (await b.service.openWithDefaultKey(f))!
        : await b.service.open(f, pass);
    try {
      return await b.service.importShare(s);
    } finally {
      await s.dispose();
    }
  }

  group('format', () {
    test('a full backup is marked backup and passphrase protected', () async {
      await a.use();
      final f = await a.service.export(passphrase: _pass, app: _app);
      final h = await readBackupHeader(f);
      expect(h.containerVersion, BackupContainer.containerVersion);
      expect(h.headerVersion, BackupContainer.headerVersion);
      expect(h.kind, BackupContainer.kindBackup);
      expect(h.isShare, isFalse);
      expect(h.passphraseProtected, isTrue);
      expect(h.json.containsKey('itemTypes'), isFalse);
      expect(await a.service.openWithDefaultKey(f), isNull);
      final s = await a.service.open(f, _pass);
      expect(s.manifest['kind'], 'backup');
      await s.dispose();
    });

    test(
      'no passphrase uses the default key and opens without a prompt',
      () async {
        await _seedSender(a);
        final f = await a.service.export(passphrase: '', app: _app);
        final h = await readBackupHeader(f);
        expect(h.passphraseProtected, isFalse);
        final raw = latin1.decode(f.readAsBytesSync());
        expect(raw.contains('Parking'), isFalse);
        expect(raw.contains(BackupContainer.defaultKey), isFalse);
        final s = (await a.service.openWithDefaultKey(f))!;
        expect(s.counts['waypoints'], 4);
        await s.dispose();
      },
    );

    test('a share file lists its item types and holds only those', () async {
      await _seedSender(a);
      final f = await share(ShareSelection.of('waypoints', ['w1', 'w2']));
      expect(f.path, contains('Atlix-share-'));
      final h = await readBackupHeader(f);
      expect(h.containerVersion, BackupContainer.shareContainerVersion);
      expect(h.kind, 'share');
      expect(h.itemTypes, ['waypoints']);
      expect(h.passphraseProtected, isFalse);
      final s = (await a.service.openWithDefaultKey(f))!;
      expect(s.isShare, isTrue);
      expect(s.counts, {'waypoints': 2});
      expect(s.manifest['itemTypes'], ['waypoints']);
      expect(s.media.keys, ['w1.jpg']);
      await s.dispose();
    });

    test('a passphrase-protected share needs that passphrase', () async {
      await _seedSender(a);
      final f = await share(ShareSelection.of('hikes', ['h2']), pass: _pass);
      expect((await readBackupHeader(f)).passphraseProtected, isTrue);
      expect(await a.service.openWithDefaultKey(f), isNull);
      await expectLater(
        a.service.open(f, 'wrong passphrase'),
        throwsA(isA<BackupWrongPassphraseException>()),
      );
      final s = await a.service.open(f, _pass);
      expect(s.isShare, isTrue);
      await s.dispose();
    });

    test(
      'the flag still asks for a passphrase if it says one is set',
      () async {
        await a.use();
        final zip = File('${a.tmp.path}/p.zip')..writeAsBytesSync([1, 2, 3]);
        final f = File('${a.tmp.path}/x.atlix');
        // Build a real payload by re-encrypting a backup.
        final real = await a.service.export(passphrase: _pass, app: _app);
        await decryptBackupFile(file: real, out: zip, passphrase: _pass);
        await encryptBackupFile(
          plain: zip,
          out: f,
          passphrase: BackupContainer.defaultKey,
          params: _fastKdf,
          headerFields: {'kind': 'backup', 'passphraseProtected': true},
        );
        expect(await a.service.openWithDefaultKey(f), isNull);
      },
    );

    test('a legacy passphrase backup still imports as before', () async {
      await _seedSender(a);
      final real = await a.service.export(passphrase: _pass, app: _app);
      final zip = File('${a.tmp.path}/legacy.zip');
      await decryptBackupFile(file: real, out: zip, passphrase: _pass);
      final legacy = File('${a.tmp.path}/legacy.atlix');
      await encryptBackupFile(
        plain: zip,
        out: legacy,
        passphrase: _pass,
        params: _fastKdf,
        headerFields: {
          'format': 'atlix-backup',
          'schemaVersion': 1,
          'includesPhotos': true,
        },
      );
      final h = await readBackupHeader(legacy);
      expect(h.headerVersion, 1);
      expect(h.kind, 'backup');
      expect(h.passphraseProtected, isNull);
      await b.use();
      expect(await b.service.openWithDefaultKey(legacy), isNull);
      final s = await b.service.open(legacy, _pass);
      expect(s.isShare, isFalse);
      await b.service.apply(s, BackupImportMode.replace);
      await s.dispose();
      expect((await b.records('waypoints')).length, 4);
    });

    test(
      'a file without the flag but with the default key still opens',
      () async {
        await a.use();
        final real = await a.service.export(passphrase: _pass, app: _app);
        final zip = File('${a.tmp.path}/z.zip');
        await decryptBackupFile(file: real, out: zip, passphrase: _pass);
        final f = File('${a.tmp.path}/noflag.atlix');
        await encryptBackupFile(
          plain: zip,
          out: f,
          passphrase: BackupContainer.defaultKey,
          params: _fastKdf,
          headerFields: {'format': 'atlix-backup'},
        );
        final s = await a.service.openWithDefaultKey(f);
        expect(s, isNotNull);
        await s!.dispose();
      },
    );

    test('a header and manifest that disagree on kind are refused', () async {
      await a.use();
      final real = await a.service.export(passphrase: _pass, app: _app);
      final zip = File('${a.tmp.path}/m.zip');
      await decryptBackupFile(file: real, out: zip, passphrase: _pass);
      final f = File('${a.tmp.path}/m.atlix');
      await encryptBackupFile(
        plain: zip,
        out: f,
        passphrase: _pass,
        params: _fastKdf,
        headerFields: {'kind': 'share'},
      );
      await expectLater(
        a.service.open(f, _pass),
        throwsA(isA<BackupCorruptException>()),
      );
    });

    test('sharing nothing is refused', () async {
      await a.use();
      await expectLater(
        share(ShareSelection.of('waypoints', ['gone'])),
        throwsA(isA<BackupException>()),
      );
    });
  });

  group('collecting', () {
    test(
      'a camping trip brings its camps, routes, hikes and waypoints',
      () async {
        await _seedSender(a);
        final sel = ShareSelection.of('camping_trips', ['ct1']);
        expect(await a.service.shareCounts(sel), {
          'hikes': 1,
          'gpx_routes': 1,
          'my_camps': 1,
          'waypoints': 3,
          'track_ids': 1,
          'camping_trips': 1,
        });
        final s = (await a.service.openWithDefaultKey(await share(sel)))!;
        expect(s.media.keys.toSet(), {
          'w1.jpg',
          'camp.jpg',
          'trip.jpg',
          'trk.jpg',
        });
        final trip = ShareDomains.recordOf(
          'camping_trips',
          s.domains['camping_trips']!.single,
        );
        expect(trip.containsKey('offlineRegionId'), isFalse);
        expect(s.domains.containsKey('settings'), isFalse);
        await s.dispose();
      },
    );

    test(
      'day-only links and trips are followed; active trips become plans',
      () {
        final all = <String, List<dynamic>>{
          'gpx_routes': [
            {'key': 'route:r9', 'value': gpxRouteJson('r9')},
          ],
          'hikes': [hikeJson('hike-1')],
          'waypoints': [poiJson('wp-1')],
          'trips': [tripJson('tr')],
          'camping_trips': [
            {
              'key': 'c',
              'value': {
                ...campingTripJson('c'),
                'status': 'active',
                'startedAt': '2026-10-10T10:00:00.000Z',
                'days': [
                  {
                    'dayNumber': 1,
                    'routeIds': ['r9'],
                  },
                ],
              },
            },
          ],
        };
        final out = collectShareRecords(
          all,
          const ShareSelection({
            'camping_trips': {'c'},
            'trips': {'tr'},
          }),
        );
        expect(out.keys.toSet(), {
          'gpx_routes',
          'hikes',
          'waypoints',
          'trips',
          'camping_trips',
        });
        final t = ShareDomains.recordOf(
          'camping_trips',
          out['camping_trips']!.single,
        );
        expect(CampingTrip.fromJson(t).isPlanned, isTrue);
      },
    );

    test('summary text', () {
      expect(
        ShareDomains.summary({'waypoints': 12, 'hikes': 2, 'camping_trips': 1}),
        '1 camping trip, 2 hikes, 12 waypoints',
      );
      expect(ShareDomains.summary({}), 'Nothing');
    });
  });

  group('merge', () {
    test('adds to existing data and leaves it untouched', () async {
      await _seedSender(a);
      final f = await share(ShareSelection.of('waypoints', ['w1', 'w2']));
      await b.use();
      await b.photo('mine.jpg', 9);
      final mine = poiJson('b1', name: 'Mine', photos: ['mine.jpg']);
      await b.list('poi_pins', 'pins', [mine]);
      await b.put('gpx_routes', 'route:rb', gpxRouteJson('rb'));
      final settings = await Hive.openBox('settings');
      await settings.put('units_system', 'metric');
      final before = await b.service.readAll();

      final r = await importOnB(f);
      expect(r.added, {'waypoints': 2});
      expect(r.skipped, {'waypoints': 0});
      expect(r.photosRestored, 1);
      final w = await b.records('waypoints');
      expect(w.keys.toSet(), {'b1', 'w1', 'w2'});
      expect(w['b1'], mine);
      expect(await b.photoByte('mine.jpg'), 9);
      expect(await b.photoByte('w1.jpg'), 1);
      final after = await b.service.readAll();
      for (final d in before.keys.where((d) => d != 'waypoints')) {
        expect(after[d], before[d], reason: d);
      }
    });

    test('importing the same file again skips duplicates', () async {
      await _seedSender(a);
      final f = await share(ShareSelection.of('camping_trips', ['ct1']));
      await b.use();
      final first = await importOnB(f);
      expect(first.added['camping_trips'], 1);
      final snapshot = await b.service.readAll();
      final again = await importOnB(f);
      expect(again.added.values.every((n) => n == 0), isTrue);
      expect(again.skipped, first.added);
      expect(again.photosRestored, 0);
      expect(await b.service.readAll(), snapshot);
    });

    test('collisions become copies with every link remapped', () async {
      await _seedSender(a);
      final f = await share(ShareSelection.of('camping_trips', ['ct1']));
      await b.use();
      await b.photo('w1.jpg', 50);
      await b.photo('camp.jpg', 51);
      await b.photo('trip.jpg', 52);
      final bw1 = poiJson('w1', name: 'B parking', photos: ['w1.jpg']);
      await b.list('poi_pins', 'pins', [bw1, poiJson('w2', name: 'Creek')]);
      await b.list('hike_tracks', 'tracks', [
        {...hikeJson('h1'), 'name': 'B hike'},
      ]);
      await b.put('gpx_routes', 'route:r1', {
        ...gpxRouteJson('r1'),
        'name': 'B',
      });
      await b.put(
        'camping_my_camps_v1',
        'camp-1',
        myCampJson('camp-1', name: 'B camp', photoPath: 'camp.jpg'),
      );
      await b.put('camping_trips_v1', 'ct1', {
        ...campingTripJson('ct1', name: 'B trip'),
        'photoPaths': ['trip.jpg'],
      });
      final before = {
        for (final d in ShareDomains.order) d: await b.records(d),
      };

      final r = await importOnB(f);
      expect(r.skipped['waypoints'], 1); // w2 is identical
      expect(r.added['waypoints'], 2);

      final after = {for (final d in ShareDomains.order) d: await b.records(d)};
      for (final d in before.keys) {
        for (final e in before[d]!.entries) {
          expect(after[d]![e.key], e.value, reason: '$d/${e.key}');
        }
      }
      String newId(String d) =>
          after[d]!.keys.singleWhere((k) => !before[d]!.containsKey(k));

      final trip = CampingTrip.fromJson(
        after['camping_trips']![newId('camping_trips')]!,
      );
      final camp = newId('my_camps');
      final route = newId('gpx_routes');
      final hike = newId('hikes');
      final w1 = after['waypoints']!.entries
          .singleWhere((e) => e.value['name'] == 'Parking')
          .key;
      expect(trip.id, isNot('ct1'));
      expect(trip.nights.single.campsiteId, camp);
      expect(trip.routeIds, [route]);
      expect(trip.hikeIds, [hike]);
      expect(trip.waypointIds, [w1, 'w2']);
      expect(trip.days.single.routeIds, [route]);
      expect(trip.days.single.hikeIds, [hike]);
      expect(after['gpx_routes']![route]!['id'], route);
      expect(after['waypoints']!['w4']!['hikeId'], hike);
      expect(after['track_ids']!['t1']!['hikeId'], hike);

      final wp =
          (after['waypoints']![w1]!['photoPaths'] as List).single as String;
      expect(after['waypoints']![w1]!['photoPath'], wp);
      expect(wp, isNot('w1.jpg'));
      expect(await b.photoByte(wp), 1);
      expect(
        await b.photoByte(after['my_camps']![camp]!['photoPath'] as String),
        2,
      );
      expect(await b.photoByte(trip.photoPaths.single), 3);
      expect(await b.photoByte('w1.jpg'), 50);
      expect(await b.photoByte('camp.jpg'), 51);
      expect(await b.photoByte('trip.jpg'), 52);

      // The copies are recognised on a second import.
      final again = await importOnB(f);
      expect(again.added.values.every((n) => n == 0), isTrue);
      expect(again.skipped, {
        for (final d in r.added.keys) d: r.added[d]! + r.skipped[d]!,
      });
    });

    test('a share can never be applied as Replace', () async {
      await _seedSender(a);
      final f = await share(ShareSelection.of('waypoints', ['w2']));
      await b.use();
      await b.list('poi_pins', 'pins', [poiJson('w2', name: 'Other')]);
      final s = (await b.service.openWithDefaultKey(f))!;
      await b.service.apply(s, BackupImportMode.replace);
      await s.dispose();
      final w = await b.records('waypoints');
      expect(w.length, 2);
      expect(w['w2']!['name'], 'Other');
    });

    test('links to items outside the share are not attached locally', () async {
      await _seedSender(a);
      final f = await share(ShareSelection.of('waypoints', ['w4']));
      await b.use();
      await b.list('hike_tracks', 'tracks', [hikeJson('h1')]);
      await importOnB(f);
      expect(
        (await b.records('waypoints'))['w4']!.containsKey('hikeId'),
        isFalse,
      );
    });

    test(
      're-importing your own share on the same phone adds nothing',
      () async {
        await _seedSender(a);
        final f = await share(
          const ShareSelection({
            'waypoints': {'w4'},
            'camping_trips': {'ct1'},
          }),
        );
        final s = (await a.service.openWithDefaultKey(f))!;
        final r = await a.service.importShare(s);
        await s.dispose();
        expect(r.added.values.every((n) => n == 0), isTrue);
      },
    );
  });
}
