import 'dart:math' as math;

import '../../ballistics/conversions.dart' show haversineMeters;
import '../../models/gpx_route.dart';

/// Where the user is relative to a route while following it.
class RouteProgress {
  /// Distance along the route to the closest point on it, in meters.
  final double distanceAlongMeters;

  /// Distance left to the end of the route, in meters.
  final double distanceToGoMeters;

  /// Straight-line distance from the user to the route, in meters.
  final double offRouteMeters;

  /// Elevation gain still ahead, in meters (null without elevation data).
  final double? remainingGainMeters;

  const RouteProgress({
    required this.distanceAlongMeters,
    required this.distanceToGoMeters,
    required this.offRouteMeters,
    this.remainingGainMeters,
  });
}

/// Distance and elevation figures for a route, plus projection of a GPS
/// position onto it.
///
/// Distances are Haversine sums within each segment; the gap between two
/// segments is not counted. Elevation gain/loss uses a threshold filter: a
/// climb or descent is only counted once the elevation has moved at least
/// [thresholdMeters] from the last counted level, which removes GPS/DEM
/// jitter without hiding real climbs. With a threshold of 0 it is the exact
/// sum of every rise and drop.
class RouteProfile {
  /// All points, segments joined end to end.
  final List<GpxPoint> points;

  /// Cumulative distance in meters at each point (same length as [points]).
  final List<double> distances;

  /// Cumulative counted gain in meters up to each point.
  final List<double> cumulativeGain;

  /// True for a point that starts a new segment (not joined to the previous).
  final List<bool> segmentStart;

  final double totalDistanceMeters;
  final double elevationGainMeters;
  final double elevationLossMeters;
  final double? minElevationMeters;
  final double? maxElevationMeters;
  final double thresholdMeters;

  const RouteProfile._({
    required this.points,
    required this.distances,
    required this.cumulativeGain,
    required this.segmentStart,
    required this.totalDistanceMeters,
    required this.elevationGainMeters,
    required this.elevationLossMeters,
    required this.minElevationMeters,
    required this.maxElevationMeters,
    required this.thresholdMeters,
  });

  bool get hasElevation => minElevationMeters != null;

  factory RouteProfile.fromRoute(
    GpxRoute route, {
    double thresholdMeters = 3,
  }) => RouteProfile.fromSegments(
    route.segments,
    thresholdMeters: thresholdMeters,
  );

  factory RouteProfile.fromSegments(
    List<List<GpxPoint>> segments, {
    double thresholdMeters = 3,
  }) {
    final points = <GpxPoint>[];
    final distances = <double>[];
    final starts = <bool>[];
    var total = 0.0;
    for (final seg in segments) {
      for (var i = 0; i < seg.length; i++) {
        final p = seg[i];
        if (i > 0) {
          final q = seg[i - 1];
          total += haversineMeters(q.lat, q.lon, p.lat, p.lon);
        }
        points.add(p);
        distances.add(total);
        starts.add(i == 0);
      }
    }

    final cumGain = List<double>.filled(points.length, 0);
    var gain = 0.0, loss = 0.0;
    double? anchor, minE, maxE;
    for (var i = 0; i < points.length; i++) {
      final e = points[i].elevationMeters;
      if (e != null) {
        minE = minE == null ? e : math.min(minE, e);
        maxE = maxE == null ? e : math.max(maxE, e);
        if (anchor == null) {
          anchor = e;
        } else {
          final d = e - anchor;
          if (d > 0 && d >= thresholdMeters) {
            gain += d;
            anchor = e;
          } else if (d < 0 && -d >= thresholdMeters) {
            loss += -d;
            anchor = e;
          }
        }
      }
      cumGain[i] = gain;
    }

    return RouteProfile._(
      points: points,
      distances: distances,
      cumulativeGain: cumGain,
      segmentStart: starts,
      totalDistanceMeters: total,
      elevationGainMeters: gain,
      elevationLossMeters: loss,
      minElevationMeters: minE,
      maxElevationMeters: maxE,
      thresholdMeters: thresholdMeters,
    );
  }

