import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/services/units_service.dart';
import 'package:atlix/models/gpx_route.dart';
import 'package:atlix/services/measure_controller.dart';
import 'package:atlix/widgets/trip/route_builder_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget wrap(Widget child) => BlocProvider<UnitsCubit>(
    create: (_) => UnitsCubit(UnitsService()),
    child: MaterialApp(home: Scaffold(body: child)),
  );

  test('MeasureController.replacePoints keeps walk-in target and updates geometry', () {
    final c = MeasureController();
    c.start(
      mode: MeasureMode.plan,
      targetPoiId: 'stand-1',
      targetPoiName: 'North Ridge',
    );
    expect(c.isPlanning, isTrue);
    expect(c.points, isEmpty);
    expect(c.canSave, isFalse);

    // Manual first point
    c.addPoint(44.6500, -63.5750);
    expect(c.points.length, 1);
    expect(c.canSave, isFalse);

    // Auto route replaces points while preserving target & mode
    c.replacePoints(const [
      GpxPoint(lat: 44.6500, lon: -63.5750, elevationMeters: 50),
      GpxPoint(lat: 44.6530, lon: -63.5740, elevationMeters: 62),
      GpxPoint(lat: 44.6560, lon: -63.5720, elevationMeters: 80),
    ]);
    expect(c.isPlanning, isTrue);
    expect(c.targetPoiId, 'stand-1');
    expect(c.targetPoiName, 'North Ridge');
    expect(c.points.length, 3);
    expect(c.canSave, isTrue);
    expect(c.totalMeters, greaterThan(500));
  });

  testWidgets('RouteBuilderPanel waits for first point and exposes Auto route button', (
    tester,
  ) async {
    final c = MeasureController();
    c.start(
      mode: MeasureMode.plan,
      targetPoiId: 'stand-1',
      targetPoiName: 'North Ridge',
    );
    var autoTapped = 0;
    var saveTapped = 0;

    await tester.pumpWidget(
      wrap(
        RouteBuilderPanel(
          controller: c,
          onSave: () => saveTapped++,
          onClose: () {},
          onAutoPlan: () => autoTapped++,
        ),
      ),
    );

    expect(find.text('Walk-in · North Ridge'), findsOneWidget);
    expect(
      find.text('Tap the map to place your starting point, or use Auto route'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('route-auto-plan')), findsOneWidget);
    expect(find.text('Auto route'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('route-auto-plan')));
    await tester.pump();
    expect(autoTapped, 1);

    // Manual point-by-point drawing still works
    c.addPoint(44.6500, -63.5750);
    await tester.pump();
    expect(
      find.text('Tap the next point, or tap Auto route from this point'),
      findsOneWidget,
    );

    c.addPoint(44.6520, -63.5740);
    await tester.pump();
    expect(find.byKey(const ValueKey('route-readout')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('route-save')));
    await tester.pump();
    expect(saveTapped, 1);
  });

  testWidgets('RouteBuilderPanel disables Auto route while planning', (
    tester,
  ) async {
    final c = MeasureController();
    c.start(
      mode: MeasureMode.plan,
      targetPoiId: 'stand-1',
      targetPoiName: 'North Ridge',
    );
    var autoTapped = 0;

    await tester.pumpWidget(
      wrap(
        RouteBuilderPanel(
          controller: c,
          onSave: () {},
          onClose: () {},
          onAutoPlan: () => autoTapped++,
          autoPlanLoading: true,
        ),
      ),
    );

    expect(find.text('Planning…'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('route-auto-plan')));
    await tester.pump();
    expect(autoTapped, 0);
  });
}
