import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/models/hunting_spot.dart';
import 'package:atlix/models/poi.dart';
import 'package:atlix/models/shot_solution.dart';
import 'package:atlix/models/weather_data.dart';
import 'package:atlix/services/gpx/gpx_route_service.dart';
import 'package:atlix/services/hunting_spot_service.dart';
import 'package:atlix/services/measure_controller.dart';
import 'package:atlix/services/poi_service.dart';
import 'package:atlix/services/units_service.dart';
import 'package:atlix/widgets/measure_panel.dart';
import 'package:atlix/widgets/solution_card.dart';
import 'package:atlix/widgets/stands/hunting_spot_pickers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'dart:io';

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

  // Review additions: orphan spots stay hidden in the picker, and the label
// dialog survives its close animation.

  group('review: spot picker and label dialog', () {
    late Directory hiveDir;

    setUp(() {
      hiveDir = Directory.systemTemp.createTempSync('atlix_spot_assets_');
      Hive.init(hiveDir.path);
    });

    tearDown(() async {
      await Hive.close();
      if (hiveDir.existsSync()) hiveDir.deleteSync(recursive: true);
    });

    testWidgets('spot picker hides orphan spots and spots whose stand changed type', (
      tester,
    ) async {
      final now = DateTime.utc(2026, 10, 1);
      Poi poi(String id, String type) => Poi(
        id: id,
        typeId: type,
        name: 'Pin $id',
        latitude: 44.65,
        longitude: -63.57,
        timestamp: now,
      );
      await tester.runAsync(() async {
        await GpxRouteService().loadAll();
        final pois = PoiService();
        await pois.save(poi('visible', 'tree_stand'));
        await pois.save(poi('changed', 'trail_cam'));
        final spots = HuntingSpotService.instance;
        for (final stand in ['visible', 'changed', 'missing']) {
          await spots.save(
            HuntingSpot(
              id: 'spot_$stand',
              standPoiId: stand,
              createdAt: now,
              updatedAt: now,
            ),
          );
        }
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () =>
                    showHuntingSpotPickerSheet(context, title: 'Pick'),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('pick-spot-spot_visible')), findsOneWidget);
      expect(find.byKey(const ValueKey('pick-spot-spot_changed')), findsNothing);
      expect(find.byKey(const ValueKey('pick-spot-spot_missing')), findsNothing);
    });

    testWidgets('label dialog returns trimmed text and closes without errors', (
      tester,
    ) async {
      String? result = 'unset';
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  result = await showSaveToSpotLabelDialog(
                    context,
                    title: 'Save Measurement',
                    defaultLabel: 'Default label',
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
      await tester.enterText(
        find.byKey(const ValueKey('save-to-spot-label-field')),
        '   ',
      );
      await tester.tap(find.byKey(const ValueKey('save-to-spot-confirm')));
      await tester.pumpAndSettle();
      expect(result, 'Default label');

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('save-to-spot-label-field')),
        '  Ridge line ',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(result, 'Ridge line');
      expect(tester.takeException(), isNull);
    });
  });
}
