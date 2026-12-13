import 'dart:convert';
import 'dart:io';

import 'package:atlix/models/poi.dart';
import 'package:atlix/models/waypoint_colors.dart';
import 'package:atlix/models/waypoint_types.dart';
import 'package:atlix/screens/map/waypoint_detail_sheet.dart';
import 'package:atlix/screens/map/waypoint_editor_sheet.dart';
import 'package:atlix/screens/map/waypoint_pin_renderer.dart';
import 'package:atlix/services/poi_service.dart';
import 'package:atlix/services/saved_photo_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

const kOnxLabels = [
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

/// Type ids that shipped before the onX catalogue; saved pins use them.
const kLegacyIds = [
  'location',
  '4x4',
  'access',
  'antelope',
  'arrow',
  'atv',
  'bait',
  'bear',
  'bedding_area',
  'bike',
  'blind',
  'blood_trail',
  'boat_ramp',
  'bobcat',
  'bridge',
  'buck',
  'cabin',
  'camp',
  'caribou',
  'coyote',
  'duck',
  'elk',
  'feeder',
  'fence',
  'fish',
  'food_plot',
  'gate',
  'glassing',
  'goose',
  'grouse',
  'harvest',
  'hazard',
  'hog',
  'moose',
  'mule_deer',
  'parking',
  'photo',
  'roost',
  'rub',
  'scat',
  'scrape',
  'shed',
  'sheep',
  'stand',
  'track',
  'trail_camera',
  'trailhead',
  'tree_stand',
  'turkey',
  'wallow',
  'water',
  'whitetail',
];

void main() {
  group('onX waypoint catalogue', () {
    test('has all 97 onX types', () {
      expect(kOnxLabels.length, 97);
      expect(kOnxLabels.toSet().length, 97);
      final labels = WaypointTypes.all.map((t) => t.label).toSet();
      expect(kOnxLabels.where((l) => !labels.contains(l)), isEmpty);
    });

    test('every type has a label, a known category and its own icon', () {
      final categoryIds = WaypointTypes.categories.map((c) => c.id).toSet();
      final svgs = <String, String>{};
      for (final t in WaypointTypes.all) {
        expect(t.label.trim(), isNotEmpty, reason: t.id);
        expect(categoryIds, contains(t.categoryId), reason: t.id);
        final f = File(t.asset);
        expect(f.existsSync(), isTrue, reason: t.asset);
        final svg = f.readAsStringSync();
        expect(svg, contains('<svg'), reason: t.id);
        expect(svgs[svg], isNull, reason: '${t.id} duplicates an icon');
        svgs[svg] = t.id;
      }
      expect(svgs.length, WaypointTypes.all.length);
    });

    test('labels and ids are unique', () {
      final all = WaypointTypes.all;
      expect(all.map((t) => t.id).toSet().length, all.length);
      expect(all.map((t) => t.label).toSet().length, all.length);
    });

    test('grouped() lists every type exactly once, no empty sections', () {
      final groups = WaypointTypes.grouped();
      expect(groups.length, WaypointTypes.categories.length);
      final ids = [for (final (_, ts) in groups) ...ts.map((t) => t.id)];
      expect(ids.length, WaypointTypes.all.length);
      expect(ids.toSet(), WaypointTypes.all.map((t) => t.id).toSet());
      for (final (c, ts) in groups) {
        expect(ts, isNotEmpty, reason: c.id);
        expect(ts.every((t) => t.categoryId == c.id), isTrue);
      }
      expect(groups.first.$1.id, 'general');
      expect(groups.first.$2.first.id, 'location');
    });

    test('categories group related types', () {
      String cat(String id) => WaypointTypes.byId(id).categoryId;
      for (final id in ['elk', 'cow_elk', 'doe', 'moose', 'javelina']) {
        expect(cat(id), 'big_game', reason: id);
      }
      expect(cat('turkey_hen'), 'birds');
      expect(cat('duck'), 'birds');
      expect(cat('truck'), 'vehicles');
      expect(cat('tree_stand'), 'sign');
      expect(cat('mushroom'), 'fishing');
      expect(cat('saddle'), 'terrain');
      expect(cat('cabin'), 'camp');
    });

    test('grouped() filters by search, including category names', () {
      final turkey = WaypointTypes.grouped('turkey');
      expect(turkey.map((g) => g.$1.id), contains('birds'));
      expect(
        turkey.expand((g) => g.$2).map((t) => t.id),
        containsAll(['turkey', 'turkey_gobbler', 'turkey_hen', 'turkey_jake']),
      );
      final birds = WaypointTypes.grouped('waterfowl');
      expect(
        birds.expand((g) => g.$2).map((t) => t.id),
        containsAll(['duck', 'goose']),
      );
      expect(WaypointTypes.grouped('zzzzqq'), isEmpty);
    });

    test('every pre-onX type id still loads with its own type', () {
      for (final id in kLegacyIds) {
        expect(WaypointTypes.isKnown(id), isTrue, reason: id);
        expect(WaypointTypes.byId(id).id, id);
      }
    });
  });

  group('Poi backward compatibility', () {
    Map<String, dynamic> base() => {
      'id': '1',
      'typeId': 'buck',
      'name': 'Big buck',
      'latitude': 44.6,
      'longitude': -63.5,
      'note': null,
      'timestamp': '2026-12-01T10:00:00.000',
    };

    test('legacy single photoPath reads as a one-photo list', () {
      final p = Poi.fromJson({...base(), 'photoPath': 'a.jpg'});
      expect(p.photoPaths, ['a.jpg']);
      expect(p.photoPath, 'a.jpg');
    });

    test('no photo fields reads as no photos', () {
      final p = Poi.fromJson({...base(), 'photoPath': null});
      expect(p.photoPaths, isEmpty);
      expect(p.photoPath, isNull);
    });

    test('photoPaths wins over photoPath and skips blanks', () {
      final p = Poi.fromJson({
        ...base(),
        'photoPath': 'a.jpg',
        'photoPaths': ['a.jpg', 'b.jpg', '', 3],
      });
      expect(p.photoPaths, ['a.jpg', 'b.jpg']);
    });

    test('missing or invalid color falls back to the default', () {
      final p = Poi.fromJson(base());
      expect(p.colorHex, isNull);
      expect(p.color, WaypointColors.defaultColor);
      final bad = Poi.fromJson({...base(), 'color': 'not-a-colour'});
      expect(bad.colorHex, isNull);
      expect(bad.color, WaypointColors.defaultColor);
    });

    test('toJson round-trips photos and colour and keeps legacy fields', () {
      final p = Poi(
        id: '9',
        typeId: 'turkey_gobbler',
        latitude: 1,
        longitude: 2,
        timestamp: DateTime(2026, 12, 12),
        photoPaths: const ['x.jpg', 'y.jpg'],
        colorHex: '#2962ff',
      );
      final json = p.toJson();
      expect(json['photoPath'], 'x.jpg');
      expect(json['photoPaths'], ['x.jpg', 'y.jpg']);
      expect(json['color'], '#2962FF');
      expect(json['type'], 'custom');
      final back = Poi.fromJson(
        jsonDecode(jsonEncode(json)) as Map<String, dynamic>,
      );
      expect(back.photoPaths, ['x.jpg', 'y.jpg']);
      expect(back.colorHex, '#2962FF');
      expect(back.typeId, 'turkey_gobbler');
      expect(Poi.fromJson(base()).toJson().containsKey('color'), isFalse);
    });

    test('legacy enum type JSON still migrates', () {
      final p = Poi.fromJson({
        'id': '2',
        'type': 'treeStand',
        'latitude': 1.0,
        'longitude': 2.0,
        'timestamp': '2026-01-01T00:00:00.000',
        'photoPath': 'old.jpg',
      });
      expect(p.typeId, 'tree_stand');
      expect(p.photoPaths, ['old.jpg']);
    });

    test('copyWith keeps, replaces and clears photos and colour', () {
      final p = Poi(
        id: '3',
        typeId: 'bear',
        latitude: 0,
        longitude: 0,
        timestamp: DateTime(2026),
        photoPaths: const ['a', 'b'],
        colorHex: '#111111',
      );
      expect(p.copyWith(name: 'n').photoPaths, ['a', 'b']);
      expect(p.copyWith(photoPath: 'z').photoPaths, ['z', 'b']);
      expect(p.copyWith(photoPaths: ['c']).photoPaths, ['c']);
      expect(p.copyWith(clearPhoto: true).photoPaths, isEmpty);
      expect(p.copyWith(name: 'n').colorHex, '#111111');
      expect(p.copyWith(clearColor: true).colorHex, isNull);
    });
  });

  group('WaypointColors and pin ids', () {
    test('hex parse / format', () {
      expect(WaypointColors.toHex(const Color(0xFF2962FF)), '#2962FF');
      expect(WaypointColors.tryParse('#5cf2f2'), const Color(0xFF5CF2F2));
      expect(WaypointColors.tryParse('nope'), isNull);
      expect(WaypointColors.normalize('e64a19'), '#E64A19');
    });

    test('palette has the onX colours and readable glyphs', () {
      final hexes = WaypointColors.palette.map(WaypointColors.toHex).toSet();
      expect(
        hexes,
        containsAll([
          '#E64A19',
          '#2962FF',
          '#5CF2F2',
          '#8BC34A',
          '#111111',
          '#FFFFFF',
          '#7B1FA2',
        ]),
      );
      expect(hexes.length, WaypointColors.palette.length);
      expect(
        WaypointColors.glyphOn(const Color(0xFFFFFFFF)),
        isNot(Colors.white),
      );
      expect(
        WaypointColors.glyphOn(const Color(0xFF5CF2F2)),
        isNot(Colors.white),
      );
      expect(WaypointColors.glyphOn(const Color(0xFF111111)), Colors.white);
      expect(WaypointColors.glyphOn(const Color(0xFF2962FF)), Colors.white);
    });

    test('pin image ids are per type and colour', () {
      expect(WaypointPinRenderer.imageId('buck'), 'wp-buck');
      expect(WaypointPinRenderer.imageId('buck', '#EF6C00'), 'wp-buck');
      expect(WaypointPinRenderer.imageId('buck', '#2962ff'), 'wp-buck-2962FF');
      expect(
        WaypointPinRenderer.imageId('buck', '#FFFFFF'),
        isNot(WaypointPinRenderer.imageId('buck', '#111111')),
      );
      expect(
        WaypointPinRenderer.imageId('doe', '#2962FF'),
        isNot(WaypointPinRenderer.imageId('buck', '#2962FF')),
      );
    });
  });

  group('PoiService multi-photo', () {
    late Directory root;
    late Directory docs;
    late Directory tmp;
    late SavedPhotoStore store;

    setUp(() {
      root = Directory.systemTemp.createTempSync('atlix_mp_');
      docs = Directory('${root.path}/Documents')..createSync(recursive: true);
      tmp = Directory('${root.path}/tmp')..createSync(recursive: true);
      Hive.init(docs.path);
      store = SavedPhotoStore(
        documentsDir: () async => docs,
        tempDir: () async => tmp,
        folder: SavedPhotoStore.waypointFolderName,
        legacy: SavedPhotoStore.waypointLegacyFolders,
      );
    });

    tearDown(() async {
      await Hive.close();
      root.deleteSync(recursive: true);
    });

    String pick(String name) =>
        (File('${tmp.path}/$name')
              ..createSync(recursive: true)
              ..writeAsStringSync(name))
            .path;

    Poi pin() => Poi(
      id: 'p1',
      typeId: 'buck',
      latitude: 1,
      longitude: 2,
      timestamp: DateTime(2026, 12, 12),
    );

    test('add several photos, remove one, delete the rest', () async {
      final svc = PoiService(photos: store);
      await svc.save(pin());
      var p = (await svc.loadAll()).single;
      p = await svc.addPhotos(p, [pick('a.jpg'), pick('b.jpg')]);
      p = await svc.addPhotos(p, [pick('c.jpg')]);
      expect(p.photoPaths.length, 3);
      expect(p.photoPaths.every((f) => File(f).existsSync()), isTrue);

      var loaded = (await svc.loadAll()).single;
      expect(loaded.photoPaths.map((f) => File(f).readAsStringSync()), [
        'a.jpg',
        'b.jpg',
        'c.jpg',
      ]);
      final b = loaded.photoPaths[1];
      loaded = await svc.removePhoto(loaded, b);
      expect(File(b).existsSync(), isFalse);
      expect((await svc.loadAll()).single.photoPaths.length, 2);
      expect((await svc.referencedPhotoNames()).length, 2);

      final remaining = loaded.photoPaths;
      await svc.delete('p1');
      expect(remaining.any((f) => File(f).existsSync()), isFalse);
    });

    test('records keep file names; legacy photoPath still loads', () async {
      final dir = Directory(
        '${docs.path}/${SavedPhotoStore.waypointFolderName}',
      )..createSync(recursive: true);
      File('${dir.path}/old_1.jpg').writeAsStringSync('old');
      final box = await Hive.openBox<String>('poi_pins');
      await box.put(
        'pins',
        jsonEncode([
          {
            'id': 'old',
            'type': 'custom',
            'typeId': 'buck',
            'latitude': 1.0,
            'longitude': 2.0,
            'photoPath': 'old_1.jpg',
            'timestamp': '2026-01-01T00:00:00.000',
          },
        ]),
      );
      final svc = PoiService(photos: store);
      final p = (await svc.loadAll()).single;
      expect(p.photoPaths.length, 1);
      expect(File(p.photoPaths.single).readAsStringSync(), 'old');
      expect(p.colorHex, isNull);

      await svc.updatePhotos(
        p,
        keep: p.photoPaths,
        newSources: [pick('n.jpg')],
      );
      final raw = jsonDecode(box.get('pins')!) as List;
      final stored = (raw.single['photoPaths'] as List).cast<String>();
      expect(stored.length, 2);
      expect(stored.every(SavedPhotoStore.isRelative), isTrue);
      expect(raw.single['photoPath'], stored.first);
    });
  });

  group('WaypointEditorSheet onX upgrade', () {
    void phone(WidgetTester tester) {
      tester.view.physicalSize = const Size(1179, 2556);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
    }

    Widget host({
      required ValueChanged<WaypointEditResult?> onResult,
      WaypointPhotoPicker? picker,
      List<String> initialPhotoPaths = const [],
      String? initialColorHex,
      ValueChanged<Color>? onColorChanged,
    }) {
      return MaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async => onResult(
                  await WaypointEditorSheet.show(
                    context,
                    initialName: 'Stand',
                    initialTypeId: 'location',
                    recentTypeIds: const [
                      'location',
                      'cabin',
                      'photo',
                      'hazard',
                    ],
                    initialPhotoPaths: initialPhotoPaths,
                    initialColorHex: initialColorHex,
                    onColorChanged: onColorChanged,
                    pickPhoto: picker,
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('More shows category headers and filters by search', (
      tester,
    ) async {
      phone(tester);
      await tester.pumpWidget(host(onResult: (_) {}));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('GENERAL'), findsOneWidget);
      expect(find.text('BIG GAME'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Search'),
        'turkey gobbler',
      );
      await tester.pumpAndSettle();
      expect(find.text('BIRDS & WATERFOWL'), findsOneWidget);
      expect(find.text('BIG GAME'), findsNothing);
      expect(find.text('Turkey Gobbler'), findsOneWidget);
      expect(find.text('Turkey Hen'), findsNothing);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });

    testWidgets('colour swatches update the selection and the result', (
      tester,
    ) async {
      phone(tester);
      WaypointEditResult? result;
      final changes = <Color>[];
      await tester.pumpWidget(
        host(onResult: (r) => result = r, onColorChanged: changes.add),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Color'), findsOneWidget);
      final white = find.byKey(const ValueKey('waypoint-color-#FFFFFF'));
      await tester.drag(
        find.byKey(const ValueKey('waypoint-color-#EF6C00')),
        const Offset(-600, 0),
      );
      await tester.pumpAndSettle();
      await tester.tap(white);
      await tester.pumpAndSettle();
      expect(changes.single, const Color(0xFFFFFFFF));
      final check = tester.widget<Icon>(
        find.descendant(of: white, matching: find.byIcon(Icons.check)),
      );
      expect(check.color, isNot(Colors.white));

      await tester.tap(find.text('Save').last);
      await tester.pumpAndSettle();
      expect(result?.colorHex, '#FFFFFF');
    });

    testWidgets('default colour saves no custom colour', (tester) async {
      phone(tester);
      WaypointEditResult? result;
      await tester.pumpWidget(
        host(onResult: (r) => result = r, initialColorHex: '#2962FF'),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('waypoint-color-#EF6C00')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save').last);
      await tester.pumpAndSettle();
      expect(result?.colorHex, isNull);
    });

    testWidgets('add several photos and remove one', (tester) async {
      phone(tester);
      WaypointEditResult? result;
      var n = 0;
      await tester.pumpWidget(
        host(
          onResult: (r) => result = r,
          picker: (_) async => '/tmp/p${n++}.jpg',
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Camera'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('waypoint-photo-strip')),
        findsOneWidget,
      );

      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byKey(const ValueKey('waypoint-photo-add')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Library'));
        await tester.pumpAndSettle();
      }
      expect(find.text('Photos (3)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('waypoint-photo-remove-1')));
      await tester.pumpAndSettle();
      expect(find.text('Photos (2)'), findsOneWidget);

      await tester.tap(find.text('Save').last);
      await tester.pumpAndSettle();
      expect(result?.newPhotoPaths, ['/tmp/p0.jpg', '/tmp/p2.jpg']);
      expect(result?.keptPhotoPaths, isEmpty);
      expect(result?.newPhotoPath, '/tmp/p0.jpg');
    });

    testWidgets('editing keeps existing photos minus the removed one', (
      tester,
    ) async {
      phone(tester);
      WaypointEditResult? result;
      const initial = ['/tmp/a.jpg', '/tmp/b.jpg', '/tmp/c.jpg'];
      await tester.pumpWidget(
        host(onResult: (r) => result = r, initialPhotoPaths: initial),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Photos (3)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('waypoint-photo-remove-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save').last);
      await tester.pumpAndSettle();
      expect(result?.keptPhotoPaths, ['/tmp/b.jpg', '/tmp/c.jpg']);
      expect(result?.newPhotoPaths, isEmpty);
      expect(result!.photosChangedFrom(initial), isTrue);
      expect(result!.removePhoto, isFalse);
    });

    testWidgets('unchanged photos report no change', (tester) async {
      phone(tester);
      WaypointEditResult? result;
      const initial = ['/tmp/a.jpg', '/tmp/b.jpg'];
      await tester.pumpWidget(
        host(onResult: (r) => result = r, initialPhotoPaths: initial),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save').last);
      await tester.pumpAndSettle();
      expect(result!.photosChangedFrom(initial), isFalse);
    });
  });

  group('WaypointDetailSheet photos and colour', () {
    Widget sheet(Poi poi, {void Function(int)? onTapAt}) => MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: WaypointDetailSheet(
          poi: poi,
          timestampLabel: 'Today',
          onEdit: () {},
          onMove: () {},
          onEditNotes: () {},
          onChangePhoto: () {},
          onDirections: () {},
          onShare: (_) {},
          onDelete: () {},
          onPhotoTapAt: onTapAt,
        ),
      ),
    );

    testWidgets('several photos show a strip; tapping opens that photo', (
      tester,
    ) async {
      final taps = <int>[];
      final poi = Poi(
        id: '1',
        typeId: 'turkey_hen',
        latitude: 1,
        longitude: 2,
        timestamp: DateTime(2026),
        photoPaths: const ['/tmp/none1.jpg', '/tmp/none2.jpg'],
        colorHex: '#7B1FA2',
      );
      await tester.pumpWidget(sheet(poi, onTapAt: taps.add));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('poi-photo-strip')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('poi-photo-1')));
      expect(taps, [1]);
      expect(find.text('Add Another Photo'), findsOneWidget);
    });

    testWidgets('header badge uses the waypoint colour', (tester) async {
      final poi = Poi(
        id: '1',
        typeId: 'wolf',
        latitude: 1,
        longitude: 2,
        timestamp: DateTime(2026),
        colorHex: '#2962FF',
      );
      await tester.pumpWidget(sheet(poi));
      await tester.pumpAndSettle();
      final badge = tester
          .widgetList<Container>(find.byType(Container))
          .where(
            (c) =>
                c.decoration is BoxDecoration &&
                (c.decoration as BoxDecoration).color ==
                    const Color(0xFF2962FF),
          );
      expect(badge, isNotEmpty);
      expect(find.text('Add Photo'), findsOneWidget);
    });
  });
}
