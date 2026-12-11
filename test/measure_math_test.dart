import 'dart:async';

import 'package:atlix/services/measure_controller.dart';
import 'package:atlix/services/measure_math.dart';
import 'package:atlix/services/units.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const a = MeasurePoint(0, 0);
  const north = MeasurePoint(1, 0);
  const east = MeasurePoint(0, 1);

  group('distance', () {
    test('same point is zero', () {
      expect(MeasureMath.distanceMeters(a, a), 0);
    });

    test('one degree of latitude is about 111.2 km', () {
      expect(MeasureMath.distanceMeters(a, north) / 1000, closeTo(111.2, 0.2));
    });

    test('Denver to Boulder is about 39-40 km', () {
      final d = MeasureMath.distanceMeters(
        const MeasurePoint(39.7392, -104.9903),
        const MeasurePoint(40.0150, -105.2705),
      );
      expect(d / 1000, closeTo(39.4, 1.0));
    });

    test('segments and total', () {
      final pts = [a, north, const MeasurePoint(1, 1)];
      final seg = MeasureMath.segmentMeters(pts);
      expect(seg, hasLength(2));
      expect(MeasureMath.totalMeters(pts), closeTo(seg[0] + seg[1], 1e-6));
      expect(MeasureMath.segmentMeters([a]), isEmpty);
      expect(MeasureMath.totalMeters([]), 0);
    });

    test('unit conversions', () {
      expect(MeasureMath.metersToKm(1500), 1.5);
      expect(MeasureMath.metersToMiles(1609.344), closeTo(1, 1e-9));
      expect(MeasureMath.metersToFeet(100), closeTo(328.084, 1e-6));
    });
  });

  group('bearing', () {
    test('cardinal directions', () {
      expect(MeasureMath.bearingDegrees(a, north), closeTo(0, 1e-6));
      expect(MeasureMath.bearingDegrees(a, east), closeTo(90, 1e-6));
      expect(MeasureMath.bearingDegrees(north, a), closeTo(180, 1e-6));
      expect(MeasureMath.bearingDegrees(east, a), closeTo(270, 1e-6));
    });

    test('formatted with degrees and cardinal', () {
      expect(MeasureMath.formatBearing(45), '45° NE');
      expect(MeasureMath.formatBearing(359.7), '0° N');
      expect(MeasureMath.formatBearing(225), '225° SW');
    });
  });

  group('elevation gain/loss', () {
    test('sums climbs and descents', () {
      final c = MeasureMath.elevationChange([100, 150, 120, 200])!;
      expect(c.gainMeters, 130);
      expect(c.lossMeters, 30);
    });

    test('flat route has zero gain and loss', () {
      final c = MeasureMath.elevationChange([50, 50])!;
      expect(c.gainMeters, 0);
      expect(c.lossMeters, 0);
    });

    test('threshold ignores small noise', () {
      final c = MeasureMath.elevationChange([
        100,
        101,
        100,
        110,
      ], thresholdMeters: 2)!;
      expect(c.gainMeters, 10);
      expect(c.lossMeters, 0);
    });

    test('unknown elevation (offline) gives null, not zero', () {
      expect(MeasureMath.elevationChange([100, null, 120]), isNull);
      expect(MeasureMath.elevationChange([100]), isNull);
    });
  });

  group('formatting (via Units)', () {
    test('distance follows the chosen system', () {
      expect(Units.metric.distance(350, precise: true), '350 m');
      expect(Units.metric.distance(1609.344, precise: true), '1.61 km');
      expect(Units.metric.distance(0, precise: true), '0 m');
      expect(Units.imperial.distance(350, precise: true), '0.22 mi');
      expect(Units.imperial.distance(1609.344, precise: true), '1.00 mi');
      expect(Units.imperial.distance(0, precise: true), '0 ft');
    });

    test('elevation follows the chosen system', () {
      expect(Units.imperial.elevation(120), '394 ft');
      expect(Units.metric.elevation(120), '120 m');
    });
  });

  group('MeasureController', () {
    test('ignores taps until started, then tracks points', () {
      final c = MeasureController(elevationLookup: (_, _) async => 10);
      c.addPoint(0, 0);
      expect(c.points, isEmpty);
      c.start();
      expect(c.active, isTrue);
      c.addPoint(0, 0);
      c.addPoint(1, 0);
      expect(c.points, hasLength(2));
      expect(c.totalMeters / 1000, closeTo(111.2, 0.2));
      expect(c.lastSegmentMeters, closeTo(c.totalMeters, 1e-6));
      expect(c.lastBearingDegrees, closeTo(0, 1e-6));
      c.dispose();
    });

    test('elevation ready after lookups complete', () async {
      final elev = {0.0: 100.0, 1.0: 160.0, 2.0: 130.0};
      final c = MeasureController(elevationLookup: (lat, _) async => elev[lat]);
      c.start();
      c.addPoint(0, 0);
      c.addPoint(1, 0);
      c.addPoint(2, 0);
      expect(c.elevationStatus, MeasureElevationStatus.loading);
      await pumpEventQueue();
      expect(c.elevationStatus, MeasureElevationStatus.ready);
      expect(c.elevationChange!.gainMeters, 60);
      expect(c.elevationChange!.lossMeters, 30);
      c.dispose();
    });

    test('offline lookup falls back to distance only', () async {
      final c = MeasureController(elevationLookup: (_, _) async => null);
      c.start();
      c.addPoint(0, 0);
      c.addPoint(0, 1);
      await pumpEventQueue();
      expect(c.elevationStatus, MeasureElevationStatus.unavailable);
      expect(c.elevationChange, isNull);
      expect(c.totalMeters, greaterThan(0));
      expect(c.lastBearingDegrees, closeTo(90, 1e-6));
      c.dispose();
    });

    test(
      'throwing lookup and missing lookup are treated as unavailable',
      () async {
        final c = MeasureController(
          elevationLookup: (_, _) async => throw Exception('offline'),
        );
        c.start();
        c.addPoint(0, 0);
        c.addPoint(0, 1);
        await pumpEventQueue();
        expect(c.elevationStatus, MeasureElevationStatus.unavailable);
        c.dispose();

        final none = MeasureController();
        none.start();
        none.addPoint(0, 0);
        none.addPoint(0, 1);
        await pumpEventQueue();
        expect(none.elevationStatus, MeasureElevationStatus.unavailable);
        none.dispose();
      },
    );

    test(
      'undo removes the last point and ignores its late elevation',
      () async {
        final pending = <Completer<double?>>[];
        final c = MeasureController(
          elevationLookup: (_, _) {
            final done = Completer<double?>();
            pending.add(done);
            return done.future;
          },
        );
        c.start();
        c.addPoint(0, 0);
        c.addPoint(1, 0);
        c.addPoint(2, 0);
        c.undo();
        expect(c.points, hasLength(2));
        pending[2].complete(999); // removed point
        pending[0].complete(10);
        pending[1].complete(20);
        await pumpEventQueue();
        expect(c.elevations, [10, 20]);
        expect(c.elevationChange!.gainMeters, 10);
        c.dispose();
      },
    );

    test('clear keeps the mode on; stop leaves it', () {
      final c = MeasureController(elevationLookup: (_, _) async => 0);
      c.start();
      c.addPoint(0, 0);
      c.addPoint(1, 1);
      c.clear();
      expect(c.points, isEmpty);
      expect(c.active, isTrue);
      expect(c.canUndo, isFalse);
      expect(c.elevationStatus, MeasureElevationStatus.none);
      c.addPoint(0, 0);
      c.stop();
      expect(c.active, isFalse);
      expect(c.points, isEmpty);
      c.undo(); // no-op on empty
      c.dispose();
    });

    test('notifies listeners on changes', () {
      final c = MeasureController(elevationLookup: (_, _) async => 0);
      var calls = 0;
      c.addListener(() => calls++);
      c.start();
      c.addPoint(0, 0);
      c.undo();
      expect(calls, 3);
      c.dispose();
    });
  });
}
