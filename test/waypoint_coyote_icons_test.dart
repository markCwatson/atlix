import 'dart:convert';
import 'dart:io';

import 'package:atlix/models/poi.dart';
import 'package:atlix/models/waypoint_colors.dart';
import 'package:atlix/models/waypoint_types.dart';
import 'package:atlix/services/backup/backup_container.dart';
import 'package:atlix/services/backup/backup_service.dart';
import 'package:atlix/services/poi_service.dart';
import 'package:atlix/services/saved_photo_store.dart';
import 'package:atlix/services/waypoint_share_codec.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'backup_fixtures.dart';

const _pass = 'correct horse battery staple';
const _app = BackupAppInfo(version: '1.0.25', build: '30', platform: 'ios');
const _fastKdf = BackupKdfParams(memoryKiB: 64, iterations: 1, parallelism: 1);

Poi _pin(String id, String typeId) => Poi(
  id: id,
  typeId: typeId,
  name: 'Pin $id',
  latitude: 44.65,
  longitude: -63.57,
  timestamp: DateTime(2026, 12, 19, 10),
);

void main() {
  group('Coyote Stand and Electronic Caller types', () {
    test('exist with the right label, category and icon asset', () {
      final stand = WaypointTypes.byId('coyote_stand');
      expect(stand.id, 'coyote_stand');
      expect(stand.label, 'Coyote Stand');
      expect(stand.categoryId, 'sign');
      expect(stand.category.label, 'Hunting Sign & Stands');
      expect(stand.asset, 'assets/icons/waypoints/coyote_stand.svg');

      final caller = WaypointTypes.byId('electronic_caller');
      expect(caller.id, 'electronic_caller');
      expect(caller.label, 'Electronic Caller');
      expect(caller.categoryId, 'sign');
      expect(caller.category.label, 'Hunting Sign & Stands');
      expect(caller.asset, 'assets/icons/waypoints/electronic_caller.svg');

      for (final t in [stand, caller]) {
        expect(WaypointTypes.isKnown(t.id), isTrue);
        final svg = File(t.asset).readAsStringSync();
        expect(svg, contains('<svg'));
        expect(svg, contains('#000'), reason: 'glyph must be tintable');
      }
      // Coyote Stand is the coyote head plus a smaller crosshair badge.
      final standSvg = File(stand.asset).readAsStringSync();
      expect(standSvg, contains('viewBox="0 0 24 24"'));
      expect('<g transform='.allMatches(standSvg).length, 2);
    });

    test('are listed in Hunting Sign & Stands and searchable', () {
      final sign = WaypointTypes.grouped()
          .firstWhere((g) => g.$1.id == 'sign')
          .$2
          .map((t) => t.id);
      expect(sign, containsAll(['coyote_stand', 'electronic_caller']));

      List<String> ids(String q) =>
          WaypointTypes.search(q).map((t) => t.id).toList();
      expect(ids('coyote stand'), contains('coyote_stand'));
      expect(ids('coyote'), containsAll(['coyote', 'coyote_stand']));
      expect(ids('electronic caller'), ['electronic_caller']);
      expect(ids('ecaller'), ['electronic_caller']);
      expect(ids('caller'), contains('electronic_caller'));
    });

    test('pins of the new types use the shared default colour', () {
      expect(_pin('x', 'coyote_stand').color, WaypointColors.defaultColor);
      expect(_pin('y', 'electronic_caller').color, WaypointColors.defaultColor);
    });

    test('catalogue grew by exactly the two new types', () {
      expect(WaypointTypes.all.length, 103);
    });
  });

  group('storage and sharing', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('atlix_coyote_icons_');
      Hive.init(dir.path);
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    test('json round trip keeps both new types and every existing type', () {
      for (final t in WaypointTypes.all) {
        final json = _pin('p-${t.id}', t.id).toJson();
        expect(json['typeId'], t.id);
        final back = Poi.fromJson(
          jsonDecode(jsonEncode(json)) as Map<String, dynamic>,
        );
        expect(back.typeId, t.id, reason: t.id);
      }
    });

    test('saved pins reload from Hive with the new types', () async {
      final svc = PoiService();
      await svc.save(_pin('a', 'coyote_stand'));
      await svc.save(_pin('b', 'electronic_caller'));
      await svc.save(_pin('c', 'tree_stand'));
      final loaded = await PoiService().loadAll();
      expect(
        {for (final p in loaded) p.id: p.typeId},
        {'a': 'coyote_stand', 'b': 'electronic_caller', 'c': 'tree_stand'},
      );
    });

    test('existing pins keep their ids and legacy mapping', () {
      expect(WaypointTypes.byId('coyote').label, 'Coyote');
      expect(WaypointTypes.idForLegacy('treeStand'), 'tree_stand');
      expect(WaypointTypes.legacyNameFor('coyote_stand'), 'custom');
      expect(WaypointTypes.legacyNameFor('electronic_caller'), 'custom');
    });

    test('share links carry the new icons', () {
      for (final id in ['coyote_stand', 'electronic_caller']) {
        final uri = WaypointShareCodec.encodePoi(_pin('s', id));
        expect(uri.queryParameters['icon'], id);
        expect(WaypointShareCodec.parse(uri)!.typeId, id);
      }
    });
  });

  group('.atlix backup round trip', () {
    late Directory root;
    late Directory docs;
    late Directory tmp;
    late Directory support;
    late BackupService service;

    setUp(() async {
      root = Directory.systemTemp.createTempSync('atlix_coyote_backup_');
      docs = Directory('${root.path}/Documents')..createSync(recursive: true);
      tmp = Directory('${root.path}/tmp')..createSync(recursive: true);
      support = Directory('${root.path}/support')..createSync(recursive: true);
      Hive.init('${root.path}/hive');
      service = BackupService(
        photos: SavedPhotoStore(
          documentsDir: () async => docs,
          tempDir: () async => tmp,
        ),
        waypointPhotos: SavedPhotoStore(
          documentsDir: () async => docs,
          tempDir: () async => tmp,
          folder: SavedPhotoStore.waypointFolderName,
          legacy: SavedPhotoStore.waypointLegacyFolders,
        ),
        tempDir: () async => tmp,
        supportDir: () async => support,
        freeSpaceCheck: (dir, bytes) async => true,
        kdf: _fastKdf,
        chunkSize: 4096,
      );
    });
    tearDown(() async {
      await Hive.close();
      root.deleteSync(recursive: true);
    });

    test(
      'export, wipe, Replace restores new and existing waypoint types',
      () async {
        final pins = [
          {...poiJson('cs-1', name: 'Ridge setup'), 'typeId': 'coyote_stand'},
          {
            ...poiJson('ec-1', name: 'Caller spot'),
            'typeId': 'electronic_caller',
          },
          poiJson('ts-1', name: 'North stand'),
          {...poiJson('cy-1', name: 'Coyote seen'), 'typeId': 'coyote'},
        ];
        final box = await Hive.openBox<String>('poi_pins');
        await box.put('pins', jsonEncode(pins));
        final wp = await Hive.openBox<String>('waypoint_prefs');
        await wp.put(
          'recent_types',
          jsonEncode([
            'coyote_stand',
            'electronic_caller',
            'tree_stand',
            'camp',
          ]),
        );

        final file = await service.export(passphrase: _pass, app: _app);
        await Hive.deleteFromDisk();
        Hive.init('${root.path}/hive');

        final session = await service.open(file, _pass);
        expect(session.counts['waypoints'], 4);
        await service.apply(session, BackupImportMode.replace);
        await session.dispose();

        final restored = await PoiService().loadAll();
        expect(
          {for (final p in restored) p.id: p.typeId},
          {
            'cs-1': 'coyote_stand',
            'ec-1': 'electronic_caller',
            'ts-1': 'tree_stand',
            'cy-1': 'coyote',
          },
        );
        expect(restored.firstWhere((p) => p.id == 'cs-1').name, 'Ridge setup');
        final recent = (await Hive.openBox<String>(
          'waypoint_prefs',
        )).get('recent_types');
        expect(jsonDecode(recent!), [
          'coyote_stand',
          'electronic_caller',
          'tree_stand',
          'camp',
        ]);
      },
    );
  });
}
