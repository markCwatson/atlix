import 'dart:io';

import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/models/gpx_route.dart';
import 'package:atlix/models/hunting_spot.dart';
import 'package:atlix/models/poi.dart';
import 'package:atlix/services/hunting_spot_service.dart';
import 'package:atlix/services/units_service.dart';
import 'package:atlix/widgets/stands/hunting_spot_map_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

final _now = DateTime.utc(2026, 10, 1);

Poi _poi(String id, String type, String name) => Poi(
  id: id,
  typeId: type,
  name: name,
  latitude: 44.65,
  longitude: -63.57,
  timestamp: _now,
);

final _stand = _poi('stand_1', 'tree_stand', 'Nico');
final _parking = _poi('park_1', 'parking', 'Gate Pullout');
final _cam = _poi('cam_1', 'trail_cam', 'Ridge Cam');

final _walkIn = GpxRoute(
  id: 'route_1',
  name: 'Walk-in: Nico',
  segments: const [
    [
      GpxPoint(lat: 44.650, lon: -63.570),
      GpxPoint(lat: 44.651, lon: -63.569),
    ],
  ],
  importedAt: _now,
  targetPoiId: 'stand_1',
  isWalkIn: true,
);

SpotMeasurement _measurement(String id, String label) => SpotMeasurement(
  id: id,
  label: label,
  points: const [
    SpotPoint(lat: 44.651, lon: -63.569),
    SpotPoint(lat: 44.652, lon: -63.568),
  ],
  totalMeters: 140,
  createdAt: _now,
);

SpotBallisticSolution _shot(
  String id,
  String label, {
  bool onMap = false,
}) => SpotBallisticSolution(
  id: id,
  label: label,
  rifleName: '.308 Win',
  rangeYards: 225,
  shotAngleDeg: 0,
  dropInches: -4.2,
  dropMoa: 1.8,
  dropClicks: 7,
  windDriftInches: 2.0,
  windDriftMoa: 0.9,
  windDriftClicks: 4,
  shooterLat: onMap ? 44.651 : null,
  shooterLon: onMap ? -63.569 : null,
  targetLat: onMap ? 44.652 : null,
  targetLon: onMap ? -63.568 : null,
  createdAt: _now,
);

HuntingSpot _spot({
  String? parkingId,
  String? walkInId,
  List<String> linked = const [],
  List<SpotMeasurement> measurements = const [],
  List<SpotBallisticSolution> shots = const [],
}) => HuntingSpot(
  id: 'spot_stand_1',
  standPoiId: 'stand_1',
  parkingPoiId: parkingId,
  walkInRouteId: walkInId,
  linkedPoiIds: linked,
  measurements: measurements,
  ballisticSolutions: shots,
  createdAt: _now,
  updatedAt: _now,
);

class _Calls {
  final log = <String>[];
}

