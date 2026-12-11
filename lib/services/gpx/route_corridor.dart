import 'dart:math' as math;

import '../../ballistics/conversions.dart' show haversineMeters;
import '../../models/gpx_route.dart';

/// A lat/lon box. West is always <= east (boxes never cross the
/// antimeridian; a crossing area is split into two boxes).
class GeoBounds {
  final double south;
  final double west;
  final double north;
  final double east;

  const GeoBounds({
    required this.south,
    required this.west,
    required this.north,
    required this.east,
  });

  /// `[south, west, north, east]`, the order [OfflineRegionService] uses.
  List<double> toList() => [south, west, north, east];

  @override
  String toString() => 'GeoBounds($south, $west, $north, $east)';
}

/// Bounding boxes and tile maths for "download offline map along route".
class RouteCorridor {
  const RouteCorridor._();

  /// Web Mercator's latitude limit; Mapbox has no tiles beyond it.
  static const maxLat = 85.05112878;

  static const _mPerDegLat = 111320.0;

  /// The box around [points] grown by [paddingMeters] on every side.
  ///
  /// Longitude padding is scaled by the cosine of the most poleward
  /// latitude, so the padding is at least [paddingMeters] everywhere in the
  /// box. Routes crossing the antimeridian come back as two boxes.
  static List<GeoBounds> paddedBounds(
    List<(double lat, double lon)> points, {
    double paddingMeters = 1000,
  }) {
    if (points.isEmpty) return const [];
    // Unwrap longitudes relative to the first point so a route that steps
    // from 179.9 to -179.9 is 0.2 degrees wide, not 359.8.
    var prevLon = points.first.$2;
    var unwrapped = prevLon;
    var west = unwrapped, east = unwrapped;
    var south = points.first.$1, north = points.first.$1;
    for (final (lat, lon) in points.skip(1)) {
      var d = lon - prevLon;
      if (d > 180) d -= 360;
      if (d < -180) d += 360;
      unwrapped += d;
      prevLon = lon;
      west = math.min(west, unwrapped);
      east = math.max(east, unwrapped);
      south = math.min(south, lat);
      north = math.max(north, lat);
    }

    final pad = math.max(0.0, paddingMeters);
    final dLat = pad / _mPerDegLat;
    south = math.max(-maxLat, south - dLat);
    north = math.min(maxLat, north + dLat);
    final poleward = math.min(85.0, math.max(south.abs(), north.abs()));
    final dLon = pad / (_mPerDegLat * math.cos(poleward * math.pi / 180));
    west -= dLon;
    east += dLon;

    if (east - west >= 360) {
      return [GeoBounds(south: south, west: -180, north: north, east: 180)];
    }
    // Shift so west is in [-180, 180).
    while (west < -180) {
      west += 360;
      east += 360;
    }
    while (west >= 180) {
      west -= 360;
      east -= 360;
    }
    if (east <= 180) {
      return [GeoBounds(south: south, west: west, north: north, east: east)];
    }
    return [
      GeoBounds(south: south, west: west, north: north, east: 180),
      GeoBounds(south: south, west: -180, north: north, east: east - 360),
    ];
  }

  /// One overall padded box for the whole route.
  static List<GeoBounds> routeBounds(
    GpxRoute route, {
    double paddingMeters = 1000,
  }) => paddedBounds([
    for (final p in route.points) (p.lat, p.lon),
  ], paddingMeters: paddingMeters);

  /// A corridor of small padded boxes that follows the route.
  ///
  /// Each segment is cut into pieces of about [chunkMeters]; every piece
  /// gets its own padded box (pieces share their end points so there are no
  /// gaps). A long diagonal route then downloads a band along the trail
  /// instead of its whole bounding box.
  static List<GeoBounds> corridor(
    GpxRoute route, {
    double paddingMeters = 1000,
    double chunkMeters = 3000,
  }) {
    final boxes = <GeoBounds>[];
    for (final seg in route.segments) {
      if (seg.isEmpty) continue;
      var chunk = <(double, double)>[(seg.first.lat, seg.first.lon)];
      var len = 0.0;
      for (var i = 1; i < seg.length; i++) {
        final a = seg[i - 1], b = seg[i];
        len += haversineMeters(a.lat, a.lon, b.lat, b.lon);
        chunk.add((b.lat, b.lon));
        if (len >= chunkMeters) {
          boxes.addAll(paddedBounds(chunk, paddingMeters: paddingMeters));
          chunk = [(b.lat, b.lon)];
          len = 0;
        }
      }
      if (chunk.length > 1 || boxes.isEmpty) {
        boxes.addAll(paddedBounds(chunk, paddingMeters: paddingMeters));
      }
    }
    return boxes;
  }

  /// GeoJSON MultiPolygon covering [boxes], for a TileStore region.
  static Map<String, Object?> geometry(List<GeoBounds> boxes) => {
    'type': 'MultiPolygon',
    'coordinates': [
      for (final b in boxes)
        [
          [
            [b.west, b.south],
            [b.east, b.south],
            [b.east, b.north],
            [b.west, b.north],
            [b.west, b.south],
          ],
        ],
    ],
  };

  /// Tiles needed for [boxes] over zooms [minZoom]..[maxZoom]. Overlapping
  /// boxes are counted twice, so this errs high (the safe side for quota).
  static int estimateTiles(List<GeoBounds> boxes, int minZoom, int maxZoom) {
    var total = 0;
    for (var z = minZoom; z <= maxZoom; z++) {
      for (final b in boxes) {
        final x0 = _tileX(b.west, z), x1 = _tileX(b.east, z);
        final y0 = _tileY(b.north, z), y1 = _tileY(b.south, z);
        total += (x1 - x0 + 1) * (y1 - y0 + 1);
      }
    }
    return total;
  }

  /// Highest max zoom (from [preferredMaxZoom] down to [lowestMaxZoom]) that
  /// keeps the download under [tileBudget] tiles, or null when even
  /// [lowestMaxZoom] is too big. The budget stays below Mapbox's 6,000-tile
  /// device limit.
  static int? chooseMaxZoom(
    List<GeoBounds> boxes, {
    int minZoom = 10,
    int preferredMaxZoom = 16,
    int lowestMaxZoom = 13,
    int tileBudget = 5000,
  }) {
    if (boxes.isEmpty) return null;
    for (var z = preferredMaxZoom; z >= lowestMaxZoom; z--) {
      if (estimateTiles(boxes, minZoom, z) <= tileBudget) return z;
    }
    return null;
  }

  static int _tileX(double lon, int z) {
    final n = 1 << z;
    return ((lon + 180) / 360 * n).floor().clamp(0, n - 1);
  }

  static int _tileY(double lat, int z) {
    final n = 1 << z;
    final r = lat.clamp(-maxLat, maxLat) * math.pi / 180;
    final y = (1 - math.log(math.tan(r) + 1 / math.cos(r)) / math.pi) / 2 * n;
    return y.floor().clamp(0, n - 1);
  }
}
