import 'dart:async';
import 'dart:io';

import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/models/hunting_spot.dart';
import 'package:atlix/models/poi.dart';
import 'package:atlix/services/gpx/gpx_route_service.dart';
import 'package:atlix/services/hunting_spot_service.dart';
import 'package:atlix/services/measure_controller.dart';
import 'package:atlix/services/poi_service.dart';
import 'package:atlix/services/stand_wind_service.dart';
import 'package:atlix/services/units.dart';
import 'package:atlix/services/units_service.dart';
import 'package:atlix/widgets/stands/hunting_spot_pickers.dart';
import 'package:atlix/widgets/stands/save_measurement_to_spot.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  final now = DateTime.utc(2026, 10, 1);
  Poi poi(String id, String type) => Poi(
    id: id,
    typeId: type,
    name: 'Pin $id',
    latitude: 44.65,
    longitude: -63.57,
    timestamp: now,
  );

  testWidgets(
    'linked waypoints sheet excludes every stand type and the spot parking',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final stand = poi('own', 'tree_stand');
      final others = [
        for (final type in StandWindService.standTypeIds)
          poi('other_$type', type),
      ];
      final parking = poi('parking', 'parking');
      final cam = poi('cam', 'trail_cam');
      final track = poi('track', 'track');
      final spot = HuntingSpot(
        id: 'spot_own',
        standPoiId: stand.id,
        parkingPoiId: parking.id,
        createdAt: now,
        updatedAt: now,
      );

      List<String>? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  result = await showLinkPoisToSpotSheet(
                    context,
                    spot: spot,
                    stand: stand,
                    allPois: [stand, ...others, parking, cam, track],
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

      for (final hidden in [stand, ...others, parking]) {
        expect(
          find.byKey(ValueKey('link-poi-${hidden.id}')),
          findsNothing,
          reason: hidden.typeId,
        );
      }
      expect(find.byType(CheckboxListTile), findsNWidgets(2));
      expect(find.byKey(const ValueKey('link-poi-cam')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('link-poi-track')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('link-pois-save')));
      await tester.pumpAndSettle();
      expect(result, ['track']);
    },
  );

  group('saving a measurement', () {
    late Directory hiveDir;

    setUp(() {
      hiveDir = Directory.systemTemp.createTempSync('atlix_measure_save_');
      Hive.init(hiveDir.path);
    });

    tearDown(() async {
      await Hive.close();
      if (hiveDir.existsSync()) hiveDir.deleteSync(recursive: true);
    });

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
    }

    testWidgets('opens the label dialog and saves the measurement', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await GpxRouteService().loadAll();
        await PoiService().save(poi('oak', 'tree_stand'));
        await HuntingSpotService.instance.save(
          HuntingSpot(
            id: 'spot_oak',
            standPoiId: 'oak',
            createdAt: now,
            updatedAt: now,
          ),
        );
      });
      final cubit = UnitsCubit(UnitsService(), countryCode: 'CA');
      final m = MeasureController()..start();
      addTearDown(m.dispose);
      m.addPoint(44.650, -63.570);
      m.addPoint(44.652, -63.570);

      var done = false;
      await tester.pumpWidget(
        BlocProvider.value(
          value: cubit,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () async {
                    await saveMeasurementToHuntingSpot(context, m);
                    done = true;
                  },
                  child: const Text('save'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('save'));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('pick-spot-spot_oak')));
      await settle(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('save-to-spot-label-field')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('save-to-spot-confirm')));
      await settle(tester);

      expect(tester.takeException(), isNull);
      expect(done, isTrue);
      final saved = await tester.runAsync(
        () => HuntingSpotService.instance.getById('spot_oak'),
      );
      expect(saved!.measurements, hasLength(1));
      expect(
        saved.measurements.single.label,
        '${Units.metric.distance(m.totalMeters)} measurement',
      );
      expect(saved.measurements.single.points, hasLength(2));
      expect(
        saved.measurements.single.totalMeters,
        closeTo(m.totalMeters, 0.01),
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      var closed = false;
      unawaited(Hive.close().then((_) => closed = true));
      for (var i = 0; i < 20 && !closed; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
      }
      expect(closed, isTrue);
    });
  });
}
