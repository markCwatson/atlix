import 'package:atlix/widgets/toolbar_sheets.dart';
import 'package:atlix/widgets/wind_thermals_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Wind & Thermals section shows both controls side by side', (
    tester,
  ) async {
    final wind = <bool>[];
    final thermals = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WindThermalsSection(
            isPro: true,
            windOn: false,
            thermalsOn: true,
            onWindChanged: wind.add,
            onThermalsChanged: thermals.add,
            onUpgrade: () {},
          ),
        ),
      ),
    );
    expect(find.text('Wind & Thermals'), findsOneWidget);
    final w = tester.getCenter(find.byKey(const ValueKey('wind-thermals-wind')));
    final t = tester.getCenter(
      find.byKey(const ValueKey('wind-thermals-thermals')),
    );
    expect((w.dy - t.dy).abs(), lessThan(1));
    expect(w.dx, lessThan(t.dx));

    await tester.tap(find.byKey(const ValueKey('wind-thermals-wind')));
    await tester.tap(find.byKey(const ValueKey('wind-thermals-thermals')));
    expect(wind, [true]);
    expect(thermals, [false]);
  });

  testWidgets('free users get the upgrade prompt instead of toggling', (
    tester,
  ) async {
    var upgrades = 0;
    final wind = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WindThermalsSection(
            isPro: false,
            windOn: false,
            thermalsOn: false,
            onWindChanged: wind.add,
            onThermalsChanged: (_) {},
            onUpgrade: () => upgrades++,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('wind-thermals-wind')));
    expect(wind, isEmpty);
    expect(upgrades, 1);
  });

  testWidgets('live readers reflect the shared state after a change', (
    tester,
  ) async {
    var windOn = false;
    var thermalsOn = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WindThermalsSection(
            isPro: true,
            windOn: false,
            thermalsOn: false,
            readWindOn: () => windOn,
            readThermalsOn: () => thermalsOn,
            onWindChanged: (v) => windOn = v,
            onThermalsChanged: (v) => thermalsOn = v,
            onUpgrade: () {},
          ),
        ),
      ),
    );
    expect(find.text('On'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('wind-thermals-wind')));
    await tester.pump(const Duration(milliseconds: 10));
    expect(windOn, isTrue);
    expect(find.text('On'), findsOneWidget);
    // Changed elsewhere (e.g. the other entry point): reflected on rebuild.
    thermalsOn = true;
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('On'), findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey('wind-thermals-thermals')));
    await tester.pump(const Duration(milliseconds: 10));
    expect(thermalsOn, isFalse);
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('Layers sheet shows the shared Wind & Thermals row', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LayersMenuSheet(
            isPro: true,
            showHuntingLayers: true,
            landOverlayEnabled: false,
            setbackOverlayEnabled: false,
            parcelOverlayEnabled: false,
            huntingUnitOverlayEnabled: false,
            trailsEnabled: false,
            campsitesEnabled: false,
            thermalsEnabled: false,
            windOverlayEnabled: true,
            onLandOverlay: () {},
            onSetbacks: () {},
            onPropertyLines: () {},
            onHuntingUnits: () {},
            onTrails: () {},
            onCampsites: () {},
            onContours: () {},
            onThermals: () {},
            onWindOverlayChanged: (_) {},
            onThermalsChanged: (_) {},
            onUpgrade: () {},
          ),
        ),
      ),
    );
    expect(find.text('Wind & Thermals'), findsOneWidget);
    expect(find.byKey(const ValueKey('wind-thermals-wind')), findsOneWidget);
    expect(find.byKey(const ValueKey('wind-thermals-thermals')), findsOneWidget);
    expect(find.byKey(const Key('layers-option-thermals')), findsNothing);
  });
}
