import 'dart:convert';

import 'package:atlix/services/shot_line_3d.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ShotLine3d.lineOfSightElevations', () {
    test('starts at shooter ground plus eye height and ends at target ground',
        () {
      final e = ShotLine3d.lineOfSightElevations(
        shooterGroundM: 120,
        targetGroundM: 95,
      );
      expect(e, [121.5, 95.0]);
    });

    test('interpolates linearly between the endpoints', () {
      final e = ShotLine3d.lineOfSightElevations(
        shooterGroundM: 100,
        targetGroundM: 50,
        samples: 5,
      );
      // 101.5 -> 50 over 4 steps of -12.875.
      expect(e.length, 5);
      expect(e.first, closeTo(101.5, 1e-9));
      expect(e[1], closeTo(88.625, 1e-9));
      expect(e[2], closeTo(75.75, 1e-9));
      expect(e[3], closeTo(62.875, 1e-9));
      expect(e.last, closeTo(50, 1e-9));
    });

    test('uphill shot rises from eye to target', () {
      final e = ShotLine3d.lineOfSightElevations(
        shooterGroundM: 10,
        targetGroundM: 60,
        samples: 3,
      );
      expect(e, [11.5, 35.75, 60.0]);
    });

    test('samples below 2 are treated as 2', () {
      final e = ShotLine3d.lineOfSightElevations(
        shooterGroundM: 0,
        targetGroundM: 0,
        samples: 0,
      );
      expect(e, [1.5, 0.0]);
    });
  });

  group('ShotLine3d.interpolatePoints', () {
    test('keeps endpoints and spaces the middle evenly', () {
      final p = ShotLine3d.interpolatePoints(
        sLat: 45.72,
        sLon: -63.58,
        tLat: 45.724,
        tLon: -63.576,
        samples: 3,
      );
      expect(p.first, (45.72, -63.58));
      expect(p[1].$1, closeTo(45.722, 1e-12));
      expect(p[1].$2, closeTo(-63.578, 1e-12));
      expect(p.last, (45.724, -63.576));
    });
  });

  group('ShotLine3d GeoJSON', () {
    test('feature carries elevation samples and matching vertices', () {
      final f = ShotLine3dFeature(
        sLat: 45.72,
        sLon: -63.58,
        tLat: 45.724,
        tLon: -63.576,
        elevations: ShotLine3d.lineOfSightElevations(
          shooterGroundM: 80,
          targetGroundM: 70,
        ),
        color: '#f44336',
        width: 6,
      );
      final j = jsonDecode(ShotLine3d.featureCollection([f]))
          as Map<String, dynamic>;
      final feat = (j['features'] as List).single as Map<String, dynamic>;
      expect(feat['properties']['elevation'], [81.5, 70.0]);
      expect(feat['properties']['color'], '#f44336');
      expect(feat['properties']['width'], 6);
      expect(feat['geometry']['coordinates'], [
        [-63.58, 45.72],
        [-63.576, 45.724],
      ]);
    });

    test('z-offset expression samples the elevation array by line progress',
        () {
      expect(ShotLine3d.zOffsetExpression.first, 'at-interpolated');
      expect(jsonEncode(ShotLine3d.zOffsetExpression), contains('line-progress'));
    });
  });

  group('2D / 3D switch', () {
    test('2D keeps the flat line even when elevations are known', () {
      expect(
        ShotLine3d.liftIn3d(
          is3D: false,
          shooterGroundM: 100,
          targetGroundM: 80,
        ),
        isFalse,
      );
    });

    test('3D lifts the line when both endpoint elevations are known', () {
      expect(
        ShotLine3d.liftIn3d(
          is3D: true,
          shooterGroundM: 100,
          targetGroundM: 80,
        ),
        isTrue,
      );
      // Sea level (0) is a known elevation, not a missing one.
      expect(
        ShotLine3d.liftIn3d(is3D: true, shooterGroundM: 0, targetGroundM: 0),
        isTrue,
      );
    });

    test('3D keeps the flat line while an elevation is unknown', () {
      expect(
        ShotLine3d.liftIn3d(
          is3D: true,
          shooterGroundM: null,
          targetGroundM: 80,
        ),
        isFalse,
      );
      expect(
        ShotLine3d.liftIn3d(
          is3D: true,
          shooterGroundM: 100,
          targetGroundM: null,
        ),
        isFalse,
      );
    });
  });

  group('Mapbox terrain query exaggeration', () {
    test('divides the queried height by the terrain exaggeration', () {
      // Observed on the simulator at 3x: query 105.9 m where the ground is
      // about 35 m.
      expect(
        ShotLine3d.trueGroundFromMapQuery(105.9, 3.0),
        closeTo(35.3, 1e-9),
      );
      expect(ShotLine3d.trueGroundFromMapQuery(112.5, 3.0), closeTo(37.5, 1e-9));
    });

    test('1x leaves the queried height unchanged', () {
      expect(ShotLine3d.trueGroundFromMapQuery(41.0, 1.0), 41.0);
    });

    test('missing or invalid query stays unknown', () {
      expect(ShotLine3d.trueGroundFromMapQuery(null, 3.0), isNull);
      expect(ShotLine3d.trueGroundFromMapQuery(double.nan, 3.0), isNull);
    });

    test('zero, missing or invalid exaggeration leaves the map value unknown',
        () {
      for (final exaggeration in <double?>[
        0,
        -0.0,
        null,
        -1,
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        expect(
          ShotLine3d.trueGroundFromMapQuery(0, exaggeration),
          isNull,
          reason: 'exaggeration: $exaggeration',
        );
        expect(ShotLine3d.trueGroundFromMapQuery(40, exaggeration), isNull);
      }
      expect(
        ShotLine3d.trueGroundFromMapQuery(
          double.infinity,
          3,
        ),
        isNull,
      );
      expect(ShotLine3d.trueGroundFromMapQuery(0, 3), 0);
    });
  });

  group('Restoring saved shots', () {
    ShotLine3dFeature shot(double targetLat, double targetGroundM) =>
        ShotLine3dFeature(
          sLat: 45.738,
          sLon: -63.5605,
          tLat: targetLat,
          tLon: -63.552,
          elevations: ShotLine3d.lineOfSightElevations(
            shooterGroundM: 35,
            targetGroundM: targetGroundM,
          ),
          color: '#f44336',
          width: 8,
        );

    test('repeated features for the same endpoints draw only once', () {
      final data = ShotLine3d.featureCollection([
        shot(45.738, 41),
        shot(45.738, 37.5),
        shot(45.739, 40),
        shot(45.738, 37.5),
      ]);
      final features =
          (jsonDecode(data) as Map<String, dynamic>)['features'] as List;
      expect(features.length, 2);
      expect(features[0]['properties']['elevation'], [36.5, 41.0]);
      expect(features[1]['geometry']['coordinates'].last, [-63.552, 45.739]);
    });

    test('concurrent restore requests run one after another', () async {
      final queue = ShotLineRestoreQueue();
      var running = 0;
      var maxRunning = 0;
      final order = <int>[];

      Future<void> restore(int n) async {
        running++;
        if (running > maxRunning) maxRunning = running;
        await Future<void>.delayed(Duration.zero);
        order.add(n);
        running--;
      }

      await Future.wait([
        queue.run(() => restore(1)),
        queue.run(() => restore(2)),
        queue.run(() => restore(3)),
      ]);
      expect(maxRunning, 1);
      expect(order, [1, 2, 3]);
    });

    test('a failed restore does not block the next one', () async {
      final queue = ShotLineRestoreQueue();
      final failed = queue.run(() async => throw StateError('failed'));
      await expectLater(failed, throwsStateError);
      var ran = false;
      await queue.run(() async => ran = true);
      expect(ran, isTrue);
    });
  });

  group('Terrain not loaded', () {
    test('uses the elevation service, then upgrades to map terrain', () async {
      final g = ShotLineGround(45.585, -63.577);
      double? mapValue;
      var serviceCalls = 0;
      Future<void> fill() => g.fill(
        map: (_, _) async => mapValue,
        service: (_, _) async {
          serviceCalls++;
          return 284;
        },
      );

      await fill();
      expect(g.meters, 284);
      expect(g.fromFallback, isTrue);
      expect(g.needsMap, isTrue);

      await fill();
      expect(g.meters, 284);
      expect(serviceCalls, 1);

      mapValue = 286;
      await fill();
      expect(g.meters, 286);
      expect(g.fromFallback, isFalse);
      expect(g.needsMap, isFalse);

      mapValue = 999;
      await fill();
      expect(g.meters, 286);
    });

    test('zero exaggeration uses the elevation service', () async {
      final g = ShotLineGround(45.585, -63.577);
      await g.fill(
        map: (_, _) async => ShotLine3d.trueGroundFromMapQuery(0, 0),
        service: (_, _) async => 284,
      );
      expect(g.meters, 284);
      expect(g.fromFallback, isTrue);
    });

    test('failed lookups keep the line flat and throttle service retries',
        () async {
      final g = ShotLineGround(45.585, -63.577);
      var now = DateTime(2027, 1, 1);
      var serviceCalls = 0;
      double? serviceValue;
      Future<void> fill() => g.fill(
        map: (_, _) async => double.nan,
        service: (_, _) async {
          serviceCalls++;
          return serviceValue;
        },
        now: () => now,
      );

      await fill();
      expect(g.meters, isNull);
      expect(
        ShotLine3d.liftIn3d(
          is3D: true,
          shooterGroundM: g.meters,
          targetGroundM: 100,
        ),
        isFalse,
      );
      await fill();
      expect(serviceCalls, 1);

      now = now.add(ShotLineGround.retryDelay);
      serviceValue = 0;
      await fill();
      expect(serviceCalls, 2);
      expect(g.meters, 0);
    });

    test('non-finite elevations do not lift a line', () {
      expect(
        ShotLine3d.liftIn3d(
          is3D: true,
          shooterGroundM: double.nan,
          targetGroundM: 10,
        ),
        isFalse,
      );
      expect(
        ShotLine3d.liftIn3d(
          is3D: true,
          shooterGroundM: 10,
          targetGroundM: double.infinity,
        ),
        isFalse,
      );
    });
  });

  group('Removing elevated layers', () {
    test('removes the layer before its source and tolerates repeats', () async {
      final layers = <String>{ShotLine3d.layerId};
      final sources = <String>{ShotLine3d.sourceId};
      final calls = <String>[];
      Future<bool> clear() => ShotLine3d.removeElevatedLayers(
        layerExists: (id) async => layers.contains(id),
        removeLayer: (id) async {
          layers.remove(id);
          calls.add('layer');
        },
        sourceExists: (id) async => sources.contains(id),
        removeSource: (id) async {
          sources.remove(id);
          calls.add('source');
        },
      );
      expect(await clear(), isTrue);
      expect(await clear(), isTrue);
      expect(calls, ['layer', 'source']);
      expect(layers, isEmpty);
      expect(sources, isEmpty);
    });

    test('a failed removal is reported and can be retried', () async {
      var fail = true;
      var sourceChecked = false;
      Future<bool> clear() => ShotLine3d.removeElevatedLayers(
        layerExists: (_) async => true,
        removeLayer: (_) async {
          if (fail) throw StateError('style reloading');
        },
        sourceExists: (_) async {
          sourceChecked = true;
          return true;
        },
        removeSource: (_) async {},
      );
      expect(await clear(), isFalse);
      expect(sourceChecked, isTrue);
      fail = false;
      expect(await clear(), isTrue);
    });
  });
}