  /// Index of the last point at or before [distanceMeters] along the route.
  int indexAtDistance(double distanceMeters) {
    if (points.isEmpty) return -1;
    var lo = 0, hi = distances.length - 1;
    if (distanceMeters <= distances.first) return 0;
    if (distanceMeters >= distances.last) return hi;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (distances[mid] <= distanceMeters) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  /// Elevation interpolated at [distanceMeters], or null when unknown.
  double? elevationAt(double distanceMeters) {
    final i = indexAtDistance(distanceMeters);
    if (i < 0) return null;
    final a = points[i].elevationMeters;
    if (i + 1 >= points.length) return a;
    final b = points[i + 1].elevationMeters;
    if (a == null || b == null) return a ?? b;
    final span = distances[i + 1] - distances[i];
    if (span <= 0) return a;
    final t = ((distanceMeters - distances[i]) / span).clamp(0.0, 1.0);
    return a + (b - a) * t;
  }

  /// Projects ([lat], [lon]) onto the closest leg of the route.
  ///
  /// Uses a local flat-earth approximation around the user, which is
  /// accurate to well under a meter at hiking distances. Returns null for an
  /// empty route.
  RouteProgress? progressAt(double lat, double lon) {
    if (points.isEmpty) return null;
    const mPerDeg = 111320.0;
    final cosLat = math.cos(lat * math.pi / 180);
    double x(GpxPoint p) => _wrapLon(p.lon - lon) * mPerDeg * cosLat;
    double y(GpxPoint p) => (p.lat - lat) * mPerDeg;

    var bestDist = double.infinity;
    var bestAlong = 0.0;
    var bestIndex = 0;

    if (points.length == 1) {
      bestDist = math.sqrt(
        math.pow(x(points[0]), 2) + math.pow(y(points[0]), 2),
      );
    }
    for (var i = 0; i + 1 < points.length; i++) {
      if (segmentStart[i + 1]) continue; // no leg across a segment gap
      final ax = x(points[i]), ay = y(points[i]);
      final bx = x(points[i + 1]), by = y(points[i + 1]);
      final dx = bx - ax, dy = by - ay;
      final len2 = dx * dx + dy * dy;
      var t = len2 == 0 ? 0.0 : -(ax * dx + ay * dy) / len2;
      t = t.clamp(0.0, 1.0);
      final px = ax + dx * t, py = ay + dy * t;
      final d = math.sqrt(px * px + py * py);
      if (d < bestDist) {
        bestDist = d;
        bestAlong = distances[i] + (distances[i + 1] - distances[i]) * t;
        bestIndex = t >= 1 ? i + 1 : i;
      }
    }
    // Single-point segments are not covered by any leg.
    for (var i = 0; i < points.length; i++) {
      final isolated =
          segmentStart[i] && (i + 1 >= points.length || segmentStart[i + 1]);
      if (!isolated || points.length == 1) continue;
      final d = math.sqrt(
        math.pow(x(points[i]), 2) + math.pow(y(points[i]), 2),
      );
      if (d < bestDist) {
        bestDist = d;
        bestAlong = distances[i];
        bestIndex = i;
      }
    }

    return RouteProgress(
      distanceAlongMeters: bestAlong,
      distanceToGoMeters: math.max(0, totalDistanceMeters - bestAlong),
      offRouteMeters: bestDist,
      remainingGainMeters: hasElevation
          ? math.max(0, elevationGainMeters - cumulativeGain[bestIndex])
          : null,
    );
  }

  static double _wrapLon(double d) {
    var v = d;
    while (v > 180) {
      v -= 360;
    }
    while (v < -180) {
      v += 360;
    }
    return v;
  }
}

/// Short distance label in miles (or feet under 0.1 mi), matching the
/// app's hike screens.
String formatRouteDistance(double meters) {
  final mi = meters * 0.000621371;
  if (mi >= 0.1) return '${mi.toStringAsFixed(mi >= 10 ? 0 : 1)} mi';
  return '${(meters * 3.28084).round()} ft';
}

/// Elevation label in feet.
String formatRouteElevation(double meters) =>
    '${(meters * 3.28084).round()} ft';
