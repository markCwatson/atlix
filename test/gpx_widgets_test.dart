import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/blocs/gpx_route_cubit.dart';
import 'package:atlix/models/gpx_route.dart';
import 'package:atlix/services/gpx/route_math.dart';
import 'package:atlix/widgets/gpx/active_route_card.dart';
import 'package:atlix/widgets/gpx/elevation_profile_chart.dart';
import 'package:atlix/widgets/toolbar_sheets.dart';

final _route = GpxRoute(
  id: 'r1',
  name: 'Ridge Loop',
  importedAt: DateTime(2024),
  segments: const [
    [
      GpxPoint(lat: 45.0, lon: -63.0, elevationMeters: 100),
      GpxPoint(lat: 45.01, lon: -63.0, elevationMeters: 200),
      GpxPoint(lat: 45.02, lon: -63.0, elevationMeters: 150),
    ],
  ],
);

Widget _host(Widget child) => MaterialApp(
  theme: ThemeData.dark(),
  home: Scaffold(
    body: Align(
      alignment: Alignment.bottomCenter,
      child: SizedBox(width: 300, child: child),
    ),
  ),
);

void main() {
  testWidgets('Hike menu shows Routes (GPX) only when wired', (tester) async {
    var routes = 0;
    Widget sheet({VoidCallback? onRoutes}) => _host(
      HikeMenuSheet(
        isPro: true,
        onStart: () {},
        onSaved: () {},
        onUpgrade: () {},
        onRoutes: onRoutes,
      ),
    );
    await tester.pumpWidget(sheet());
    expect(find.text('Routes (GPX)'), findsNothing);
    await tester.pumpWidget(sheet(onRoutes: () => routes++));
    await tester.tap(find.text('Routes (GPX)'));
    expect(routes, 1);
  });

  testWidgets('elevation chart reports scrub distance and clears it', (
    tester,
  ) async {
    final profile = RouteProfile.fromRoute(_route);
    final scrubs = <double?>[];
    await tester.pumpWidget(
      _host(ElevationProfileChart(profile: profile, onScrub: scrubs.add)),
    );
    final box = tester.getRect(find.byType(ElevationProfileChart));
    final gesture = await tester.startGesture(
      box.centerLeft + const Offset(5, 0),
    );
    await gesture.moveBy(const Offset(140, 0));
    await tester.pump();
    expect(find.textContaining(' ft'), findsWidgets); // scrub label
    await gesture.up();
    await tester.pump();
    expect(scrubs.whereType<double>(), isNotEmpty);
    expect(scrubs.last, isNull);
    final mid = scrubs.whereType<double>().last;
    expect(mid, greaterThan(0));
    expect(mid, lessThanOrEqualTo(profile.totalDistanceMeters));
  });

  testWidgets('chart without elevation says so', (tester) async {
    final flat = RouteProfile.fromSegments(const [
      [GpxPoint(lat: 0, lon: 0), GpxPoint(lat: 0, lon: 0.01)],
    ]);
    await tester.pumpWidget(_host(ElevationProfileChart(profile: flat)));
    expect(find.text('No elevation data in this route'), findsOneWidget);
  });

  testWidgets('route card is compact, expands, and wires its buttons', (
    tester,
  ) async {
    var visible = true, closed = 0, downloads = 0;
    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (context, setState) => ActiveRouteCard(
            route: _route,
            visible: visible,
            position: () => (45.01, -63.0), // halfway, on the route
            onVisibleChanged: (v) => setState(() => visible = v),
            onClose: () => closed++,
            onDownload: () => downloads++,
          ),
        ),
      ),
    );
    expect(find.text('Ridge Loop'), findsOneWidget);
    expect(find.textContaining('to go'), findsOneWidget);
    expect(find.byType(ElevationProfileChart), findsNothing);

    await tester.tap(find.text('Ridge Loop'));
    await tester.pump();
    expect(find.byType(ElevationProfileChart), findsOneWidget);
    expect(find.textContaining('left'), findsOneWidget); // remaining gain
    await tester.tap(find.text('Download offline map along route'));
    expect(downloads, 1);

    await tester.tap(find.byTooltip('Hide route'));
    await tester.pump();
    expect(visible, isFalse);
    expect(find.byTooltip('Show route'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear route'));
    expect(closed, 1);
    await tester.pumpWidget(const SizedBox()); // disposes the poll timer
  });

  testWidgets('route card shows download progress', (tester) async {
    await tester.pumpWidget(
      _host(
        ActiveRouteCard(
          route: _route,
          visible: true,
          position: () => null,
          onVisibleChanged: (_) {},
          onClose: () {},
          onDownload: () {},
          download: const RouteDownload(
            routeId: 'r1',
            routeName: 'Ridge Loop',
            status: RouteDownloadStatus.running,
            completed: 25,
            required: 100,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ridge Loop'));
    await tester.pump();
    expect(find.textContaining('25%'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
