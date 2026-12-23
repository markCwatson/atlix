import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

/// Offline GPS → US state / Canadian province lookup.
///
/// Uses simplified state/province boundaries (Natural Earth 1:10m, public
/// domain, simplified to ~1 km) bundled as `assets/models/region_polygons.bin`
/// (built by tools/build_region_polygons.py). Points outside every boundary
/// (e.g. just offshore) fall back to the nearest boundary within
/// [_maxFallbackDeg]. Replaces the old bounding-box table, which mis-assigned
/// ~20% of locations because the boxes overlap (e.g. NY/MN/WI → ON).
class RegionLookup {
  static const String _asset = 'assets/models/region_polygons.bin';

  /// Max distance (degrees) for the nearest-boundary fallback.
  static const double _maxFallbackDeg = 0.5;

  static Map<String, List<Float64List>>? _polygons;

  /// Load the boundary asset. Optional — [lookup] loads it on first use.
  static Future<void> init() async {
    if (_polygons != null) return;
    try {
      final data = await rootBundle.load(_asset);
      _polygons = decodeRegionPolygons(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
      debugPrint('[RegionLookup] Loaded ${_polygons!.length} region boundaries');
    } catch (e) {
      debugPrint('[RegionLookup] Boundaries not available: $e');
    }
  }

  /// Load boundaries from raw bytes (used by tests).
  static void loadFromBytes(Uint8List bytes) {
    _polygons = decodeRegionPolygons(bytes);
  }

  /// Whether the boundary polygons are loaded.
  static bool get isLoaded => _polygons != null;

  /// Loaded boundary polygons by region code (includes `DC`), or null.
  static Map<String, List<Float64List>>? get polygonsForTesting => _polygons;

  /// Returns the state/province code for the given coordinates, or null
  /// if outside US/Canada or if the boundary asset is not loaded.
  static String? lookup(double lat, double lon) {
    final polys = _polygons;
    if (polys == null) return null;

    for (final entry in polys.entries) {
      for (final ring in entry.value) {
        if (_pointInRing(lon, lat, ring)) return _mapCode(entry.key);
      }
    }

    // Nearest-boundary fallback
    final kx = cos(lat * pi / 180);
    var bestDist = double.infinity;
    String? best;
    for (final entry in polys.entries) {
      for (final ring in entry.value) {
        final n = ring.length ~/ 2;
        for (int i = 0; i < n; i++) {
          final j = (i + 1) % n;
          final d = _segDist(
            lon * kx,
            lat,
            ring[2 * i] * kx,
            ring[2 * i + 1],
            ring[2 * j] * kx,
            ring[2 * j + 1],
          );
          if (d < bestDist) {
            bestDist = d;
            best = entry.key;
          }
        }
      }
    }
    return bestDist <= _maxFallbackDeg ? _mapCode(best!) : null;
  }

  /// DC is not one of the 63 regions in plant_metadata.json; treat it as MD.
  static String _mapCode(String code) => code == 'DC' ? 'MD' : code;

  static bool _pointInRing(double x, double y, Float64List ring) {
    final n = ring.length ~/ 2;
    var inside = false;
    var j = n - 1;
    for (int i = 0; i < n; i++) {
      final xi = ring[2 * i], yi = ring[2 * i + 1];
      final xj = ring[2 * j], yj = ring[2 * j + 1];
      if ((yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi) {
        inside = !inside;
      }
      j = i;
    }
    return inside;
  }

  static double _segDist(
    double px,
    double py,
    double ax,
    double ay,
    double bx,
    double by,
  ) {
    final dx = bx - ax, dy = by - ay;
    final l2 = dx * dx + dy * dy;
    var t = l2 == 0 ? 0.0 : ((px - ax) * dx + (py - ay) * dy) / l2;
    t = t.clamp(0.0, 1.0);
    final qx = ax + t * dx, qy = ay + t * dy;
    return sqrt((px - qx) * (px - qx) + (py - qy) * (py - qy));
  }
}

/// Decode the binary boundary table (format documented in
/// tools/build_region_polygons.py). Rings are flat [lon, lat, lon, lat, ...].
Map<String, List<Float64List>> decodeRegionPolygons(Uint8List bytes) {
  final bd = ByteData.sublistView(bytes);
  if (bytes.length < 8 ||
      String.fromCharCodes(bytes.sublist(0, 4)) != 'ARPG') {
    throw const FormatException('Not a region polygon file');
  }
  final nRegions = bd.getUint16(6, Endian.little);
  var o = 8;
  final result = <String, List<Float64List>>{};
  for (int r = 0; r < nRegions; r++) {
    final code = String.fromCharCodes(bytes.sublist(o, o + 2));
    final nRings = bd.getUint16(o + 2, Endian.little);
    o += 4;
    final rings = <Float64List>[];
    for (int k = 0; k < nRings; k++) {
      final nPoints = bd.getUint32(o, Endian.little);
      o += 4;
      final ring = Float64List(nPoints * 2);
      var px = 0, py = 0;
      for (int p = 0; p < nPoints; p++) {
        var dx = bd.getInt8(o), dy = bd.getInt8(o + 1);
        o += 2;
        if (dx == -128 || dy == -128) {
          dx = bd.getInt16(o, Endian.little);
          dy = bd.getInt16(o + 2, Endian.little);
          o += 4;
          if (dx == -32768 || dy == -32768) {
            dx = bd.getInt32(o, Endian.little);
            dy = bd.getInt32(o + 4, Endian.little);
            o += 8;
          }
        }
        px += dx;
        py += dy;
        ring[2 * p] = px / 1000.0;
        ring[2 * p + 1] = py / 1000.0;
      }
      rings.add(ring);
    }
    result[code] = rings;
  }
  return result;
}
