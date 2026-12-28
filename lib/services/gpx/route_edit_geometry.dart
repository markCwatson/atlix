import 'dart:math' as math;

import '../../models/gpx_route.dart';

/// One leg of a route: the straight line between vertex [index] and vertex
/// [index] + 1 of segment [segment] ([GpxRoute.segments]).
class RouteLeg implements Comparable<RouteLeg> {
  final int segment;
  final int index;

  const RouteLeg(this.segment, this.index);

  @override
  int compareTo(RouteLeg other) => segment != other.segment
      ? segment.compareTo(other.segment)
      : index.compareTo(other.index);

  @override
  bool operator ==(Object other) =>
      other is RouteLeg && other.segment == segment && other.index == index;

  @override
  int get hashCode => Object.hash(segment, index);

  @override
  String toString() => 'RouteLeg($segment, $index)';
}

/// A leg found near a tapped spot.
class RouteLegHit {
  final RouteLeg leg;

  /// Distance from the tapped spot to the leg, in the units of the inputs
  /// (screen pixels when the inputs are pixels).
  final double distance;

  /// Where along the leg the closest point lies, 0 at A and 1 at B.
  final double t;

  const RouteLegHit(this.leg, this.distance, this.t);
}

/// A flat point (screen pixels or local meters).
typedef FlatPoint = ({double x, double y});

/// Geometry for editing a saved route by splitting segments.
class RouteEditGeometry {
  RouteEditGeometry._();

  static const _earthRadius = 6371000.0;

  /// Distance from [p] to the segment [a]-[b], and the fraction along it.
  static (double distance, double t) distanceToLeg(
    FlatPoint p,
    FlatPoint a,
    FlatPoint b,
  ) {
    final dx = b.x - a.x, dy = b.y - a.y;
    final len2 = dx * dx + dy * dy;
    var t = len2 == 0 ? 0.0 : ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2;
    t = t.clamp(0.0, 1.0);
    final cx = a.x + dx * t, cy = a.y + dy * t;
    final ex = p.x - cx, ey = p.y - cy;
    return (math.sqrt(ex * ex + ey * ey), t);
  }

  /// The leg of [route] nearest to [tap], within [tolerance] of it, or null.
  ///
  /// [project] maps a route point to the same flat space as [tap] (screen
  /// pixels, so the tolerance is in pixels and does not depend on zoom).
  /// Legs whose segment has fewer than two points do not exist; gaps
  /// between separate segments are never legs.
  static RouteLegHit? nearestLeg(
    GpxRoute route,
    FlatPoint tap,
    FlatPoint Function(GpxPoint p) project, {
    double tolerance = 24,
  }) {
    RouteLegHit? best;
    for (var s = 0; s < route.segments.length; s++) {
      final seg = route.segments[s];
      if (seg.length < 2) continue;
      var a = project(seg[0]);
      for (var i = 0; i + 1 < seg.length; i++) {
        final b = project(seg[i + 1]);
        final (d, t) = distanceToLeg(tap, a, b);
        if (d <= tolerance && (best == null || d < best.distance)) {
          best = RouteLegHit(RouteLeg(s, i), d, t);
        }
        a = b;
      }
    }
    return best;
  }

  /// Great-circle distance in meters.
  static double distanceMeters(GpxPoint a, GpxPoint b) {
    final p1 = a.lat * math.pi / 180, p2 = b.lat * math.pi / 180;
    final dp = p2 - p1;
    final dl = (b.lon - a.lon) * math.pi / 180;
    final h =
        math.sin(dp / 2) * math.sin(dp / 2) +
        math.cos(p1) * math.cos(p2) * math.sin(dl / 2) * math.sin(dl / 2);
    return 2 * _earthRadius * math.asin(math.min(1, math.sqrt(h)));
  }

  /// Elevation for a new vertex C placed between A and B: linear in the
  /// distance walked A -> C -> B. When only one of A or B has an elevation
  /// that one is used; null when neither has one.
  static double? interpolateElevation(GpxPoint a, GpxPoint b, GpxPoint c) {
    final ea = a.elevationMeters, eb = b.elevationMeters;
    if (ea == null && eb == null) return null;
    if (ea == null) return eb;
    if (eb == null) return ea;
    final ac = distanceMeters(a, c), cb = distanceMeters(c, b);
    final total = ac + cb;
    final t = total > 0 ? ac / total : 0.5;
    return ea + (eb - ea) * t;
  }

  /// A copy of [route] with a new vertex at ([lat], [lon]) inserted on
  /// [leg], between its vertices A and B, so the leg A-B becomes A-C-B.
  /// The new vertex gets [elevationMeters], or an elevation interpolated
  /// between A and B when that is null. Returns [route] unchanged when the
  /// leg does not exist.
  static GpxRoute splitLeg(
    GpxRoute route,
    RouteLeg leg, {
    required double lat,
    required double lon,
    double? elevationMeters,
  }) {
    if (leg.segment < 0 || leg.segment >= route.segments.length) return route;
    final seg = route.segments[leg.segment];
    if (leg.index < 0 || leg.index + 1 >= seg.length) return route;
    final a = seg[leg.index], b = seg[leg.index + 1];
    final c = GpxPoint(lat: lat, lon: lon);
    final ele = elevationMeters ?? interpolateElevation(a, b, c);
    final inserted = GpxPoint(lat: lat, lon: lon, elevationMeters: ele);
    final newSeg = [
      ...seg.sublist(0, leg.index + 1),
      inserted,
      ...seg.sublist(leg.index + 1),
    ];
    return route.copyWith(
      segments: [
        for (var s = 0; s < route.segments.length; s++)
          s == leg.segment ? newSeg : route.segments[s],
      ],
    );
  }

  /// The two endpoints (A, B) of [leg], or null when it does not exist.
  static (GpxPoint, GpxPoint)? legEnds(GpxRoute route, RouteLeg leg) {
    if (leg.segment < 0 || leg.segment >= route.segments.length) return null;
    final seg = route.segments[leg.segment];
    if (leg.index < 0 || leg.index + 1 >= seg.length) return null;
    return (seg[leg.index], seg[leg.index + 1]);
  }

  /// Indices (within segment [segment]) of the vertices to draw as dots,
  /// thinned so neighbouring dots are at least [minSpacing] apart in the
  /// projected space. The first and last vertex are always kept, and so is
  /// every index in [keep] (e.g. the selected leg's A and B).
  static List<int> thinnedVertices(
    List<GpxPoint> segment,
    FlatPoint Function(GpxPoint p) project, {
    double minSpacing = 14,
    Set<int> keep = const {},
  }) {
    if (segment.isEmpty) return const [];
    final forced = <int>{0, segment.length - 1, ...keep}
      ..removeWhere((i) => i < 0 || i >= segment.length);
    final out = <int>[];
    FlatPoint? last;
    for (var i = 0; i < segment.length; i++) {
      final p = project(segment[i]);
      if (forced.contains(i)) {
        out.add(i);
        last = p;
        continue;
      }
      if (last != null) {
        final dx = p.x - last.x, dy = p.y - last.y;
        if (dx * dx + dy * dy < minSpacing * minSpacing) continue;
      }
      out.add(i);
      last = p;
    }
    return out;
  }
}
