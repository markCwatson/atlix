import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:atlix/blocs/gpx_route_cubit.dart';
import 'package:atlix/blocs/trip_session_cubit.dart';
import 'package:atlix/models/gpx_route.dart';
import 'package:atlix/screens/gpx_routes_screen.dart';
import 'package:atlix/services/gpx/gpx_route_service.dart';
import 'package:atlix/services/gpx/route_fit.dart';
import 'package:atlix/services/trip_service.dart';
import 'package:atlix/widgets/gpx/active_route_card.dart';
import 'package:atlix/widgets/gpx/elevation_profile_chart.dart';

final _route = GpxRoute(
  id: 'r1',
  name: 'Cranberry Lake Loop 1',
  importedAt: DateTime(2026),
  segments: const [
    [
      GpxPoint(lat: 45.0, lon: -63.0, elevationMeters: 100),
      GpxPoint(lat: 45.01, lon: -63.0, elevationMeters: 128),
      GpxPoint(lat: 45.02, lon: -63.01, elevationMeters: 90),
    ],
  ],
);

/// Hosts [child] at the width the map gives the route card on a phone
/// [screenWidth] wide (the card sits between the toolbars, 64 pt each side).
Widget _host(Widget child, {double screenWidth = 390}) => MaterialApp(
  theme: ThemeData.dark(),
  home: Scaffold(
    body: Align(
      alignment: Alignment.bottomCenter,
      child: SizedBox(width: screenWidth - 128, child: child),
    ),
  ),
);

