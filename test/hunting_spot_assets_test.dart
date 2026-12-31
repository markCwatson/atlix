import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/models/hunting_spot.dart';
import 'package:atlix/models/poi.dart';
import 'package:atlix/models/shot_solution.dart';
import 'package:atlix/models/weather_data.dart';
import 'package:atlix/services/measure_controller.dart';
import 'package:atlix/services/units_service.dart';
import 'package:atlix/widgets/measure_panel.dart';
import 'package:atlix/widgets/solution_card.dart';
import 'package:atlix/widgets/stands/hunting_spot_pickers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('MeasurePanel shows Save to Hunting Spot button only when 2+ points exist', (
    tester,
  ) async {
    final controller = MeasureController()..start();
    addTearDown(controller.dispose);
    var saved = 0;

    await tester.pumpWidget(
      BlocProvider(
        create: (_) => UnitsCubit(UnitsService()),
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: MeasurePanel(
              controller: controller,
              onClose: () {},
              onSaveToSpot: () => saved++,
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('measure-save-to-spot')), findsNothing);
    controller.addPoint(44.650, -63.570);
    await tester.pump();
    expect(find.byKey(const ValueKey('measure-save-to-spot')), findsNothing);

    controller.addPoint(44.651, -63.569);
    await tester.pump();
    final btn = find.byKey(const ValueKey('measure-save-to-spot'));
    expect(btn, findsOneWidget);

    await tester.tap(btn);
    expect(saved, 1);
  });

  testWidgets('SolutionCard shows Save to Spot button and triggers callback', (
    tester,
  ) async {
    var saved = 0;
    final sol = ShotSolution(
      rangeYards: 225,
      shotAngleDeg: 0,
      dropInches: -4.2,
      dropMoa: 1.8,
      dropClicks: 7,
      windDriftInches: 2.5,
      windDriftMoa: 1.1,
      windDriftClicks: 4,
      velocityAtTargetFps: 2350,
      energyAtTargetFtLbs: 2050,
      timeOfFlightSec: 0.28,
      densityAltitudeFt: 500,
      weatherSource: WeatherSource.values.first,
      headwindMph: 2,
      crosswindMph: 6,
    );

    await tester.pumpWidget(
      BlocProvider(
        create: (_) => UnitsCubit(UnitsService()),
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: SolutionCard(
                solution: sol,
                onDismiss: () {},
                onSaveToSpot: () => saved++,
                onOpenCalculator: () {},
              ),
            ),
          ),
        ),
      ),
    );

    final btn = find.byKey(const Key('solution-save-to-spot'));
    expect(btn, findsOneWidget);
    await tester.tap(btn);
    expect(saved, 1);
  });

  testWidgets('showLinkPoisToSpotSheet toggles linked POIs and returns selection', (
    tester,
  ) async {
    final stand = Poi(
      id: 'stand_1',
      typeId: 'tree_stand',
      name: 'North Oak',
      latitude: 44.651,
      longitude: -63.569,
      timestamp: DateTime.utc(2026, 10, 1),
    );
    final cam = Poi(
      id: 'cam_1',
      typeId: 'trail_cam',
      name: 'Ridge Cam',
      latitude: 44.652,
      longitude: -63.568,
      timestamp: DateTime.utc(2026, 10, 1),
    );
    final track = Poi(
      id: 'track_1',
      typeId: 'track',
      name: 'Buck Track',
      latitude: 44.653,
      longitude: -63.567,
      timestamp: DateTime.utc(2026, 10, 1),
    );
    final spot = HuntingSpot(
      id: 'spot_stand_1',
      standPoiId: 'stand_1',
      linkedPoiIds: const ['cam_1'],
      createdAt: DateTime.utc(2026, 10, 1),
      updatedAt: DateTime.utc(2026, 10, 1),
    );

    List<String>? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () async {
                result = await showLinkPoisToSpotSheet(
                  context,
                  spot: spot,
                  stand: stand,
                  allPois: [stand, cam, track],
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('link-poi-cam_1')), findsOneWidget);
    expect(find.byKey(const ValueKey('link-poi-track_1')), findsOneWidget);
    expect(find.byKey(const ValueKey('link-poi-stand_1')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('link-poi-track_1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('link-pois-save')));
    await tester.pumpAndSettle();

    expect(result?.toSet(), {'cam_1', 'track_1'});
  });
}
