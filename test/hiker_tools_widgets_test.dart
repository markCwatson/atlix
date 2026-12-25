import 'package:atlix/services/measure_controller.dart';
import 'package:atlix/services/plant_safety_service.dart';
import 'package:atlix/widgets/measure_panel.dart';
import 'package:atlix/widgets/plant_caution_banner.dart';
import 'package:atlix/widgets/toolbar_sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets('Hike menu no longer lists Measure Distance', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HikeMenuSheet(
            isPro: true,
            onStart: () {},
            onSaved: () {},
            onUpgrade: () {},
            onPlanRoute: () {},
            onRoutes: () {},
          ),
        ),
      ),
    );
    expect(find.text('Plan Route'), findsOneWidget);
    expect(find.text('Measure Distance'), findsNothing);
    expect(find.text('Measure'), findsNothing);
  });

  testWidgets('caution banner shows hazard, severity and disclaimer', (
    tester,
  ) async {
    final hazard = PlantSafetyService.lookup(
      scientificName: 'Cicuta maculata',
    )!;
    await tester.pumpWidget(
      _wrap(PlantCautionBanner(match: PlantHazardMatch(hazard, 0))),
    );
    expect(find.textContaining('Caution: Water Hemlock'), findsOneWidget);
    expect(find.textContaining('Deadly poisonous'), findsOneWidget);
    expect(find.text(PlantSafetyService.disclaimer), findsOneWidget);

    await tester.pumpWidget(
      _wrap(
        PlantCautionBanner(
          match: PlantHazardMatch(hazard, 1),
          isSelected: false,
        ),
      ),
    );
    expect(
      find.textContaining('candidate #2 may be Water Hemlock'),
      findsOneWidget,
    );
  });

  testWidgets('measure panel: prompt, read-out, undo, clear, close', (
    tester,
  ) async {
    final c = MeasureController(elevationLookup: (_, _) async => null);
    var closed = 0;
    await tester.pumpWidget(
      _wrap(MeasurePanel(controller: c, onClose: () => closed++)),
    );
    c.start();
    await tester.pump();
    expect(find.text('Tap the map to start measuring'), findsOneWidget);

    c.addPoint(0, 0);
    c.addPoint(0, 1);
    await tester.pump();
    expect(find.textContaining(' mi'), findsWidgets); // imperial default
    expect(find.textContaining('90° E'), findsOneWidget);
    expect(find.text('Elevation unavailable offline'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('measure-undo')));
    await tester.pump();
    expect(c.points, hasLength(1));
    expect(find.text('Tap another point'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('measure-clear')));
    await tester.pump();
    expect(c.points, isEmpty);

    await tester.tap(find.byKey(const ValueKey('measure-close')));
    expect(closed, 1);
    c.dispose();
  });
}