void main() {
  group('route card Follow route', () {
    testWidgets('shows in the collapsed and expanded card', (tester) async {
      var follows = 0;
      await tester.pumpWidget(
        _host(
          ActiveRouteCard(
            route: _route,
            visible: true,
            position: () => null,
            onVisibleChanged: (_) {},
            onClose: () {},
            onDownload: () {},
            onFollow: () => follows++,
          ),
        ),
      );
      final button = find.byKey(const ValueKey('route-card-follow'));
      expect(find.byType(ElevationProfileChart), findsNothing); // collapsed
      expect(button, findsOneWidget);
      expect(find.text('Follow'), findsOneWidget);
      expect(find.text('Follow route'), findsNothing);

      await tester.tap(find.text(_route.name));
      await tester.pump();
      expect(find.byType(ElevationProfileChart), findsOneWidget); // expanded
      expect(button, findsOneWidget);
      expect(find.text('Download offline map along route'), findsOneWidget);

      await tester.tap(button);
      await tester.pump();
      expect(follows, 1);
      // Tapping Follow must not collapse the card.
      expect(find.byType(ElevationProfileChart), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('tapping Follow in the collapsed card does not expand it', (
      tester,
    ) async {
      var follows = 0;
      await tester.pumpWidget(
        _host(
          ActiveRouteCard(
            route: _route,
            visible: true,
            position: () => null,
            onVisibleChanged: (_) {},
            onClose: () {},
            onDownload: () {},
            onFollow: () => follows++,
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('route-card-follow')));
      await tester.pump();
      expect(follows, 1);
      expect(find.byType(ElevationProfileChart), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('already following shows Following and stops instead', (
      tester,
    ) async {
      var follows = 0, stops = 0;
      await tester.pumpWidget(
        _host(
          ActiveRouteCard(
            route: _route,
            visible: true,
            position: () => null,
            onVisibleChanged: (_) {},
            onClose: () {},
            onDownload: () {},
            onFollow: () => follows++,
            following: true,
            onStopFollowing: () => stops++,
          ),
        ),
      );
      expect(find.text('Follow'), findsNothing);
      expect(find.text('Stop'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('route-card-follow')));
      expect(stops, 1);
      expect(follows, 0);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('no Follow action when following is unavailable', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          ActiveRouteCard(
            route: _route,
            visible: true,
            position: () => null,
            onVisibleChanged: (_) {},
            onClose: () {},
            onDownload: () {},
          ),
        ),
      );
      expect(find.byKey(const ValueKey('route-card-follow')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    for (final width in [320.0, 375.0, 430.0]) {
      testWidgets('fits a ${width.toInt()} pt wide phone, 44 pt target', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 700);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          _host(
            ActiveRouteCard(
              route: _route,
              visible: true,
              position: () => null,
              onVisibleChanged: (_) {},
              onClose: () {},
              onDownload: () {},
              onFollow: () {},
            ),
            screenWidth: width,
          ),
        );
        expect(tester.takeException(), isNull);
        final button = find.byKey(const ValueKey('route-card-follow'));
        // Tap target is at least 44 pt; the visible pill is 32 pt tall.
        final size = tester.getSize(button);
        expect(size.height, greaterThanOrEqualTo(44));
        expect(size.width, greaterThanOrEqualTo(44));
        final pill = find.descendant(
          of: button,
          matching: find.byType(Container),
        );
        expect(tester.getSize(pill.first).height, 32);
        final card = tester.getRect(find.byType(ActiveRouteCard));
        final b = tester.getRect(button);
        expect(b.left, greaterThanOrEqualTo(card.left));
        expect(b.right, lessThanOrEqualTo(card.right));
        // The pill sits in the header row, left of the eye and close icons.
        final eye = tester.getRect(find.byTooltip('Hide route'));
        expect(b.right, lessThanOrEqualTo(eye.left + 0.5));
        expect((b.center.dy - eye.center.dy).abs(), lessThan(1));
        // Collapsed card is a single row again.
        expect(card.height, lessThanOrEqualTo(50));
        // The name stays readable.
        final name = tester.getRect(find.text(_route.name));
        expect(name.width, greaterThan(0));
        if (width <= 375) {
          // Narrow phones drop the header distance to keep the name.
          expect(find.text('1.5 mi'), findsNothing);
        }

        await tester.tap(find.text(_route.name));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('wide card keeps the header distance', (tester) async {
      await tester.pumpWidget(
        _host(
          ActiveRouteCard(
            route: _route,
            visible: true,
            position: () => null,
            onVisibleChanged: (_) {},
            onClose: () {},
            onDownload: () {},
            onFollow: () {},
          ),
          screenWidth: 800,
        ),
      );
      expect(find.text('1.5 mi'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('collapsed card is the original single-row height', (
      tester,
    ) async {
      Widget card({VoidCallback? onFollow}) => _host(
        ActiveRouteCard(
          route: _route,
          visible: true,
          position: () => null,
          onVisibleChanged: (_) {},
          onClose: () {},
          onDownload: () {},
          onFollow: onFollow,
        ),
      );
      await tester.pumpWidget(card());
      final without = tester.getSize(find.byType(ActiveRouteCard)).height;
      await tester.pumpWidget(card(onFollow: () {}));
      final withFollow = tester.getSize(find.byType(ActiveRouteCard)).height;
      expect(withFollow, without);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Follow route request', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('route_follow_test');
      Hive.init(dir.path);
    });
    tearDown(() async {
      await Hive.deleteFromDisk();
      await Hive.close();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('followRoute sends the same start request as the list', () {
      final session = TripSessionCubit(trips: TripService());
      final a = session.request(TripMapAction.start, routeId: 'r1');
      final b = session.followRoute('r1');
      expect(b.action, a.action);
      expect(b.routeId, a.routeId);
      expect(b.tripId, isNull);
      expect(session.state.request, b);
    });

    testWidgets('Routes list Follow route uses the shared request', (
      tester,
    ) async {
      final gpx = GpxRouteCubit(service: GpxRouteService());
      await tester.runAsync(() => gpx.importGpx(_gpxText));
      final id = gpx.state.routes.single.id;
      final session = TripSessionCubit(trips: TripService());
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<GpxRouteCubit>.value(value: gpx),
            BlocProvider<TripSessionCubit>.value(value: session),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const GpxRoutesScreen()),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Follow route'));
      await tester.pumpAndSettle();
      final req = session.state.request;
      expect(req, isNotNull);
      expect(req!.action, TripMapAction.start);
      expect(req.routeId, id);
      // Back on the map.
      expect(find.text('open'), findsOneWidget);
    });

    test(
      'showing a route again bumps showSeq even if already active',
      () async {
        final gpx = GpxRouteCubit(service: GpxRouteService());
        final route = await gpx.importGpx(_gpxText);
        final before = gpx.state.showSeq;
        await gpx.activate(route.id);
        expect(gpx.state.showSeq, before + 1);
        expect(gpx.state.activeRouteId, route.id);
        await gpx.activate(route.id);
        expect(gpx.state.showSeq, before + 2);
        // Hiding / showing with the eye is not a "show on map".
        gpx.setVisible(false);
        expect(gpx.state.showSeq, before + 2);
        await gpx.activate('missing');
        expect(gpx.state.showSeq, before + 2);
      },
    );
  });

  group('RouteFit', () {
    test('bounds cover every point', () {
      final b = RouteFit.boundsOf(_route)!;
      expect(b.south, lessThanOrEqualTo(45.0));
      expect(b.north, greaterThanOrEqualTo(45.02));
      expect(b.west, lessThanOrEqualTo(-63.01));
      expect(b.east, greaterThanOrEqualTo(-63.0));
    });

    test('a tiny route gets a minimum span', () {
      final tiny = GpxRoute(
        id: 't',
        name: 'Tiny',
        importedAt: DateTime(2026),
        segments: const [
          [GpxPoint(lat: 45, lon: -63), GpxPoint(lat: 45, lon: -63)],
        ],
      );
      final b = RouteFit.boundsOf(tiny)!;
      expect(b.north - b.south, closeTo(RouteFit.minSpanDegrees, 1e-9));
      expect(b.east - b.west, closeTo(RouteFit.minSpanDegrees, 1e-9));
      expect(RouteFit.maxZoom, 16.0);
    });

    test('a route across the antimeridian stays narrow', () {
      final cross = GpxRoute(
        id: 'c',
        name: 'Cross',
        importedAt: DateTime(2026),
        segments: const [
          [GpxPoint(lat: 10, lon: 179.9), GpxPoint(lat: 10.1, lon: -179.9)],
        ],
      );
      final b = RouteFit.boundsOf(cross)!;
      expect(b.west, greaterThanOrEqualTo(-180));
      expect(b.east, lessThanOrEqualTo(180));
      expect(b.south, lessThanOrEqualTo(10));
      expect(b.north, greaterThanOrEqualTo(10.1));
    });

    test('no points gives no bounds', () {
      final empty = GpxRoute(
        id: 'e',
        name: 'Empty',
        importedAt: DateTime(2026),
        segments: const [],
      );
      expect(RouteFit.boundsOf(empty), isNull);
    });

    test('padding clears the top HUD and the expanded bottom card', () {
      final p = RouteFit.padding(
        mapHeight: 850,
        topHudBottom: 110,
        cardBottom: 39,
      );
      expect(p.top, greaterThanOrEqualTo(110));
      expect(p.bottom, greaterThanOrEqualTo(39 + RouteFit.expandedCardHeight));
      expect(p.left, greaterThanOrEqualTo(60));
      expect(p.right, greaterThanOrEqualTo(60));
    });

    test('padding shrinks on a short landscape screen', () {
      final p = RouteFit.padding(
        mapHeight: 390,
        topHudBottom: 60,
        cardBottom: 5,
      );
      expect(p.top + p.bottom, lessThanOrEqualTo(390 * 2 / 3 + 1e-6));
      expect(p.top, greaterThan(0));
      expect(p.bottom, greaterThan(p.top));
    });
  });
}

const _gpxText =
    '''<gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1">
<trk><name>Cranberry Lake Loop 1</name><trkseg>
<trkpt lat="45.0" lon="-63.0"><ele>100</ele></trkpt>
<trkpt lat="45.01" lon="-63.0"><ele>128</ele></trkpt>
<trkpt lat="45.02" lon="-63.01"><ele>90</ele></trkpt>
</trkseg></trk></gpx>''';
