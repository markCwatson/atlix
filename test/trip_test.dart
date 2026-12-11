import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:atlix/models/trip.dart';
import 'package:atlix/services/trip_service.dart';

void main() {
  group('Trip model', () {
    var n = 0;
    String id() => 'id${n++}';
    final trip = Trip(
      id: 't',
      name: 'Elk camp',
      startDate: DateTime(2026, 9, 1),
    );

    test('JSON round trip keeps every field', () {
      final full = trip
          .copyWith(
            endDate: DateTime(2026, 9, 4),
            notes: 'North unit',
            hikeIds: ['h1'],
            waypointIds: ['w1', 'w2'],
            offlineRegionNames: ['Unit 7'],
          )
          .withTemplate(PackingTemplates.dayHike, id)
          .withItemToggled('id0');
      expect(Trip.fromJson(full.toJson()), full);
      expect(full.packedCount, 1);
    });

    test('minimal JSON reads with defaults', () {
      final t = Trip.fromJson({
        'id': 'x',
        'name': 'n',
        'startDate': '2026-01-01T00:00:00.000',
      });
      expect(t.endDate, isNull);
      expect(t.notes, '');
      expect(t.hikeIds, isEmpty);
      expect(t.packingList, isEmpty);
      expect(t.packingProgress, 0);
    });

    test('starter templates have the expected items', () {
      expect(PackingTemplates.all.map((t) => t.name), [
        'Day Hike',
        'Overnight Camp',
        'Hunting Trip',
      ]);
      expect(
        PackingTemplates.huntingTrip.items.map((i) => i.name),
        contains('License & tags'),
      );
      expect(
        PackingTemplates.byId('overnight_camp'),
        PackingTemplates.overnightCamp,
      );
      expect(PackingTemplates.byId('nope'), isNull);
    });

    test('applying templates skips items already listed', () {
      final day = trip.withTemplate(PackingTemplates.dayHike, id);
      expect(day.packingList.length, PackingTemplates.dayHike.items.length);
      expect(day.withTemplate(PackingTemplates.dayHike, id), day);

      // Headlamp and First aid kit are shared with Overnight Camp.
      final both = day.withTemplate(PackingTemplates.overnightCamp, id);
      final names = both.packingList.map((i) => i.name.toLowerCase()).toList();
      expect(names.toSet().length, names.length);
      expect(names.where((x) => x == 'headlamp').length, 1);
      expect(both.packingList.length, 8 + 9 - 2);
    });

    test('custom items: trimmed, no blanks or duplicates', () {
      final t = trip.withItem('  Bug spray ', 'a');
      expect(t.packingList.single.name, 'Bug spray');
      expect(t.withItem('bug SPRAY', 'b'), t);
      expect(t.withItem('   ', 'c'), t);
    });

    test('toggle and remove items', () {
      final t = trip.withItem('Rope', 'r').withItem('Map', 'm');
      final toggled = t.withItemToggled('r');
      expect(toggled.packingList.first.isChecked, isTrue);
      expect(toggled.packingProgress, 0.5);
      expect(toggled.withItemToggled('r').packingList.first.isChecked, isFalse);
      expect(toggled.withoutItem('r').packingList.map((i) => i.id), ['m']);
    });

    test('links are de-duplicated and removable', () {
      final t = trip
          .withHike('h')
          .withHike('h')
          .withWaypoint('w')
          .withRegion(' Unit 7 ')
          .withRegion('');
      expect(t.hikeIds, ['h']);
      expect(t.waypointIds, ['w']);
      expect(t.offlineRegionNames, ['Unit 7']);
      final cleared = t
          .withoutHike('h')
          .withoutWaypoint('w')
          .withoutRegion('Unit 7');
      expect(cleared.hikeIds, isEmpty);
      expect(cleared.waypointIds, isEmpty);
      expect(cleared.offlineRegionNames, isEmpty);
    });

    test('copyWith can clear the end date', () {
      final t = trip.copyWith(endDate: DateTime(2026, 9, 3));
      expect(t.copyWith(clearEndDate: true).endDate, isNull);
    });
  });

  group('TripService (Hive)', () {
    late Directory dir;
    late TripService service;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('atlix_trips_');
      Hive.init(dir.path);
      service = TripService();
    });

    tearDown(() async {
      await Hive.close();
      dir.deleteSync(recursive: true);
    });

    test('create, read, update, delete', () async {
      expect(await service.loadAll(), isEmpty);
      final t = await service.create(
        name: '  Weekend  ',
        startDate: DateTime(2026, 7, 1),
        endDate: DateTime(2026, 7, 2),
        notes: ' bring the dog ',
      );
      expect(t.name, 'Weekend');
      expect(t.notes, 'bring the dog');
      expect(await service.load(t.id), t);

      await service.save(t.copyWith(name: 'Long weekend'));
      expect((await service.load(t.id))!.name, 'Long weekend');
      expect((await service.loadAll()).length, 1);

      await service.delete(t.id);
      expect(await service.load(t.id), isNull);
      expect(await service.loadAll(), isEmpty);
    });

    test('blank name gets a default', () async {
      final t = await service.create(name: ' ', startDate: DateTime(2026));
      expect(t.name, 'Untitled trip');
    });

    test('persists across a reopen', () async {
      final t = await service.create(
        name: 'Ridge',
        startDate: DateTime(2026, 5, 5),
        template: PackingTemplates.overnightCamp,
      );
      await Hive.close();
      Hive.init(dir.path);
      final reread = await TripService().load(t.id);
      expect(reread, t);
      expect(reread!.packingList.length, 9);
    });

    test('lists newest start date first', () async {
      await service.create(name: 'old', startDate: DateTime(2025, 1, 1));
      await service.create(name: 'new', startDate: DateTime(2026, 1, 1));
      await service.create(name: 'mid', startDate: DateTime(2025, 6, 1));
      expect((await service.loadAll()).map((t) => t.name), [
        'new',
        'mid',
        'old',
      ]);
    });

    test('attach and detach hikes, waypoints and offline regions', () async {
      final t = await service.create(name: 'T', startDate: DateTime(2026));
      await service.attachHike(t.id, 'h1');
      await service.attachHike(t.id, 'h1');
      await service.attachWaypoint(t.id, 'w1');
      await service.attachRegion(t.id, 'Unit 7');
      var stored = (await service.load(t.id))!;
      expect(stored.hikeIds, ['h1']);
      expect(stored.waypointIds, ['w1']);
      expect(stored.offlineRegionNames, ['Unit 7']);

      await service.detachHike(t.id, 'h1');
      await service.detachWaypoint(t.id, 'w1');
      await service.detachRegion(t.id, 'Unit 7');
      stored = (await service.load(t.id))!;
      expect(stored.hikeIds, isEmpty);
      expect(stored.waypointIds, isEmpty);
      expect(stored.offlineRegionNames, isEmpty);
    });

    test('checklist: add, toggle, remove, apply templates', () async {
      final t = await service.create(
        name: 'Hunt',
        startDate: DateTime(2026, 10, 1),
        template: PackingTemplates.huntingTrip,
      );
      expect(t.packingList.length, 10);

      var stored = (await service.addItem(t.id, 'Thermos'))!;
      expect(stored.packingList.last.name, 'Thermos');
      stored = (await service.addItem(t.id, 'thermos'))!;
      expect(stored.packingList.length, 11);

      final itemId = stored.packingList.first.id;
      await service.toggleItem(t.id, itemId);
      stored = (await service.load(t.id))!;
      expect(stored.packingList.first.isChecked, isTrue);
      expect(stored.packedCount, 1);

      await service.removeItem(t.id, itemId);
      stored = (await service.load(t.id))!;
      expect(stored.packingList.any((i) => i.id == itemId), isFalse);

      await service.applyTemplate(t.id, PackingTemplates.huntingTrip);
      final again = (await service.load(t.id))!;
      // Only the removed item comes back; nothing is duplicated.
      expect(again.packingList.length, 11);
      final names = again.packingList.map((i) => i.name.toLowerCase()).toList();
      expect(names.toSet().length, names.length);
    });

    test('updates to a missing trip return null', () async {
      expect(await service.attachHike('nope', 'h'), isNull);
    });
  });
}
