import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/blocs/gpx_route_cubit.dart';
import 'package:atlix/models/gpx_route.dart';
import 'package:atlix/services/gpx/gpx_route_service.dart';
import 'package:atlix/services/gpx/gpx_writer.dart';
import 'package:atlix/services/gpx/route_edit_controller.dart';
import 'package:atlix/services/gpx/route_edit_geometry.dart';
import 'package:atlix/services/gpx/route_math.dart';
import 'package:atlix/widgets/gpx/active_route_card.dart';
import 'package:atlix/widgets/gpx/route_edit_banner.dart';

GpxRoute _route({List<List<GpxPoint>>? segments}) => GpxRoute(
  id: 'r1',
  name: 'Cranberry Lake Loop',
  importedAt: DateTime(2026),
  segments:
      segments ??
      const [
        [
          GpxPoint(lat: 45.0, lon: -63.0, elevationMeters: 100),
          GpxPoint(lat: 45.01, lon: -63.0, elevationMeters: 200),
          GpxPoint(lat: 45.01, lon: -62.99, elevationMeters: 150),
        ],
      ],
);

/// Flat projection: 1 degree = 1000 px, north up.
FlatPoint _px(GpxPoint p) => (x: (p.lon + 63.0) * 1000, y: (45.01 - p.lat) * 1000);

