import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:atlix/models/poi.dart';
import 'package:atlix/models/waypoint_types.dart';
import 'package:atlix/services/poi_service.dart';
import 'package:atlix/services/waypoint_recents_service.dart';

void main() {
  group('catalogue', () {
    test(
      'has every onX type plus extras, unique, Location first, rest alphabetical',
      () {
        final all = WaypointTypes.all;
        expect(all.length, inInclusiveRange(97, 110));
        expect(all.map((t) => t.id).toSet().length, all.length);
        expect(all.first.id, 'location');
        final labels = all.skip(1).map((t) => t.label.toLowerCase()).toList();
        expect(labels, [...labels]..sort());
      },
    );

    test('contains every onX waypoint type (97)', () {
      final labels = WaypointTypes.all.map((t) => t.label).toSet();
      const required = [
        'Location',
        '4x4',
        'Access',
        'Antelope',
        'Arrow',
        'ATV',
        'Bait',
        'Bear',
        'Bedding Area',
        'Bike',
        'Blind',
        'Blood',
        'Boat Ramp',
        'Bobcat',
        'Buck',
        'Buck Mule Deer',
        'Buck Whitetail',
        'Cabin',
        'Camp',
        'Caribou',
        'Chukar',
        'Cow Elk',
        'Coyote',
        'Crossing',
        'Deadhead',
        'Deer Feeder',
        'Doe',
        'Dog',
        'Dove',
        'Ducks',
        'Elk',
        'Elk Shed',
        'Feeding Area',
        'Fish',
        'Fishing',
        'Food Plot',
        'Food Source',
        'Fox',
        'Gate',
        'Gear',
        'Geese',
        'Glassing Area',
        'Hazard',
        'Hell Hole',
        'Hiker',
        'Hog',
        'Horseback',
        'House',
        'Javelina',
        'Junction',
        'Ladder Stand',
        'Lookout',
        'Meat',
        'Mineral Site',
        'Moose',
        'Mountain Goat',
        'Mountain Lion',
        'Mushroom',
        'Oryx',
        'Pack',
        'Parking',
        'Pheasant',
        'Photo',
        'Pinch Point',
        'Plane',
        'Point of Interest',
        'Prepped Tree',
        'Quail',
        'Rabbit',
        'Raccoon',
        'Roost Tree',
        'Rub',
        'Saddle',
        'Sandhill Crane',
        'Sasquatch',
        'Scat',
        'Scrape',
        'Shed Antler',
        'Sheep',
        'Shot',
        'Squirrel',
        'Tracks',
        'Trail',
        'Trail Cam',
        'Trap',
        'Tree Stand',
        'Truck',
        'Turkey',
        'Turkey Gobbler',
        'Turkey Hen',
        'Turkey Jake',
        'Turkey Strut Zone',
        'Turn Here',
        'Upland',
        'Wallow',
        'Water Source',
        'Wolf',
      ];
      expect(required.length, 97);
      expect(required.where((r) => !labels.contains(r)), isEmpty);
    });

    test('every type has a bundled SVG that is declared in pubspec', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('assets/icons/waypoints/'));
      for (final t in WaypointTypes.all) {
        final f = File(t.asset);
        expect(f.existsSync(), isTrue, reason: t.asset);
        expect(f.readAsStringSync(), contains('<svg'), reason: t.asset);
      }
    });

    test('byId falls back to Location for unknown or null ids', () {
      expect(WaypointTypes.byId('buck').label, 'Buck');
      expect(WaypointTypes.byId('nope').id, 'location');
      expect(WaypointTypes.byId(null).id, 'location');
    });

    test('default name format is Waypoint MM/DD/YY HH:mm', () {
      expect(
        WaypointTypes.defaultName(DateTime(2026, 12, 7, 21, 48)),
        'Waypoint 12/07/26 21:48',
      );
      expect(
        WaypointTypes.defaultName(DateTime(2027, 1, 2, 3, 4)),
        'Waypoint 01/02/27 03:04',
      );
    });
  });

  group('search', () {
    List<String> ids(String q) =>
        WaypointTypes.search(q).map((t) => t.id).toList();

    test('empty query returns everything in order', () {
      expect(ids(''), WaypointTypes.all.map((t) => t.id));
      expect(ids('   '), WaypointTypes.all.map((t) => t.id));
    });

    test('matches labels case-insensitively', () {
      expect(ids('BEAR'), contains('bear'));
      expect(ids('tree'), contains('tree_stand'));
      expect(ids('tree'), isNot(contains('bear')));
    });

    test('matches keywords and multiple tokens', () {
      expect(ids('deer'), containsAll(['buck', 'mule_deer', 'whitetail']));
      expect(ids('ladder stand'), contains('stand'));
      expect(ids('mule deer'), ['mule_deer']);
    });

    test('no match gives an empty list', () {
      expect(ids('zzzzqq'), isEmpty);
    });
  });

  group('recently used', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('atlix_hive_');
      Hive.init(dir.path);
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    test('starts with the defaults', () async {
      final r = await WaypointRecentsService().load();
      expect(r, WaypointTypes.defaultRecentIds);
      expect(r.length, WaypointRecentsService.maxRecents);
    });

    test('markUsed moves to front, de-duplicates and caps at 4', () async {
      final s = WaypointRecentsService();
      expect(await s.markUsed('bear'), startsWith2('bear'));
      await s.markUsed('elk');
      final r = await s.markUsed('bear');
      expect(r.first, 'bear');
      expect(r[1], 'elk');
      expect(r.toSet().length, r.length);
      expect(r.length, 4);
    });

    test('persists across service instances and box reopen', () async {
      await WaypointRecentsService().markUsed('moose');
      await Hive.close();
      Hive.init(dir.path);
      final r = await WaypointRecentsService().load();
      expect(r.first, 'moose');
    });

    test('ignores unknown or corrupt stored data', () async {
      final box = await Hive.openBox<String>(WaypointRecentsService.boxName);
      await box.put('recent_types', jsonEncode(['gone', 'buck', 'buck']));
      expect((await WaypointRecentsService().load()).first, 'buck');
      await box.put('recent_types', 'not json');
      expect(
        await WaypointRecentsService().load(),
        WaypointTypes.defaultRecentIds,
      );
    });
  });

  group('Poi migration', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('atlix_hive_');
      Hive.init(dir.path);
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    Map<String, dynamic> legacy(String id, String type, {String? note}) => {
      'id': id,
      'type': type,
      'latitude': 44.6,
      'longitude': -63.5,
      'note': note,
      'photoPath': null,
      'timestamp': '2026-10-01T10:00:00.000',
    };

    test('legacy types map to catalogue ids; unknown becomes Location', () {
      expect(Poi.fromJson(legacy('1', 'campsite')).typeId, 'camp');
      expect(Poi.fromJson(legacy('2', 'treeStand')).typeId, 'tree_stand');
      expect(Poi.fromJson(legacy('3', 'trailCam')).typeId, 'trail_camera');
      expect(Poi.fromJson(legacy('4', 'waterSource')).typeId, 'water');
      expect(Poi.fromJson(legacy('5', 'foodPlot')).typeId, 'food_plot');
      expect(Poi.fromJson(legacy('6', 'parking')).typeId, 'parking');
      expect(Poi.fromJson(legacy('7', 'custom')).typeId, 'location');
      expect(Poi.fromJson(legacy('8', 'somethingNew')).typeId, 'location');
    });

    test('display name falls back name > note > type label', () {
      final p = Poi.fromJson(legacy('1', 'campsite', note: 'Big pine'));
      expect(p.displayName, 'Big pine');
      expect(Poi.fromJson(legacy('2', 'campsite')).displayName, 'Camp');
      expect(p.copyWith(name: 'Named').displayName, 'Named');
    });

    test('json round trip keeps type and a legacy field for old builds', () {
      final p = Poi.fromJson(
        legacy('1', 'treeStand'),
      ).copyWith(typeId: 'buck', name: 'Rub line');
      final json = p.toJson();
      expect(json['typeId'], 'buck');
      expect(json['type'], 'custom');
      expect(Poi.fromJson(json).typeId, 'buck');
      expect(Poi.fromJson(json).name, 'Rub line');
      expect(Poi.fromJson({...json, 'typeId': 'removed'}).typeId, 'location');
    });

    test('loadAll migrates stored pins once and keeps a backup', () async {
      final box = await Hive.openBox<String>('poi_pins');
      final raw = jsonEncode([
        legacy('a', 'campsite', note: 'Home camp'),
        legacy('b', 'custom'),
      ]);
      await box.put('pins', raw);

      final service = PoiService();
      final pois = await service.loadAll();
      expect(pois.map((p) => p.typeId), ['camp', 'location']);
      expect(pois.first.displayName, 'Home camp');

      final stored = jsonDecode(box.get('pins')!) as List;
      expect(stored.every((m) => (m as Map)['typeId'] != null), isTrue);
      expect(box.get('pins_pre_waypoint_types'), raw);

      // Second load is stable and does not overwrite the backup.
      await service.update(pois.first.copyWith(typeId: 'cabin'));
      final again = await service.loadAll();
      expect(again.first.typeId, 'cabin');
      expect(box.get('pins_pre_waypoint_types'), raw);
    });
  });
}

Matcher startsWith2(String id) =>
    predicate<List<String>>((l) => l.first == id, 'starts with $id');
