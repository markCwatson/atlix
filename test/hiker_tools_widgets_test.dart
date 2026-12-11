import 'dart:async';

import 'package:atlix/models/poi.dart';
import 'package:atlix/services/ai_waypoint_service.dart';
import 'package:atlix/services/measure_controller.dart';
import 'package:atlix/services/plant_safety_service.dart';
import 'package:atlix/widgets/drop_pin_button.dart';
import 'package:atlix/widgets/measure_panel.dart';
import 'package:atlix/widgets/plant_caution_banner.dart';
import 'package:atlix/widgets/toolbar_sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child) => MaterialApp(
  home: Scaffold(
    appBar: AppBar(actions: [if (child is DropPinButton) child]),
    body: child is DropPinButton ? const SizedBox() : child,
  ),
);

void main() {
  testWidgets('Hike menu shows Measure Distance only when wired', (
    tester,
  ) async {
    var measured = 0;
    await tester.binding.setSurfaceSize(const Size(430, 932));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HikeMenuSheet(
            isPro: false,
            onStart: () {},
            onSaved: () {},
            onUpgrade: () {},
            onMeasure: () => measured++,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Measure Distance'));
    expect(measured, 1, reason: 'measuring is free');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HikeMenuSheet(
            isPro: true,
            onStart: () {},
            onSaved: () {},
            onUpgrade: () {},
          ),
        ),
      ),
    );
    expect(find.text('Measure Distance'), findsNothing);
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

  testWidgets('drop pin button saves once and blocks duplicate taps', (
    tester,
  ) async {
    var calls = 0;
    final done = Completer<AiPinResult>();
    await tester.pumpWidget(
      _wrap(
        DropPinButton(
          onDrop: () {
            calls++;
            return done.future;
          },
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('drop-pin')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('drop-pin')));
    expect(calls, 1);

    done.complete(
      AiPinResult.saved(
        Poi(
          id: '1',
          typeId: 'track',
          name: 'Elk',
          latitude: 1,
          longitude: 2,
          timestamp: DateTime(2026),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Waypoint "Elk" added to map'), findsOneWidget);
    expect(find.byIcon(Icons.where_to_vote), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('drop-pin')));
    expect(calls, 1);
  });

  testWidgets('drop pin failure explains and allows a retry', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      _wrap(
        DropPinButton(
          onDrop: () async {
            calls++;
            return const AiPinResult.failed(AiPinFailure.noLocation);
          },
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('drop-pin')));
    await tester.pump();
    expect(
      find.textContaining('No location for this sighting'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('drop-pin')));
    await tester.pump();
    expect(calls, 2);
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
