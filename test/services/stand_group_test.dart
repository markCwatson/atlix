import 'dart:io';

import 'package:atlix/models/poi.dart';
import 'package:atlix/models/stand_group.dart';
import 'package:atlix/services/backup/backup_validation.dart';
import 'package:atlix/services/stand_group_service.dart';
import 'package:atlix/widgets/stands/stand_groups_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('atlix_stand_group_test_');
    Hive.init(tempDir.path);
  });

  tearDown(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Poi makeStand(String id, String name) => Poi(
    id: id,
    name: name,
    typeId: 'tree_stand',
    latitude: 44.65,
    longitude: -63.57,
    timestamp: DateTime.utc(2027, 1, 2),
  );

  test('StandGroup JSON roundtrip, deduplication, and backup validation', () {
    final g = StandGroup(
      id: 'g1',
      name: 'North Ridge',
      standPoiIds: const ['s1', 's2', 's1'],
      createdAt: DateTime.utc(2027, 1, 2, 10),
      updatedAt: DateTime.utc(2027, 1, 2, 11),
    );
    expect(g.standPoiIds, ['s1', 's2']);
    final json = g.toJson();
    expect(StandGroup.fromJson(json), g);
    // Backup validation accepts stand_groups records
    expect(() => decodeListRecord('stand_groups', json), returnsNormally);
  });

  test('StandGroupService CRUD, membership, rename, delete', () async {
    final svc = StandGroupService();
    final g1 = await svc.create('North Ridge', standPoiIds: ['s1']);
    final g2 = await svc.create('Cedar Swamp', standPoiIds: ['s2']);

    var all = await svc.loadAll();
    expect(all.map((g) => g.name).toList(), ['Cedar Swamp', 'North Ridge']);

    await svc.addStand(g1.id, 's2');
    expect((await svc.getById(g1.id))!.standPoiIds, ['s1', 's2']);

    await svc.removeStand(g1.id, 's1');
    expect((await svc.getById(g1.id))!.standPoiIds, ['s2']);

    await svc.setStandGroups('s3', {g1.id, g2.id});
    expect((await svc.groupsForStand('s3')).length, 2);

    await svc.rename(g1.id, 'South Ridge');
    expect((await svc.getById(g1.id))!.name, 'South Ridge');

    await svc.removeStandFromAll('s3');
    expect(await svc.groupsForStand('s3'), isEmpty);

    await svc.delete(g2.id);
    all = await svc.loadAll();
    expect(all.map((g) => g.id).toList(), [g1.id]);
  });

  testWidgets('StandGroupsSheet shows groups and triggers Show on map', (
    tester,
  ) async {
    final svc = StandGroupService();
    final group = (await tester.runAsync(
      () => svc.create('North Ridge', standPoiIds: ['s1', 's2']),
    ))!;
    StandGroup? shown;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StandGroupsSheet(
            allPois: [makeStand('s1', 'Oak Stand'), makeStand('s2', 'Pine Stand')],
            service: svc,
            onShowGroup: (g) => shown = g,
          ),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    expect(find.text('North Ridge'), findsOneWidget);
    expect(find.textContaining('2 stands'), findsOneWidget);

    await tester.tap(find.byKey(ValueKey('stand-group-show-${group.id}')));
    await tester.pump();
    expect(shown?.id, group.id);
  });

  testWidgets('StandGroupMapCard displays stands and handles selection & close', (
    tester,
  ) async {
    final group = StandGroup(
      id: 'g1',
      name: 'North Ridge',
      standPoiIds: const ['s1', 's2'],
      createdAt: DateTime.utc(2027, 1, 2),
      updatedAt: DateTime.utc(2027, 1, 2),
    );
    Poi? picked;
    var closed = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StandGroupMapCard(
            group: group,
            stands: [makeStand('s1', 'Oak Stand'), makeStand('s2', 'Pine Stand')],
            onSelectStand: (p) => picked = p,
            onManageGroups: () {},
            onClose: () => closed = true,
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('stand-group-card-title')), findsOneWidget);
    expect(find.text('North Ridge'), findsOneWidget);
    expect(find.text('2 stands'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('stand-group-chip-s2')));
    await tester.pump();
    expect(picked?.id, 's2');

    await tester.tap(find.byKey(const ValueKey('stand-group-card-close')));
    await tester.pump();
    expect(closed, isTrue);
  });
}
