import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/models/gpx_route.dart';
import 'package:atlix/services/gpx/route_fit.dart';

void main() {
  group('RouteFit', () {
    final route = GpxRoute(
      id: 'r1',
      name: 'Wentworth Ridge Loop',
      importedAt: DateTime(2027, 1, 1),
      segments: const [
        [
          GpxPoint(lat: 45.580, lon: -63.580),
          GpxPoint(lat: 45.590, lon: -63.560),
        ],
      ],
    );

    test('computes bounds and geographic midpoint', () {
      final b = RouteFit.boundsOf(route)!;
      expect(b.south, 45.580);
      expect(b.north, 45.590);
      expect(b.west, -63.580);
      expect(b.east, -63.560);

      final (lat, lon) = RouteFit.centerOf(b);
      expect(lat, closeTo(45.585, 1e-6));
      expect(lon, closeTo(-63.570, 1e-6));
    });

    test('needsRefit detects when camera stayed away from route after pop', () {
      final b = RouteFit.boundsOf(route)!;
      // Camera still in Halifax (44.65, -63.57) while route is in Wentworth (45.585)
      expect(
        RouteFit.needsRefit(camLat: 44.65, camLon: -63.57, bounds: b),
        isTrue,
      );
      // Camera already centered on the route
      expect(
        RouteFit.needsRefit(camLat: 45.585, camLon: -63.570, bounds: b),
        isFalse,
      );
    });
  });
}
