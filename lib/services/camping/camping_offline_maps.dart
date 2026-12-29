import 'dart:math' as math;

import '../../models/camping_trip.dart';
import '../offline_region_service.dart';

/// A downloaded offline map region and the area it covers, when known.
class CampingOfflineRegion {
  final String id;
  final bool complete;

  /// [south, west, north, east].
  final List<double>? bounds;

  const CampingOfflineRegion(this.id, {this.complete = true, this.bounds});

  bool covers(double lat, double lon) {
    final b = bounds;
    if (b == null) return false;
    return lat >= b[0] && lat <= b[2] && lon >= b[1] && lon <= b[3];
  }
}

/// Offline map access for a camping trip.
class CampingOfflineMaps {
  final Future<List<CampingOfflineRegion>> Function() load;

  const CampingOfflineMaps(this.load);

  factory CampingOfflineMaps.device() => CampingOfflineMaps(() async {
    final service = OfflineRegionService();
    final regions = await service.listRegions();
    return [
      for (final r in regions)
        CampingOfflineRegion(
          r.id,
          complete: r.isComplete,
          bounds: await service.boundsOf(r.id),
        ),
    ];
  });

  /// The id [OfflineRegionsScreen] gives a region named [name].
  static String regionIdFor(String name) =>
      name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');

  /// Whether a finished region already covers the trip.
  static bool covers(
    CampingTrip trip,
    Iterable<CampingOfflineRegion> regions, {
    List<(double, double)> coords = const [],
  }) {
    final named = regionIdFor(trip.name);
    for (final r in regions) {
      if (!r.complete) continue;
      if (r.id == trip.offlineRegionId) return true;
      if (r.bounds == null && r.id == named) return true;
      if (trip.nights.any((n) => r.covers(n.lat, n.lon))) return true;
      if (trip.nights.isEmpty && coords.any((c) => r.covers(c.$1, c.$2))) {
        return true;
      }
    }
    return false;
  }

  /// Area to download for the trip: everything it shows, padded, and kept
  /// within what one offline region can hold around the first camp.
  static List<double>? boundsFor(List<(double, double)> coords) {
    if (coords.isEmpty) return null;
    var south = 90.0, north = -90.0, west = 180.0, east = -180.0;
    for (final (lat, lon) in coords) {
      south = math.min(south, lat);
      north = math.max(north, lat);
      west = math.min(west, lon);
      east = math.max(east, lon);
    }
    (double, double) span(double lo, double hi, double anchor) {
      lo -= 0.01;
      hi += 0.01;
      var mid = (lo + hi) / 2;
      final half = ((hi - lo) / 2).clamp(0.03, 0.1).toDouble();
      if ((hi - lo) > 0.2) mid = anchor;
      return (mid - half, mid + half);
    }

    final (s, n) = span(south, north, coords.first.$1);
    final (w, e) = span(west, east, coords.first.$2);
    return [s, w, n, e];
  }
}
