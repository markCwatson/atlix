import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/models/waypoint_types.dart';
import 'package:atlix/screens/map/waypoint_editor_sheet.dart';
import 'package:atlix/screens/map/waypoint_pin_renderer.dart';

Widget _host({
  required ValueChanged<WaypointEditResult?> onResult,
  ValueChanged<WaypointType>? onType,
  bool withPosition = false,
}) {
  return MaterialApp(
    theme: ThemeData.dark(),
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: ElevatedButton(
            onPressed: () async {
              final r = await WaypointEditorSheet.show(
                context,
                initialName: 'Waypoint 12/07/26 21:48',
                initialTypeId: 'location',
                recentTypeIds: const ['location', 'cabin', 'photo', 'hazard'],
                onTypeChanged: onType,
                latitude: withPosition ? 44.6500 : null,
                longitude: withPosition ? -63.5700 : null,
                userLatitude: withPosition ? 44.6500 : null,
                userLongitude: withPosition ? -63.5800 : null,
              );
              onResult(r);
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('collapsed sheet shows name, recents and More; Save returns', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    WaypointEditResult? result;
    WaypointType? changed;
    await tester.pumpWidget(
      _host(onResult: (r) => result = r, onType: (t) => changed = t),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Add Waypoint'), findsOneWidget);
    expect(find.text('Waypoint Name'), findsOneWidget);
    expect(find.text('Waypoint 12/07/26 21:48'), findsOneWidget);
    for (final l in ['Location', 'Cabin', 'Photo', 'Hazard', 'More']) {
      expect(find.text(l), findsOneWidget);
    }
    expect(find.text('All Types'), findsNothing);

    await tester.tap(find.text('Cabin'));
    await tester.pump();
    expect(changed?.id, 'cabin');

    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();
    expect(result?.typeId, 'cabin');
    expect(result?.name, 'Waypoint 12/07/26 21:48');
  });

  testWidgets('Directions button and distance line show only with a position', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_host(onResult: (_) {}));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Directions'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(_host(onResult: (_) {}, withPosition: true));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Directions'), findsOneWidget);
    expect(find.textContaining('from you'), findsOneWidget);
    expect(find.textContaining('90° E'), findsOneWidget);
    expect(find.textContaining('44.65000, -63.57000'), findsOneWidget);
    expect(find.text('Save'), findsNWidgets(2));
  });

  testWidgets('More expands to a searchable grid; Less collapses; Cancel', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    WaypointEditResult? result = const WaypointEditResult(
      name: 'x',
      typeId: 'x',
    );
    await tester.pumpWidget(_host(onResult: (r) => result = r));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(find.text('All Types'), findsOneWidget);
    expect(find.text('Less'), findsOneWidget);
    expect(find.text('Antelope'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Search'), 'moose');
    await tester.pumpAndSettle();
    expect(find.text('Moose'), findsOneWidget);
    expect(find.text('Antelope'), findsNothing);

    // Fields: name, search, description.
    await tester.enterText(find.byType(TextField).at(1), 'zzzz');
    await tester.pumpAndSettle();
    expect(find.text('No matching types'), findsOneWidget);

    await tester.tap(find.text('Less'));
    await tester.pumpAndSettle();
    expect(find.text('All Types'), findsNothing);
    expect(find.text('More'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });

  testWidgets(
    'pin renderer draws an opaque teardrop with a transparent corner',
    (tester) async {
      await tester.runAsync(() async {
        final png = await WaypointPinRenderer.render(
          WaypointTypes.byId('buck'),
        );
        expect(png.png.sublist(1, 4), [0x50, 0x4E, 0x47]); // PNG signature
        final img = await WaypointPinRenderer.renderPixels(
          WaypointTypes.byId('buck'),
        );
        expect(img.width, (WaypointPinRenderer.logicalWidth * 3).round());
        expect(img.height, (WaypointPinRenderer.logicalHeight * 3).round());
        expect(img.rgba.length, img.width * img.height * 4);
        int alpha(int x, int y) => img.rgba[(y * img.width + x) * 4 + 3];
        expect(alpha(2, 2), 0);
        expect(
          alpha(img.width ~/ 2, 24 * 3 + 55),
          greaterThan(200),
        ); // head body
        // The tip touches the bottom region at the horizontal centre.
        expect(alpha(img.width ~/ 2, img.height - 6), greaterThan(0));
        // Some pixels are the accent colour.
        var accent = 0;
        for (var i = 0; i < img.rgba.length; i += 4) {
          if (img.rgba[i + 3] == 255 &&
              img.rgba[i] == (kWaypointAccent.r * 255).round()) {
            accent++;
          }
        }
        expect(accent, greaterThan(1000));
      });
    },
  );

  group('elevation on the metadata line', () {
    Future<void> open(
      WidgetTester tester, {
      required Future<double?> Function(double, double) lookup,
      bool withPosition = true,
    }) async {
      tester.view.physicalSize = const Size(1179, 2556);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => WaypointEditorSheet.show(
                    context,
                    initialName: 'Waypoint',
                    initialTypeId: 'location',
                    recentTypeIds: const ['location'],
                    latitude: withPosition ? 45.60396 : null,
                    longitude: withPosition ? -63.75695 : null,
                    userLatitude: withPosition ? 44.6500 : null,
                    userLongitude: withPosition ? -63.5800 : null,
                    elevationLookup: lookup,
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
    }

    testWidgets('shows elevation right after the GPS coordinates (ft)', (
      tester,
    ) async {
      var calls = 0;
      await open(
        tester,
        lookup: (lat, lon) async {
          calls++;
          expect(lat, 45.60396);
          expect(lon, -63.75695);
          return 142.0;
        },
      );
      expect(calls, 1);
      expect(
        find.textContaining('45.60396, -63.75695 · 466 ft'),
        findsOneWidget,
      );
      expect(find.textContaining('from you'), findsOneWidget);
    });

    testWidgets('omits elevation when the lookup fails (offline)', (
      tester,
    ) async {
      await open(tester, lookup: (lat, lon) async => null);
      expect(find.textContaining('45.60396, -63.75695'), findsOneWidget);
      expect(find.textContaining(' ft'), findsNothing);
      expect(find.textContaining('NaN'), findsNothing);
    });

    testWidgets('omits elevation when the lookup throws', (tester) async {
      await open(tester, lookup: (lat, lon) async => throw Exception('x'));
      expect(find.textContaining('45.60396, -63.75695'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no lookup without a position', (tester) async {
      var calls = 0;
      await open(
        tester,
        withPosition: false,
        lookup: (lat, lon) async {
          calls++;
          return 10;
        },
      );
      expect(calls, 0);
    });

    testWidgets('closing the sheet before the lookup returns is safe', (
      tester,
    ) async {
      final c = Completer<double?>();
      await open(tester, lookup: (lat, lon) => c.future);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      c.complete(100);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