Future<void> _pumpCard(
  WidgetTester tester, {
  required HuntingSpot spot,
  Poi? parking,
  GpxRoute? walkIn,
  List<Poi> linked = const [],
  _Calls? calls,
  bool expanded = true,
}) async {
  tester.view.physicalSize = const Size(430, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final c = calls ?? _Calls();
  await tester.pumpWidget(
    BlocProvider(
      create: (_) => UnitsCubit(UnitsService()),
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: HuntingSpotMapCard(
              key: const ValueKey('card-under-test'),
              spot: spot,
              stand: _stand,
              parkingPoi: parking,
              walkInRoute: walkIn,
              linkedPois: linked,
              initiallyExpanded: expanded,
              onVisibilityChanged: (_) {},
              onFocusSpot: () {},
              onEditGoodWinds: () {},
              onManageLinkedPois: () => c.log.add('link'),
              onShareSpot: () {},
              onClose: () {},
              onAddWalkIn: () => c.log.add('addWalkIn'),
              onEditWalkIn: () => c.log.add('editWalkIn'),
              onRedrawWalkIn: () => c.log.add('redrawWalkIn'),
              onRemoveWalkIn: () => c.log.add('removeWalkIn'),
              onSetParking: () => c.log.add('setParking'),
              onRemoveParking: () => c.log.add('removeParking'),
              onFocusLinkedPoi: (p) => c.log.add('focus:${p.id}'),
              onEditLinkedPoi: (p) => c.log.add('editPoi:' + p.id),
              onUnlinkPoi: (p) => c.log.add('unlink:${p.id}'),
              onNewLinkedPoi: () => c.log.add('newPoi'),
              onShowMeasurement: (m) => c.log.add('showM:${m.id}'),
              onRenameMeasurement: (id) => c.log.add('renameM:${id}'),
              onDeleteMeasurement: (id) => c.log.add('deleteM:${id}'),
              onAddMeasurement: () => c.log.add('addM'),
              onShowBallistic: (b) => c.log.add('showB:${b.id}'),
              onRenameBallistic: (id) => c.log.add('renameB:${id}'),
              onDeleteBallistic: (id) => c.log.add('deleteB:${id}'),
              onSetBallisticTarget: (id) => c.log.add('target:${id}'),
              onAddShot: () => c.log.add('addShot'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final f = find.byKey(ValueKey(key));
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await tester.pump();
}

void main() {
  group('HuntingSpotMapCard asset actions', () {
    testWidgets('empty spot offers an add action for every asset type', (
      tester,
    ) async {
      final c = _Calls();
      await _pumpCard(tester, spot: _spot(), calls: c);
      expect(find.text('SHOW'), findsOneWidget);
      for (final k in [
        'spot-asset-add-walk-in',
        'spot-asset-add-parking',
        'spot-asset-link-waypoint',
        'spot-asset-new-poi',
        'spot-asset-add-measurement',
        'spot-asset-add-shot',
      ]) {
        expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
      }
      expect(find.byKey(const ValueKey('spot-asset-edit-walk-in')), findsNothing);
      expect(find.byKey(const ValueKey('spot-asset-move-parking')), findsNothing);

      await _tap(tester, 'spot-asset-add-walk-in');
      await _tap(tester, 'spot-asset-add-parking');
      await _tap(tester, 'spot-asset-link-waypoint');
      await _tap(tester, 'spot-asset-new-poi');
      await _tap(tester, 'spot-asset-add-measurement');
      await _tap(tester, 'spot-asset-add-shot');
      expect(c.log, [
        'addWalkIn',
        'setParking',
        'link',
        'newPoi',
        'addM',
        'addShot',
      ]);
    });

    testWidgets('walk-in route shows distance with Edit, Redraw and Remove', (
      tester,
    ) async {
      final c = _Calls();
      await _pumpCard(
        tester,
        spot: _spot(walkInId: 'route_1'),
        walkIn: _walkIn,
        calls: c,
      );
      expect(find.byKey(const ValueKey('spot-asset-add-walk-in')), findsNothing);
      expect(find.textContaining('Walk-in: Nico · '), findsOneWidget);
      await _tap(tester, 'spot-asset-edit-walk-in');
      await _tap(tester, 'spot-asset-redraw-walk-in');
      await _tap(tester, 'spot-asset-remove-walk-in');
      expect(c.log, ['editWalkIn', 'redrawWalkIn', 'removeWalkIn']);
    });

    testWidgets('parking shows Move and Remove', (tester) async {
      final c = _Calls();
      await _pumpCard(
        tester,
        spot: _spot(parkingId: 'park_1'),
        parking: _parking,
        calls: c,
      );
      expect(find.text('Gate Pullout'), findsOneWidget);
      await _tap(tester, 'spot-asset-move-parking');
      await _tap(tester, 'spot-asset-remove-parking');
      expect(c.log, ['setParking', 'removeParking']);
    });

    testWidgets('linked waypoint tap flies to it and unlink removes the link', (
      tester,
    ) async {
      final c = _Calls();
      await _pumpCard(
        tester,
        spot: _spot(linked: ['cam_1']),
        linked: [_cam],
        calls: c,
      );
      expect(find.text('LINKED WAYPOINTS (1)'), findsOneWidget);
      await _tap(tester, 'spot-asset-poi-cam_1');
      await _tap(tester, 'spot-asset-edit-poi-cam_1');
      await _tap(tester, 'spot-asset-unlink-poi-cam_1');
      expect(c.log, ['focus:cam_1', 'editPoi:cam_1', 'unlink:cam_1']);
    });

    testWidgets('measurement tap shows it, with Rename and Delete', (
      tester,
    ) async {
      final c = _Calls();
      await _pumpCard(
        tester,
        spot: _spot(measurements: [_measurement('m1', 'To food plot')]),
        calls: c,
      );
      expect(find.textContaining('To food plot · '), findsOneWidget);
      await _tap(tester, 'spot-asset-measurement-m1');
      await _tap(tester, 'spot-asset-rename-measurement-m1');
      await _tap(tester, 'spot-asset-delete-measurement-m1');
      expect(c.log, ['showM:m1', 'renameM:m1', 'deleteM:m1']);
    });

    testWidgets('shots: Rename, Delete, and Set target only without a line', (
      tester,
    ) async {
      final c = _Calls();
      await _pumpCard(
        tester,
        spot: _spot(
          shots: [_shot('b1', 'Ridge crossing'), _shot('b2', 'Mapped', onMap: true)],
        ),
        calls: c,
      );
      expect(
        find.byKey(const ValueKey('spot-asset-set-target-b1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('spot-asset-set-target-b2')),
        findsNothing,
      );
      // Tap the row title, not the centre (which sits on Set target).
      await tester.tap(find.textContaining('Ridge crossing ·'));
      await tester.pump();
      await tester.tap(find.textContaining('Mapped ·'));
      await tester.pump();
      await _tap(tester, 'spot-asset-set-target-b1');
      await _tap(tester, 'spot-asset-rename-shot-b1');
      await _tap(tester, 'spot-asset-delete-shot-b2');
      expect(c.log, ['showB:b2', 'target:b1', 'renameB:b1', 'deleteB:b2']);
    });

    testWidgets('show/hide chips stay toggles and do not trigger edits', (
      tester,
    ) async {
      final c = _Calls();
      await _pumpCard(tester, spot: _spot(), calls: c);
      await tester.tap(find.byKey(const ValueKey('spot-toggle-pois')));
      await tester.pump();
      expect(c.log, isEmpty);
    });

    testWidgets('card refreshes in place with new assets and chip counts', (
      tester,
    ) async {
      await _pumpCard(tester, spot: _spot());
      expect(find.text('POIs (0)'), findsOneWidget);
      expect(find.text('Measures (0)'), findsOneWidget);
      expect(find.text('Shots (0)'), findsOneWidget);
      expect(find.byKey(const ValueKey('spot-asset-add-walk-in')), findsOneWidget);

      // Same widget position, new data: the expanded list stays open.
      await _pumpCard(
        tester,
        spot: _spot(
          parkingId: 'park_1',
          walkInId: 'route_1',
          linked: ['cam_1'],
          measurements: [_measurement('m1', 'To food plot')],
          shots: [_shot('b1', 'Ridge crossing')],
        ),
        parking: _parking,
        walkIn: _walkIn,
        linked: [_cam],
        expanded: false,
      );
      expect(find.text('POIs (1)'), findsOneWidget);
      expect(find.text('Measures (1)'), findsOneWidget);
      expect(find.text('Shots (1)'), findsOneWidget);
      expect(find.byKey(const ValueKey('spot-asset-walk-in')), findsOneWidget);
      expect(find.text('Gate Pullout'), findsOneWidget);
      expect(find.byKey(const ValueKey('spot-asset-poi-cam_1')), findsOneWidget);

      // Removing the linked POI updates the list and count in place.
      await _pumpCard(tester, spot: _spot(), expanded: false);
      expect(find.text('POIs (0)'), findsOneWidget);
      expect(find.byKey(const ValueKey('spot-asset-poi-cam_1')), findsNothing);
      expect(find.text('No linked waypoints yet.'), findsOneWidget);
    });

    testWidgets('Assets expansion is reported so the map can restore it', (
      tester,
    ) async {
      final seen = <bool>[];
      tester.view.physicalSize = const Size(430, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        BlocProvider(
          create: (_) => UnitsCubit(UnitsService()),
          child: MaterialApp(
            home: Scaffold(
              body: HuntingSpotMapCard(
                spot: _spot(),
                stand: _stand,
                initiallyExpanded: true,
                onExpandedChanged: seen.add,
                onVisibilityChanged: (_) {},
                onFocusSpot: () {},
                onEditGoodWinds: () {},
                onManageLinkedPois: () {},
                onShareSpot: () {},
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      expect(find.text('WALK-IN ROUTE'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('spot-card-expand')));
      await tester.pump();
      expect(find.text('WALK-IN ROUTE'), findsNothing);
      await tester.pump();
      expect(seen, [false]);
    });

    testWidgets('asset action buttons have 44 pt tap targets', (tester) async {
      await _pumpCard(
        tester,
        spot: _spot(
          parkingId: 'park_1',
          walkInId: 'route_1',
          linked: ['cam_1'],
          measurements: [_measurement('m1', 'To food plot')],
          shots: [_shot('b1', 'Ridge crossing')],
        ),
        parking: _parking,
        walkIn: _walkIn,
        linked: [_cam],
      );
      for (final k in [
        'spot-asset-edit-walk-in',
        'spot-asset-remove-walk-in',
        'spot-asset-move-parking',
        'spot-asset-edit-poi-cam_1',
        'spot-asset-unlink-poi-cam_1',
        'spot-asset-rename-measurement-m1',
        'spot-asset-delete-measurement-m1',
        'spot-asset-set-target-b1',
        'spot-asset-add-measurement',
        'spot-asset-add-shot',
        'spot-asset-new-poi',
      ]) {
        final size = tester.getSize(find.byKey(ValueKey(k)));
        expect(size.height, greaterThanOrEqualTo(44), reason: k);
        expect(size.width, greaterThanOrEqualTo(44), reason: k);
      }
    });
  });

  group('HuntingSpotService asset edits used by the card', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('atlix_card_assets_');
      Hive.init(dir.path);
    });
    tearDown(() async {
      await Hive.close();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('walk-in detach keeps the detached flag, parking unlink clears', () async {
      final svc = HuntingSpotService.instance;
      await svc.save(_spot(walkInId: 'route_1', parkingId: 'park_1'));
      final detached = await svc.setWalkInRoute('spot_stand_1', null);
      expect(detached!.walkInRouteId, isNull);
      expect(detached.walkInRouteDetached, isTrue);
      final noParking = await svc.setParkingPoi('spot_stand_1', null);
      expect(noParking!.parkingPoiId, isNull);
      expect(noParking.walkInRouteDetached, isTrue);
    });

    test('link, unlink, rename and delete keep the other assets', () async {
      final svc = HuntingSpotService.instance;
      await svc.save(
        _spot(
          measurements: [_measurement('m1', 'Old')],
          shots: [_shot('b1', 'Shot')],
        ),
      );
      await svc.linkPoi('spot_stand_1', 'cam_1');
      var s = (await svc.getById('spot_stand_1'))!;
      expect(s.linkedPoiIds, ['cam_1']);
      await svc.unlinkPoi('spot_stand_1', 'cam_1');
      s = (await svc.getById('spot_stand_1'))!;
      expect(s.linkedPoiIds, isEmpty);

      final m = s.measurements.single;
      await svc.addMeasurement(
        'spot_stand_1',
        SpotMeasurement(
          id: m.id,
          label: 'New name',
          points: m.points,
          totalMeters: m.totalMeters,
          createdAt: m.createdAt,
        ),
      );
      s = (await svc.getById('spot_stand_1'))!;
      expect(s.measurements.single.displayLabel, 'New name');
      expect(s.measurements.single.points.length, 2);

      await svc.addMeasurement('spot_stand_1', _measurement('m2', 'Second'));
      await svc.removeMeasurement('spot_stand_1', 'm1');
      s = (await svc.getById('spot_stand_1'))!;
      expect(s.measurements.map((m) => m.id), ['m2']);
      expect(s.ballisticSolutions.single.id, 'b1');

      await svc.removeBallisticSolution('spot_stand_1', 'b1');
      s = (await svc.getById('spot_stand_1'))!;
      expect(s.ballisticSolutions, isEmpty);
      expect(s.measurements.single.id, 'm2');
    });
  });
}
