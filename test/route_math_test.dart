import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/ballistics/conversions.dart';
import 'package:atlix/models/gpx_route.dart';
import 'package:atlix/services/gpx/route_math.dart';

GpxPoint _p(double lat, double lon, [double? ele]) =>
    GpxPoint(lat: lat, lon: lon, elevationMeters: ele);

void main() {
  group('RouteProfile distance', () {
    test('sums Haversine legs and skips gaps between segments', () {
      final seg1 = [_p(45, -63), _p(45.01, -63), _p(45.02, -63)];
      final seg2 = [_p(46, -63), _p(46.01, -63)];
      final prof = RouteProfile.fromSegments([seg1, seg2]);
      final expected =
          haversineMeters(45, -63, 45.01, -63) +
          haversineMeters(45.01, -63, 45.02, -63) +
          haversineMeters(46, -63, 46.01, -63);
      expect(prof.totalDistanceMeters, closeTo(expected, 1e-6));
      // 0.01 deg of latitude is ~1.11 km.
      expect(prof.totalDistanceMeters, closeTo(3 * 1112, 10));
      expect(prof.distances[3], prof.distances[2]); // gap not counted
      expect(prof.segmentStart, [true, false, false, true, false]);
    });

    test('empty and single-point routes', () {
      final empty = RouteProfile.fromSegments([]);
      expect(empty.totalDistanceMeters, 0);
      expect(empty.progressAt(1, 1), isNull);
      expect(empty.indexAtDistance(5), -1);
      final one = RouteProfile.fromSegments([
        [_p(10, 10, 50)],
      ]);
      expect(one.totalDistanceMeters, 0);
      final pr = one.progressAt(10.001, 10)!;
      expect(pr.distanceToGoMeters, 0);
      expect(pr.offRouteMeters, closeTo(111.3, 1));
    });
  });

  group('RouteProfile elevation', () {
    test('threshold 0 counts every rise and drop exactly', () {
      final prof = RouteProfile.fromSegments([
        [
          _p(0, 0, 100),
          _p(0, 0.001, 110),
          _p(0, 0.002, 105),
          _p(0, 0.003, 120),
          _p(0, 0.004, 90),
        ],
      ], thresholdMeters: 0);
      expect(prof.elevationGainMeters, 25);
      expect(prof.elevationLossMeters, 35);
      expect(prof.minElevationMeters, 90);
      expect(prof.maxElevationMeters, 120);
      expect(prof.cumulativeGain, [0, 10, 10, 25, 25]);
    });

    test('threshold filter ignores jitter but keeps real climbs', () {
      final List<double> jitter = [100.0, 101, 100, 101.5, 100, 101, 100];
      final List<double> climb = [100.0, 102, 104, 106, 108, 110];
      RouteProfile prof(List<double> e) => RouteProfile.fromSegments([
        [for (var i = 0; i < e.length; i++) _p(0, i * 0.001, e[i])],
      ], thresholdMeters: 3);
      expect(prof(jitter).elevationGainMeters, 0);
      expect(prof(jitter).elevationLossMeters, 0);
      // Counted at 104 and 108; the last +2 m stays under the threshold.
      expect(prof(climb).elevationGainMeters, 8);
    });

    test('missing elevation points are skipped; none means no elevation', () {
      final mixed = RouteProfile.fromSegments([
        [_p(0, 0, 100), _p(0, 0.001), _p(0, 0.002, 150)],
      ], thresholdMeters: 0);
      expect(mixed.elevationGainMeters, 50);
      expect(mixed.hasElevation, isTrue);
      final none = RouteProfile.fromSegments([
        [_p(0, 0), _p(0, 0.001)],
      ]);
      expect(none.hasElevation, isFalse);
      expect(none.minElevationMeters, isNull);
      expect(none.progressAt(0, 0)!.remainingGainMeters, isNull);
    });

    test('elevationAt interpolates along distance', () {
      final prof = RouteProfile.fromSegments([
        [_p(0, 0, 100), _p(0, 0.01, 200)],
      ]);
      final half = prof.totalDistanceMeters / 2;
      expect(prof.elevationAt(half), closeTo(150, 1e-9));
      expect(prof.elevationAt(-5), 100);
      expect(prof.elevationAt(1e9), 200);
    });
  });

  group('RouteProfile.progressAt (following)', () {
    // Straight north-south line, 0.02 deg (~2.2 km) long, climbing 0 -> 200 m.
    final prof = RouteProfile.fromSegments([
      [_p(45, -63, 0), _p(45.01, -63, 100), _p(45.02, -63, 200)],
    ], thresholdMeters: 0);

    test('user on the route halfway', () {
      final pr = prof.progressAt(45.01, -63)!;
      expect(pr.offRouteMeters, closeTo(0, 0.01));
      expect(pr.distanceToGoMeters, closeTo(prof.totalDistanceMeters / 2, 0.5));
      expect(pr.remainingGainMeters, 100);
    });

    test('user beside the route projects onto it', () {
      // ~79 m east of the line, a quarter of the way along.
      final pr = prof.progressAt(45.005, -62.999)!;
      expect(pr.offRouteMeters, closeTo(78.8, 1));
      expect(pr.distanceAlongMeters, closeTo(prof.totalDistanceMeters / 4, 1));
    });

    test('before the start and past the end clamp to the ends', () {
      expect(
        prof.progressAt(44.99, -63)!.distanceToGoMeters,
        closeTo(prof.totalDistanceMeters, 0.01),
      );
      final end = prof.progressAt(45.03, -63)!;
      expect(end.distanceToGoMeters, 0);
      expect(end.remainingGainMeters, 0);
    });

    test('does not project across a gap between segments', () {
      final gapped = RouteProfile.fromSegments([
        [_p(0, 0), _p(0, 0.01)],
        [_p(0, 0.03), _p(0, 0.04)],
      ]);
      // Midway in the gap: nearest point is an end, not the gap.
      final pr = gapped.progressAt(0, 0.02)!;
      expect(pr.offRouteMeters, closeTo(1113, 5));
    });

    test('works across the antimeridian', () {
      final dateline = RouteProfile.fromSegments([
        [_p(0, 179.995), _p(0, -179.995)],
      ]);
      expect(dateline.totalDistanceMeters, closeTo(1113, 5));
      final pr = dateline.progressAt(0, 180)!;
      expect(pr.offRouteMeters, closeTo(0, 0.5));
      expect(pr.distanceToGoMeters, closeTo(556, 5));
    });
  });

  test('formatters', () {
    expect(formatRouteDistance(1609.34), '1.0 mi');
    expect(formatRouteDistance(30), '98 ft');
    expect(formatRouteDistance(20000), '12 mi');
    expect(formatRouteElevation(100), '328 ft');
  });
}