void main() {
  group('splitLeg', () {
    test('inserts C between A and B, turning A-B into A-C-B', () {
      final r = _route();
      final out = RouteEditGeometry.splitLeg(
        r,
        const RouteLeg(0, 0),
        lat: 45.005,
        lon: -62.998,
      );
      final seg = out.segments.single;
      expect(seg.length, 4);
      expect(seg[0], r.segments[0][0]);
      expect(seg[1].lat, 45.005);
      expect(seg[1].lon, -62.998);
      expect(seg[2], r.segments[0][1]);
      expect(seg[3], r.segments[0][2]);
      // Original untouched.
      expect(r.segments.single.length, 3);
      expect(out.id, r.id);
      expect(out.name, r.name);
    });

    test('interpolates elevation by distance A-C-B', () {
      final r = _route();
      // Midway between A (100 m) and B (200 m), on the line.
      final out = RouteEditGeometry.splitLeg(
        r,
        const RouteLeg(0, 0),
        lat: 45.005,
        lon: -63.0,
      );
      expect(out.segments[0][1].elevationMeters, closeTo(150, 0.5));
    });

    test('elevation falls back to the known end, or stays null', () {
      final one = _route(
        segments: const [
          [
            GpxPoint(lat: 45, lon: -63, elevationMeters: 80),
            GpxPoint(lat: 45.01, lon: -63),
          ],
        ],
      );
      expect(
        RouteEditGeometry.splitLeg(
          one,
          const RouteLeg(0, 0),
          lat: 45.005,
          lon: -63,
        ).segments[0][1].elevationMeters,
        80,
      );
      final none = _route(
        segments: const [
          [GpxPoint(lat: 45, lon: -63), GpxPoint(lat: 45.01, lon: -63)],
        ],
      );
      expect(
        RouteEditGeometry.splitLeg(
          none,
          const RouteLeg(0, 0),
          lat: 45.005,
          lon: -63,
        ).segments[0][1].elevationMeters,
        isNull,
      );
    });

    test('splits only within the chosen segment of a multi-segment route', () {
      final r = _route(
        segments: const [
          [GpxPoint(lat: 45, lon: -63), GpxPoint(lat: 45.01, lon: -63)],
          [GpxPoint(lat: 45.02, lon: -63), GpxPoint(lat: 45.03, lon: -63)],
        ],
      );
      final out = RouteEditGeometry.splitLeg(
        r,
        const RouteLeg(1, 0),
        lat: 45.025,
        lon: -62.999,
      );
      expect(out.segments[0].length, 2);
      expect(out.segments[1].length, 3);
      expect(out.segments[1][1].lat, 45.025);
    });

    test('invalid leg leaves the route unchanged', () {
      final r = _route();
      expect(
        identical(
          RouteEditGeometry.splitLeg(r, const RouteLeg(0, 2), lat: 0, lon: 0),
          r,
        ),
        isTrue,
      );
      expect(
        identical(
          RouteEditGeometry.splitLeg(r, const RouteLeg(3, 0), lat: 0, lon: 0),
          r,
        ),
        isTrue,
      );
    });

    test('stats and GPX export use the edited geometry', () {
      final r = _route();
      final before = RouteProfile.fromRoute(r).totalDistanceMeters;
      // Detour well off the line makes the route longer.
      final out = RouteEditGeometry.splitLeg(
        r,
        const RouteLeg(0, 0),
        lat: 45.005,
        lon: -62.99,
      );
      final after = RouteProfile.fromRoute(out).totalDistanceMeters;
      expect(after, greaterThan(before + 500));
      final gpx = GpxWriter.route(out);
      expect('<trkpt'.allMatches(gpx).length + '<rtept'.allMatches(gpx).length, 4);
    });
  });

  group('nearestLeg', () {
    test('picks the nearest leg within the tolerance', () {
      final r = _route();
      // Leg 0 runs from (0,10) to (0,0); leg 1 from (0,0) to (10,0).
      final hit = RouteEditGeometry.nearestLeg(r, (x: 3, y: 2), _px);
      expect(hit?.leg, const RouteLeg(0, 1));
      expect(hit!.distance, closeTo(2, 1e-9));
      expect(hit.t, closeTo(0.3, 1e-9));
      final hit0 = RouteEditGeometry.nearestLeg(r, (x: -4, y: 6), _px);
      expect(hit0?.leg, const RouteLeg(0, 0));
    });

    test('returns null outside the tolerance', () {
      final r = _route();
      // (30, 5) is about 20.6 px from B (10, 0): inside the 24 px tolerance.
      // (60, 5) is about 50.2 px from B, well outside it.
      expect(RouteEditGeometry.nearestLeg(r, (x: 60, y: 5), _px), isNull);
      expect(
        RouteEditGeometry.nearestLeg(r, (x: 20, y: 5), _px, tolerance: 22),
        isNotNull,
      );
    });

    test('never picks the gap between two segments', () {
      final r = _route(
        segments: const [
          [GpxPoint(lat: 45.0, lon: -63.0), GpxPoint(lat: 45.0, lon: -62.99)],
          [GpxPoint(lat: 45.0, lon: -62.97), GpxPoint(lat: 45.0, lon: -62.96)],
        ],
      );
      // Middle of the gap, 10 px from each segment end... gap is 20 px wide.
      final hit = RouteEditGeometry.nearestLeg(
        r,
        (x: 20, y: 10),
        _px,
        tolerance: 8,
      );
      expect(hit, isNull);
    });

    test('dense tracks: finds the right leg among thousands', () {
      final pts = [
        for (var i = 0; i < 5000; i++)
          GpxPoint(lat: 45.0 + i * 0.00001, lon: -63.0 + (i % 2) * 0.00001),
      ];
      final r = _route(segments: [pts]);
      final a = _px(pts[3210]), b = _px(pts[3211]);
      final mid = (x: (a.x + b.x) / 2 + 3, y: (a.y + b.y) / 2);
      final hit = RouteEditGeometry.nearestLeg(r, mid, _px, tolerance: 6);
      expect(hit?.leg, const RouteLeg(0, 3210));
    });

    test('distance past an endpoint is measured to the endpoint', () {
      final (d, t) = RouteEditGeometry.distanceToLeg(
        (x: -3, y: 4),
        (x: 0, y: 0),
        (x: 10, y: 0),
      );
      expect(d, closeTo(5, 1e-9));
      expect(t, 0);
    });
  });

  group('thinnedVertices', () {
    test('keeps ends and forced vertices, drops crowded ones', () {
      final seg = [
        for (var i = 0; i < 11; i++) GpxPoint(lat: 45.0, lon: -63.0 + i * 0.002),
      ];
      // 2 px apart.
      final kept = RouteEditGeometry.thinnedVertices(
        seg,
        _px,
        minSpacing: 5,
        keep: {7},
      );
      expect(kept.first, 0);
      expect(kept.last, 10);
      expect(kept, contains(7));
      expect(kept.length, lessThan(seg.length));
    });

    test('zoomed in, every vertex is kept', () {
      final seg = [
        for (var i = 0; i < 6; i++) GpxPoint(lat: 45.0, lon: -63.0 + i * 0.05),
      ];
      expect(RouteEditGeometry.thinnedVertices(seg, _px), [0, 1, 2, 3, 4, 5]);
    });
  });

  group('RouteEditController', () {
    test('start, select, place, repeat', () {
      final c = RouteEditController();
      final r = _route();
      c.start(r);
      expect(c.active, isTrue);
      expect(c.step, RouteEditStep.pickSegment);
      expect(c.instruction, 'Tap a segment to split it');
      expect(c.selectLeg(const RouteLeg(0, 1)), isTrue);
      expect(c.step, RouteEditStep.placePoint);
      expect(c.instruction, 'Tap the map to place the new point');
      expect(c.placePoint(45.012, -62.995), isTrue);
      expect(c.draft!.segments.single.length, 4);
      expect(c.step, RouteEditStep.pickSegment);
      expect(c.splits, 1);
      expect(c.canUndo, isTrue);
      // Repeat: the new leg C-B is index 2 now.
      c.selectLeg(const RouteLeg(0, 2));
      c.placePoint(45.011, -62.992);
      expect(c.draft!.segments.single.length, 5);
      expect(c.splits, 2);
    });

    test('starting from a tapped segment selects it', () {
      final c = RouteEditController()..start(_route(), segment: const RouteLeg(0, 1));
      expect(c.step, RouteEditStep.placePoint);
      expect(c.selected, const RouteLeg(0, 1));
    });

    test('placing without a selected segment does nothing', () {
      final c = RouteEditController()..start(_route());
      expect(c.placePoint(45, -63), isFalse);
      expect(c.splits, 0);
    });

    test('undo reverts the last split only', () {
      final c = RouteEditController()..start(_route());
      c.selectLeg(const RouteLeg(0, 0));
      c.placePoint(45.005, -62.999);
      c.selectLeg(const RouteLeg(0, 0));
      c.placePoint(45.002, -62.999);
      expect(c.draft!.segments.single.length, 5);
      expect(c.undo(), isTrue);
      expect(c.draft!.segments.single.length, 4);
      expect(c.splits, 1);
      expect(c.undo(), isTrue);
      expect(c.draft!.segments.single.length, 3);
      expect(c.undo(), isFalse);
      expect(c.hasChanges, isFalse);
    });

    test('cancel discards, save returns the draft only when changed', () {
      final c = RouteEditController()..start(_route());
      expect(c.takeSave(), isNull);
      expect(c.active, isFalse);

      c.start(_route());
      c.selectLeg(const RouteLeg(0, 0));
      c.placePoint(45.005, -62.999);
      c.cancel();
      expect(c.active, isFalse);
      expect(c.draft, isNull);

      c.start(_route());
      c.selectLeg(const RouteLeg(0, 0));
      c.placePoint(45.005, -62.999);
      final saved = c.takeSave();
      expect(saved!.segments.single.length, 4);
      expect(c.active, isFalse);
    });

    test('other segment clears the selection', () {
      final c = RouteEditController()..start(_route(), segment: const RouteLeg(0, 0));
      c.clearSelection();
      expect(c.step, RouteEditStep.pickSegment);
      expect(c.selected, isNull);
    });
  });

  group('cubit', () {
    test('updateGeometry saves the edited points under the same id', () async {
      final service = _MemoryRouteService();
      final cubit = GpxRouteCubit(service: service);
      final r = _route();
      await cubit.saveRoute(r);
      final edited = RouteEditGeometry.splitLeg(
        r,
        const RouteLeg(0, 0),
        lat: 45.005,
        lon: -62.999,
      );
      final rev = cubit.state.geometryRev;
      await cubit.updateGeometry(edited);
      expect(cubit.state.geometryRev, rev + 1);
      expect(cubit.state.activeRoute!.segments.single.length, 4);
      expect(cubit.state.activeRoute!.name, r.name);
      final stored = await service.loadAll();
      expect(stored.single.segments.single.length, 4);
      await cubit.close();
    });

    test('requestEdit activates the route and bumps editSeq', () async {
      final cubit = GpxRouteCubit(service: _MemoryRouteService());
      await cubit.saveRoute(_route(), activate: false);
      await cubit.requestEdit('r1');
      expect(cubit.state.activeRouteId, 'r1');
      expect(cubit.state.visible, isTrue);
      expect(cubit.state.editSeq, 1);
      expect(cubit.state.editRouteId, 'r1');
      await cubit.requestEdit('missing');
      expect(cubit.state.editSeq, 1);
      await cubit.close();
    });
  });

  group('widgets', () {
    testWidgets('route card shows an edit pencil that starts editing', (
      tester,
    ) async {
      var edits = 0;
      for (final width in [320.0, 375.0, 390.0, 430.0]) {
        tester.view.physicalSize = Size(width, 700);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: SizedBox(
                  width: width - 128,
                  child: ActiveRouteCard(
                    route: _route(),
                    visible: true,
                    position: () => null,
                    onVisibleChanged: (_) {},
                    onClose: () {},
                    onDownload: () {},
                    onFollow: () {},
                    onEdit: () => edits++,
                  ),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull, reason: 'width $width');
        final edit = find.byKey(const ValueKey('route-card-edit'));
        final followFinder = find.byKey(const ValueKey('route-card-follow'));
        final eyeFinder = find.byTooltip('Hide route');
        final closeFinder = find.byTooltip('Clear route');
        var card = tester.getRect(find.byType(ActiveRouteCard));
        expect(card.height, lessThanOrEqualTo(50));
        // Follow, the eye and the X always stay in the header.
        expect(followFinder, findsOneWidget);
        expect(eyeFinder, findsOneWidget);
        expect(closeFinder, findsOneWidget);
        expect(
          tester.getRect(closeFinder).right,
          lessThanOrEqualTo(card.right + 0.5),
        );
        if (edit.evaluate().isEmpty) {
          // Too narrow for the pencil in the header: it is in the expanded
          // card body instead.
          expect(width, lessThanOrEqualTo(375), reason: 'width $width');
          await tester.tap(find.text('Cranberry Lake Loop'));
          await tester.pump();
          expect(tester.takeException(), isNull, reason: 'width $width');
          expect(edit, findsOneWidget);
          final e = tester.getRect(edit);
          expect(e.height, greaterThanOrEqualTo(44));
          expect(e.width, greaterThanOrEqualTo(44));
          card = tester.getRect(find.byType(ActiveRouteCard));
          expect(e.top, greaterThanOrEqualTo(tester.getRect(eyeFinder).bottom - 0.5));
          expect(e.right, lessThanOrEqualTo(card.right + 0.5));
        } else {
          final follow = tester.getRect(followFinder);
          final e = tester.getRect(edit);
          final eye = tester.getRect(eyeFinder);
          expect(follow.right, lessThanOrEqualTo(e.left + 0.5));
          expect(e.right, lessThanOrEqualTo(eye.left + 0.5));
          expect(e.height, greaterThanOrEqualTo(44));
          expect(e.width, greaterThanOrEqualTo(44));
          expect(eye.width, greaterThanOrEqualTo(44));
        }
        await tester.tap(edit);
        await tester.pump();
        // Fresh card state for the next width.
        await tester.pumpWidget(const SizedBox());
      }
      expect(edits, 4);
    });

    testWidgets('edit banner shows the step instruction and actions', (
      tester,
    ) async {
      final c = RouteEditController()..start(_route());
      var saved = 0, cancelled = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RouteEditBanner(
              controller: c,
              onSave: () => saved++,
              onCancel: () => cancelled++,
            ),
          ),
        ),
      );
      expect(find.text('Tap a segment to split it'), findsOneWidget);
      expect(find.text(RouteEditController.hint), findsOneWidget);
      c.selectLeg(const RouteLeg(0, 0));
      await tester.pump();
      expect(find.text('Tap the map to place the new point'), findsOneWidget);
      c.placePoint(45.005, -62.999);
      await tester.pump();
      expect(
        find.text('Point added. Tap another segment to split it, or Save'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('route-edit-undo')));
      await tester.pump();
      expect(c.splits, 0);
      await tester.tap(find.byKey(const ValueKey('route-edit-save')));
      await tester.tap(find.byKey(const ValueKey('route-edit-cancel')));
      expect(saved, 1);
      expect(cancelled, 1);
    });

    testWidgets('split sheet offers Split segment', (tester) async {
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () async {
                  result = await showSplitSegmentSheet(ctx, 'Cranberry');
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Split segment'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('route-split-segment')));
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });
  });
}

class _MemoryRouteService extends GpxRouteService {
  final Map<String, GpxRoute> _routes = {};
  String? _active;

  @override
  Future<List<GpxRoute>> loadAll() async => _routes.values.toList();

  @override
  Future<void> save(GpxRoute route) async => _routes[route.id] = route;

  @override
  Future<void> delete(String id) async => _routes.remove(id);

  @override
  Future<String?> loadActiveId() async => _active;

  @override
  Future<void> saveActiveId(String? id) async => _active = id;
}
