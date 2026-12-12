import 'dart:io';

import 'package:atlix/models/poi.dart';
import 'package:atlix/models/trip.dart';
import 'package:atlix/services/measure_controller.dart';
import 'package:atlix/services/poi_move_controller.dart';
import 'package:atlix/services/poi_service.dart';
import 'package:atlix/services/trip_service.dart';
import 'package:atlix/widgets/trip/route_builder_panel.dart';
import 'package:atlix/widgets/waypoint_move_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

Poi _pin(
  String id, {
  double lat = 44.65,
  double lon = -63.57,
  String? name,
  String? note = 'Good spot',
  String? hikeId = 'h1',
}) => Poi(
  id: id,
  typeId: 'camp',
  name: name ?? 'Pin $id',
  latitude: lat,
  longitude: lon,
  timestamp: DateTime(2026, 12, 1, 9, 30),
  note: note,
  hikeId: hikeId,
);

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  group('Poi.movedTo', () {
    test('changes only the position', () {
      final p = _pin('a');
      final m = p.movedTo(50.1, -122.9);
      expect(m.latitude, 50.1);
      expect(m.longitude, -122.9);
      expect(m.id, p.id);
      expect(m.typeId, p.typeId);
      expect(m.name, p.name);
      expect(m.note, p.note);
      expect(m.hikeId, p.hikeId);
      expect(m.timestamp, p.timestamp);
      expect(m.photoPath, p.photoPath);
      // The original is untouched.
      expect(p.latitude, 44.65);
    });

    test('copyWith keeps the position when none is given', () {
      final p = _pin('a');
      final c = p.copyWith(name: 'Renamed');
      expect(c.latitude, p.latitude);
      expect(c.longitude, p.longitude);
      expect(c.name, 'Renamed');
    });
  });

  group('PoiService.moveTo', () {
    late Directory dir;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('atlix_wp_move_');
      Hive.init(dir.path);
    });

    tearDown(() async {
      await Hive.close();
      dir.deleteSync(recursive: true);
    });

    test('saves the new position and keeps every other field', () async {
      final service = PoiService();
      await service.save(_pin('a'));
      await service.save(_pin('b', lat: 10, lon: 20));

      final moved = await service.moveTo('a', 50.06, -123.12);
      expect(moved, isNotNull);
      expect(moved!.latitude, 50.06);
      expect(moved.longitude, -123.12);

      final all = await service.loadAll();
      expect(all.length, 2);
      final a = all.firstWhere((p) => p.id == 'a');
      expect(a.latitude, 50.06);
      expect(a.longitude, -123.12);
      expect(a.name, 'Pin a');
      expect(a.typeId, 'camp');
      expect(a.note, 'Good spot');
      expect(a.hikeId, 'h1');
      expect(a.timestamp, DateTime(2026, 12, 1, 9, 30));
      // The other pin did not move.
      final b = all.firstWhere((p) => p.id == 'b');
      expect((b.latitude, b.longitude), (10, 20));
    });

    test('unknown id changes nothing and returns null', () async {
      final service = PoiService();
      await service.save(_pin('a'));
      expect(await service.moveTo('nope', 1, 2), isNull);
      final a = (await service.loadAll()).single;
      expect((a.latitude, a.longitude), (44.65, -63.57));
    });

    test('a moved pin stays linked to its trips', () async {
      final trips = TripService();
      final trip = Trip(
        id: 't1',
        name: 'Elk camp',
        startDate: DateTime(2026, 9),
      );
      await trips.save(trip);
      final service = PoiService();
      await service.save(_pin('a'));
      await trips.setWaypointTrips('a', {'t1'});

      await service.moveTo('a', 50.0, -123.0);

      expect(await trips.tripsForWaypoint('a'), {'t1'});
      expect((await trips.load('t1'))!.waypointIds, ['a']);
    });
  });

  group('PoiMoveController', () {
    test('is idle until a pin begins moving', () {
      final c = PoiMoveController();
      expect(c.active, isFalse);
      expect(c.hasMoved, isFalse);
      c.moveTo(1, 2); // ignored when idle
      expect(c.latitude, 0);
      c.dispose();
    });

    test('tracks taps and drags, reset and end', () {
      final c = PoiMoveController();
      var notified = 0;
      c.addListener(() => notified++);
      final p = _pin('a', name: 'Camp');
      c.begin(p);
      expect(c.active, isTrue);
      expect(c.name, 'Camp');
      expect((c.latitude, c.longitude), (44.65, -63.57));
      expect(c.hasMoved, isFalse);

      // A few centimeters is not a move.
      c.moveTo(44.65 + 1e-7, -63.57);
      expect(c.hasMoved, isFalse);

      c.moveTo(44.651, -63.571);
      expect(c.hasMoved, isTrue);
      expect(c.movedMeters, greaterThan(100));
      expect(c.poi, p, reason: 'the saved pin is kept for Cancel');

      c.reset();
      expect(c.hasMoved, isFalse);
      expect((c.latitude, c.longitude), (44.65, -63.57));

      c.moveTo(45, -64);
      c.end();
      expect(c.active, isFalse);
      expect(notified, greaterThanOrEqualTo(5));
      c.dispose();
    });
  });

  group('Move waypoint banner', () {
    testWidgets('shows the name and instructions; Save needs a move', (
      tester,
    ) async {
      final c = PoiMoveController()..begin(_pin('a', name: 'Elk stand'));
      var saved = 0, cancelled = 0;
      await tester.pumpWidget(
        _wrap(
          WaypointMoveBanner(
            controller: c,
            onSave: () => saved++,
            onCancel: () => cancelled++,
          ),
        ),
      );
      expect(find.text('Move "Elk stand"'), findsOneWidget);
      expect(find.text(WaypointMoveBanner.hint), findsOneWidget);

      // Not moved yet: Save is disabled.
      await tester.tap(find.byKey(const ValueKey('move-save')));
      expect(saved, 0);

      c.moveTo(44.66, -63.58);
      await tester.pump();
      expect(find.textContaining('44.66000, -63.58000'), findsOneWidget);
      expect(find.textContaining('moved'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('move-save')));
      expect(saved, 1);

      await tester.tap(find.byKey(const ValueKey('move-cancel')));
      expect(cancelled, 1);
      c.dispose();
    });

    testWidgets('renders nothing once move mode ends', (tester) async {
      final c = PoiMoveController()..begin(_pin('a'));
      await tester.pumpWidget(
        _wrap(
          WaypointMoveBanner(controller: c, onSave: () {}, onCancel: () {}),
        ),
      );
      expect(find.byKey(const ValueKey('move-banner')), findsOneWidget);
      c.end();
      await tester.pump();
      expect(find.byKey(const ValueKey('move-banner')), findsNothing);
      c.dispose();
    });
  });

  group('Move flow: pick a spot, then Save or Cancel', () {
    late Directory dir;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('atlix_wp_flow_');
      Hive.init(dir.path);
    });

    tearDown(() async {
      await Hive.close();
      dir.deleteSync(recursive: true);
    });

    /// The same wiring the map screen uses: taps / drags feed the controller,
    /// Save stores the position, Cancel stores nothing.
    Future<void> pump(
      WidgetTester tester,
      PoiMoveController c,
      PoiService service,
      void Function(Poi? moved) onDone,
    ) async {
      await tester.pumpWidget(
        _wrap(
          WaypointMoveBanner(
            controller: c,
            onSave: () async {
              final original = c.poi!;
              final moved = await service.moveTo(
                original.id,
                c.latitude,
                c.longitude,
              );
              c.end();
              onDone(moved);
            },
            onCancel: () {
              c.end();
              onDone(null);
            },
          ),
        ),
      );
    }

    testWidgets('Save keeps the new location', (tester) async {
      final service = PoiService();
      final c = PoiMoveController();
      Poi? result;
      await tester.runAsync(() => service.save(_pin('a')));
      c.begin(_pin('a'));
      await pump(tester, c, service, (m) => result = m);

      c.moveTo(50.06, -123.12); // tap / drag on the map
      await tester.pump();
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('move-save')));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump();

      expect(result, isNotNull);
      expect(c.active, isFalse);
      final stored = (await tester.runAsync(() => service.loadAll()))!.single;
      expect((stored.latitude, stored.longitude), (50.06, -123.12));
      expect(stored.name, 'Pin a');
      expect(stored.note, 'Good spot');
    });

    testWidgets('Cancel keeps the original location', (tester) async {
      final service = PoiService();
      final c = PoiMoveController();
      var cancelled = false;
      await tester.runAsync(() => service.save(_pin('a')));
      c.begin(_pin('a'));
      await pump(tester, c, service, (m) => cancelled = m == null);

      c.moveTo(50.06, -123.12);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('move-cancel')));
      await tester.pump();

      expect(cancelled, isTrue);
      expect(c.active, isFalse);
      final stored = (await tester.runAsync(() => service.loadAll()))!.single;
      expect((stored.latitude, stored.longitude), (44.65, -63.57));
    });

    testWidgets('Reset then Save is blocked (back at the start)', (
      tester,
    ) async {
      final service = PoiService();
      final c = PoiMoveController();
      var saves = 0;
      await tester.runAsync(() => service.save(_pin('a')));
      c.begin(_pin('a'));
      await pump(tester, c, service, (_) => saves++);
      c.moveTo(50, -123);
      c.reset();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('move-save')));
      await tester.pump();
      expect(saves, 0);
    });
  });

  group(
    'Map wiring (MapScreen needs a live Mapbox view, so check sources)',
    () {
      final detail = File('lib/screens/map/_poi.dart').readAsStringSync();
      final detailSheet = File(
        'lib/screens/map/waypoint_detail_sheet.dart',
      ).readAsStringSync();
      final move = File('lib/screens/map/_poi_move.dart').readAsStringSync();
      final screen = File('lib/screens/map/map_screen.dart').readAsStringSync();
      final tools = File(
        'lib/screens/map/_hiker_tools.dart',
      ).readAsStringSync();

      test('the waypoint sheet offers Move Waypoint', () {
        expect(detailSheet, contains("label: 'Move Waypoint'"));
        expect(detailSheet, contains('onTap: onMove'));
        expect(detail, contains('onMove: () {'));
        expect(detail, contains('_startPoiMove(poi)'));
      });

      test('taps and long-presses place the pin while moving', () {
        expect(
          RegExp(
            r'if \(_poiMove\.active\) \{\s*_placePoiMove',
          ).allMatches(screen),
          hasLength(2),
        );
      });

      test(
        'only the pin being moved is draggable; confirmation is a toast',
        () {
          expect(move, contains('pin.isDraggable = true'));
          expect(move, contains('pin.isDraggable = false'));
          expect(move, contains("AppNotification.success(context, 'Moved"));
          expect(move, isNot(contains('SnackBar')));
          expect(detail, isNot(contains('isDraggable: true')));
        },
      );

      test('only the selected route point is draggable', () {
        expect(tools, contains('isDraggable: planning && i == selected'));
        expect(tools, contains('dragEvents(onEnd: _onRouteDotDragEnd)'));
      });
    },
  );

  group('Route point repositioning', () {
    MeasureController make({Map<String, double>? elev}) => MeasureController(
      elevationLookup: (lat, lon) async => elev?['$lat,$lon'] ?? 100,
    );

    test('moving a vertex recalculates distance and elevation', () async {
      final elev = {'0.0,0.0': 100.0, '0.0,0.01': 150.0, '0.0,0.02': 120.0};
      final c = make(elev: elev)..start(mode: MeasureMode.plan);
      c.addPoint(0.0, 0.0);
      c.addPoint(0.0, 0.01);
      c.addPoint(0.0, 0.02);
      await Future<void>.delayed(Duration.zero);
      final before = c.totalMeters;
      expect(c.elevationChange!.gainMeters, 50);
      expect(c.elevationChange!.lossMeters, 30);

      // Drag the middle point north: both segments get longer.
      elev['0.01,0.01'] = 200;
      c.select(1);
      expect(c.selectedIndex, 1);
      c.movePoint(1, 0.01, 0.01);
      expect(c.selectedIndex, isNull);
      expect(c.points.length, 3);
      expect(c.points[1].lat, 0.01);
      expect(c.totalMeters, greaterThan(before));
      await Future<void>.delayed(Duration.zero);
      expect(c.elevations[1], 200);
      expect(c.elevationChange!.gainMeters, 100);
      expect(c.elevationChange!.lossMeters, 80);
      c.dispose();
    });

    test('moving the end point updates the route that gets saved', () async {
      final c = make()..start(mode: MeasureMode.plan);
      c.addPoint(0.0, 0.0);
      c.addPoint(0.0, 0.01);
      c.movePoint(1, 0.0, 0.03);
      await Future<void>.delayed(Duration.zero);
      final route = c.toGpxRoute(
        id: 'r',
        name: 'R',
        now: DateTime(2026, 12, 11),
      );
      expect(route.segments.single.last.lon, 0.03);
      expect(route.segments.single.length, 2);
      c.dispose();
    });

    test('an out-of-range index is ignored', () {
      final c = make()..start(mode: MeasureMode.plan);
      c.addPoint(0.0, 0.0);
      c.movePoint(5, 1, 1);
      c.movePoint(-1, 1, 1);
      expect(c.points.single.lat, 0.0);
      c.dispose();
    });

    testWidgets('panel tells the user a selected point can be dragged', (
      tester,
    ) async {
      final c = make()..start(mode: MeasureMode.plan);
      c.addPoint(0.0, 0.0);
      c.addPoint(0.0, 0.01);
      await tester.pumpWidget(
        _wrap(RouteBuilderPanel(controller: c, onSave: () {}, onClose: () {})),
      );
      c.select(1);
      await tester.pump();
      expect(
        find.text('Point 2 selected · drag it or tap the map to move it'),
        findsOneWidget,
      );
      c.dispose();
    });
  });
}
