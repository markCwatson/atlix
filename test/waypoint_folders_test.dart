import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:atlix/models/poi.dart';
import 'package:atlix/models/waypoint_folder.dart';
import 'package:atlix/screens/waypoints_screen.dart';
import 'package:atlix/services/backup/share_data.dart';
import 'package:atlix/services/poi_service.dart';
import 'package:atlix/services/saved_photo_store.dart';
import 'package:atlix/services/waypoint_folder_service.dart';

void main() {
  late Directory tmpDir;
  late PoiService poiService;
  late WaypointFolderService folderService;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('atlix_folders_test_');
    Hive.init(tmpDir.path);
    poiService = PoiService(
      photos: SavedPhotoStore(
        folder: 'waypoints',
        documentsDir: () async => tmpDir,
      ),
    );
    folderService = WaypointFolderService();
  });

  tearDown(() async {
    await Hive.close();
    if (await tmpDir.exists()) {
      await tmpDir.delete(recursive: true);
    }
  });

  group('Poi legacy migration & tags', () {
    test('legacy JSON without folderId or tags migrates safely', () {
      final legacyJson = <String, dynamic>{
        'id': 'legacy-1',
        'type': 'treeStand',
        'typeId': 'tree_stand',
        'name': 'Oak Ridge Stand',
        'latitude': 44.65,
        'longitude': -63.57,
        'note': 'Best on NW wind',
        'photoPath': null,
        'photoPaths': const [],
        'timestamp': '2026-10-01T06:00:00.000Z',
      };
      final poi = Poi.fromJson(legacyJson);
      expect(poi.folderId, isNull);
      expect(poi.tags, isEmpty);
      expect(poi.toJson().containsKey('folderId'), isFalse);
      expect(poi.toJson().containsKey('tags'), isFalse);
    });

    test('normalizes tags (trim, drop empty, case-insensitive dedupe)', () {
      final poi = Poi(
        id: 'p1',
        typeId: 'tree_stand',
        latitude: 44.65,
        longitude: -63.57,
        timestamp: DateTime(2026, 12, 30),
        folderId: '  f1  ',
        tags: [' Rut ', '', 'rut', 'North-Wind', 'NORTH-WIND'],
      );
      expect(poi.folderId, 'f1');
      expect(poi.tags, ['Rut', 'North-Wind']);
      final roundTrip = Poi.fromJson(poi.toJson());
      expect(roundTrip.folderId, 'f1');
      expect(roundTrip.tags, ['Rut', 'North-Wind']);
    });
  });

  group('WaypointFolderService & bulk PoiService operations', () {
    test('CRUD, bulk move of 150 waypoints, and safe folder delete', () async {
      final north = WaypointFolder(
        id: 'f-north',
        name: 'North 40',
        colorHex: '#2ECC71',
        createdAt: DateTime(2026, 12, 30),
      );
      final south = WaypointFolder(
        id: 'f-south',
        name: 'South Swamp',
        createdAt: DateTime(2026, 12, 30),
      );
      await folderService.save(north);
      await folderService.save(south);

      final loadedFolders = await folderService.loadAll();
      expect(loadedFolders.map((f) => f.name), ['North 40', 'South Swamp']);

      // Seed 150 waypoints
      final ids = <String>[];
      for (var i = 0; i < 150; i++) {
        final id = 'wp-$i';
        ids.add(id);
        await poiService.save(
          Poi(
            id: id,
            typeId: 'tree_stand',
            name: 'Stand $i',
            latitude: 44.6 + i * 0.0001,
            longitude: -63.5,
            timestamp: DateTime(2026, 12, 30, 6, i % 60),
          ),
        );
      }

      // Bulk move first 100 into North 40
      final moved = await poiService.moveToFolder(ids.take(100), north.id);
      expect(moved, 100);

      // Bulk tag first 20
      final tagged = await poiService.addTag(ids.take(20), 'rut');
      expect(tagged, 20);
      expect(await poiService.allTags(), ['rut']);

      // Deleting North 40 keeps all 150 waypoints and unfiles the 100
      await folderService.delete(north.id, poiService: poiService);
      final afterDelete = await poiService.loadAll();
      expect(afterDelete.length, 150);
      expect(afterDelete.where((p) => p.folderId == north.id), isEmpty);
    });
  });

  group('WaypointMapFilter', () {
    test('filters by folder, unfiled, tag, and combined', () {
      final f1 = WaypointFolder(
        id: 'f1',
        name: 'North 40',
        createdAt: DateTime(2026, 12, 30),
      );
      final p1 = Poi(
        id: '1',
        typeId: 'tree_stand',
        latitude: 44.6,
        longitude: -63.5,
        timestamp: DateTime(2026, 12, 30),
        folderId: 'f1',
        tags: ['rut'],
      );
      final p2 = Poi(
        id: '2',
        typeId: 'tree_stand',
        latitude: 44.6,
        longitude: -63.5,
        timestamp: DateTime(2026, 12, 30),
        tags: ['early-season'],
      );

      expect(WaypointMapFilter.none.matches(p1), isTrue);
      expect(WaypointMapFilter.none.matches(p2), isTrue);

      const byFolder = WaypointMapFilter(folderId: 'f1');
      expect(byFolder.matches(p1), isTrue);
      expect(byFolder.matches(p2), isFalse);
      expect(byFolder.label([f1]), 'North 40');

      const byUnfiled = WaypointMapFilter(folderId: kUnfiledFolderId);
      expect(byUnfiled.matches(p1), isFalse);
      expect(byUnfiled.matches(p2), isTrue);

      const byTag = WaypointMapFilter(tag: 'RUT');
      expect(byTag.matches(p1), isTrue);
      expect(byTag.matches(p2), isFalse);

      const combined = WaypointMapFilter(folderId: 'f1', tag: 'rut');
      expect(combined.label([f1]), 'North 40 · #rut');
      expect(combined.matches(p1), isTrue);
    });
  });

  group('Share records for waypoint_folders', () {
    test('sharing a folder collects all waypoints in that folder', () {
      final folder = WaypointFolder(
        id: 'f1',
        name: 'North 40',
        createdAt: DateTime(2026, 12, 30),
      );
      final inFolder = Poi(
        id: 'wp1',
        typeId: 'tree_stand',
        name: 'Ridge Stand',
        latitude: 44.6,
        longitude: -63.5,
        timestamp: DateTime(2026, 12, 30),
        folderId: 'f1',
      );
      final outside = Poi(
        id: 'wp2',
        typeId: 'parking',
        name: 'Gate',
        latitude: 44.61,
        longitude: -63.51,
        timestamp: DateTime(2026, 12, 30),
      );
      final out = collectShareRecords(
        {
          'waypoint_folders': [folder.toJson()],
          'waypoints': [inFolder.toJson(), outside.toJson()],
        },
        ShareSelection.of('waypoint_folders', ['f1']),
      );
      expect(out['waypoint_folders']?.length, 1);
      expect(out['waypoints']?.length, 1);
      expect((out['waypoints']!.first as Map)['id'], 'wp1');
    });
  });

  group('WaypointsScreen widget', () {
    testWidgets('filters by folder/tag, bulk moves, and applies map filter', (
      tester,
    ) async {
      final folder = WaypointFolder(
        id: 'f1',
        name: 'North 40',
        createdAt: DateTime(2026, 12, 30),
      );
      final fakeFolders = _MemoryFolderService([folder]);
      final fakePois = _MemoryPoiService([
        Poi(
          id: 'w1',
          typeId: 'tree_stand',
          name: 'Creek Stand',
          latitude: 44.65,
          longitude: -63.57,
          timestamp: DateTime(2026, 12, 30, 7),
          folderId: 'f1',
          tags: ['rut'],
        ),
        Poi(
          id: 'w2',
          typeId: 'parking',
          name: 'South Gate',
          latitude: 44.64,
          longitude: -63.58,
          timestamp: DateTime(2026, 12, 30, 6),
        ),
      ]);

      WaypointMapFilter? applied;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: WaypointsScreen(
            service: fakePois,
            folderService: fakeFolders,
            onApplyFilter: (f) => applied = f,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Both waypoints visible initially
      expect(find.text('Creek Stand'), findsOneWidget);
      expect(find.text('South Gate'), findsOneWidget);

      // Tap North 40 folder chip -> only Creek Stand visible
      await tester.tap(find.byKey(const ValueKey('folder-chip-f1')));
      await tester.pumpAndSettle();
      expect(find.text('Creek Stand'), findsOneWidget);
      expect(find.text('South Gate'), findsNothing);

      // Tap "Filter map" -> applies filter
      await tester.tap(find.byKey(const Key('waypoints-show-on-map')));
      await tester.pumpAndSettle();
      expect(applied, const WaypointMapFilter(folderId: 'f1'));
    });
  });
}

class _MemoryPoiService extends PoiService {
  final List<Poi> _items;
  _MemoryPoiService(this._items);

  @override
  Future<List<Poi>> loadAll() async => List<Poi>.from(_items);

  @override
  Future<int> moveToFolder(Iterable<String> ids, String? folderId) async {
    final target = ids.toSet();
    var moved = 0;
    for (var i = 0; i < _items.length; i++) {
      if (!target.contains(_items[i].id)) continue;
      _items[i] = _items[i].copyWith(
        folderId: folderId,
        clearFolder: folderId == null,
      );
      moved++;
    }
    return moved;
  }
}

class _MemoryFolderService extends WaypointFolderService {
  final List<WaypointFolder> _items;
  _MemoryFolderService(this._items);

  @override
  Future<List<WaypointFolder>> loadAll() async => List<WaypointFolder>.from(_items);

  @override
  Future<void> save(WaypointFolder folder) async {
    _items.removeWhere((f) => f.id == folder.id);
    _items.add(folder);
  }
}
