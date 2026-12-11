import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/models/gpx_route.dart';
import 'package:atlix/services/gpx/route_corridor.dart';

GpxRoute _route(List<(double, double)> pts) => GpxRoute(
  id: 'r',
  name: 'r',
  importedAt: DateTime(2024),
  segments: [
    [for (final (lat, lon) in pts) GpxPoint(lat: lat, lon: lon)],
  ],
);

void main() {
  group('RouteCorridor.paddedBounds', () {
    test('pads latitude by meters and longitude scaled by latitude', () {
      final b = RouteCorridor.paddedBounds([
        (45.0, -63.0),
        (45.1, -62.9),
      ], paddingMeters: 1113.2).single;
      expect(b.south, closeTo(45.0 - 0.01, 1e-6));
      expect(b.north, closeTo(45.1 + 0.01, 1e-6));
      final dLon = 0.01 / math.cos(45.11 * math.pi / 180);
      expect(b.west, closeTo(-63.0 - dLon, 1e-6));
      expect(b.east, closeTo(-62.9 + dLon, 1e-6));
    });

    test('single point with zero padding is a point box', () {
      final b = RouteCorridor.paddedBounds([(10.0, 20.0)], paddingMeters: 0);
      expect(b.single.toList(), [10.0, 20.0, 10.0, 20.0]);
      expect(RouteCorridor.paddedBounds([]), isEmpty);
    });

    test('negative padding is treated as zero', () {
      final b = RouteCorridor.paddedBounds([(1.0, 2.0)], paddingMeters: -50);
      expect(b.single.toList(), [1.0, 2.0, 1.0, 2.0]);
    });

    test('high latitudes widen longitude padding and clamp to Mercator', () {
      final b = RouteCorridor.paddedBounds([
        (84.99, 0.0),
      ], paddingMeters: 10000).single;
      expect(b.north, RouteCorridor.maxLat);
      // cos is capped at 85 deg, so the lon pad stays finite.
      final dLon = 10000 / (111320 * math.cos(85 * math.pi / 180));
      expect(b.east, closeTo(dLon, 1e-6));
      expect(b.east.isFinite, isTrue);
    });

    test('splits a route that crosses the antimeridian', () {
      final boxes = RouteCorridor.paddedBounds([
        (0.0, 179.99),
        (0.0, -179.99),
      ], paddingMeters: 0);
      expect(boxes, hasLength(2));
      expect(boxes[0].west, closeTo(179.99, 1e-9));
      expect(boxes[0].east, 180);
      expect(boxes[1].west, -180);
      expect(boxes[1].east, closeTo(-179.99, 1e-9));
    });

    test('padding that pushes past 180 also splits', () {
      final boxes = RouteCorridor.paddedBounds([
        (0.0, 179.999),
      ], paddingMeters: 1000);
      expect(boxes, hasLength(2));
      expect(boxes.every((b) => b.west <= b.east), isTrue);
    });
  });

  group('RouteCorridor.corridor', () {
    test('long diagonal route becomes a chain of small boxes', () {
      // ~22 km diagonal.
      final pts = [
        for (var i = 0; i <= 20; i++) (45.0 + i * 0.007, -63.0 + i * 0.01),
      ];
      final route = _route(pts);
      final boxes = RouteCorridor.corridor(route, chunkMeters: 3000);
      expect(boxes.length, greaterThan(4));
      // Every route point is inside some box.
      for (final (lat, lon) in pts) {
        expect(
          boxes.any(
            (b) =>
                lat >= b.south &&
                lat <= b.north &&
                lon >= b.west &&
                lon <= b.east,
          ),
          isTrue,
        );
      }
      // Corridor needs far fewer tiles than the whole bounding box.
      final full = RouteCorridor.routeBounds(route);
      expect(
        RouteCorridor.estimateTiles(boxes, 10, 16),
        lessThan(RouteCorridor.estimateTiles(full, 10, 16)),
      );
    });

    test('a one-point route still gives one box', () {
      final boxes = RouteCorridor.corridor(_route([(45.0, -63.0)]));
      expect(boxes, hasLength(1));
      expect(boxes.single.north, greaterThan(45.0));
    });

    test('geometry is a closed MultiPolygon', () {
      final g = RouteCorridor.geometry(const [
        GeoBounds(south: 1, west: 2, north: 3, east: 4),
      ]);
      expect(g['type'], 'MultiPolygon');
      final ring = ((g['coordinates'] as List)[0] as List)[0] as List;
      expect(ring.first, ring.last);
      expect(ring, hasLength(5));
    });
  });

  group('tile budget', () {
    test('estimateTiles counts tiles per zoom', () {
      // A box inside one z10 tile is 1 tile at z10.
      const tiny = GeoBounds(
        south: 45.0,
        west: -63.0,
        north: 45.001,
        east: -62.999,
      );
      expect(RouteCorridor.estimateTiles([tiny], 10, 10), 1);
      expect(
        RouteCorridor.estimateTiles([tiny], 10, 12),
        greaterThanOrEqualTo(3),
      );
    });

    test('chooseMaxZoom keeps short routes at 16 and drops for long ones', () {
      final short = RouteCorridor.corridor(
        _route([(45.0, -63.0), (45.02, -63.0)]),
      );
      expect(RouteCorridor.chooseMaxZoom(short), 16);

      final long = RouteCorridor.corridor(
        _route([for (var i = 0; i <= 200; i++) (45.0 + i * 0.01, -63.0)]),
      );
      final z = RouteCorridor.chooseMaxZoom(long);
      expect(z, isNotNull);
      expect(z, lessThan(16));
      expect(
        RouteCorridor.estimateTiles(long, 10, z!),
        lessThanOrEqualTo(5000),
      );

      final huge = [
        const GeoBounds(south: 40, west: -70, north: 50, east: -60),
      ];
      expect(RouteCorridor.chooseMaxZoom(huge), isNull);
      expect(RouteCorridor.chooseMaxZoom(const []), isNull);
    });
  });
}
