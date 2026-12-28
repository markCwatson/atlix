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

/// One vertex of a route: point [index] of segment [segment]
/// ([GpxRoute.segments]).
class RouteVertex implements Comparable<RouteVertex> {
  final int segment;
  final int index;

  const RouteVertex(this.segment, this.index);

  @override
  int compareTo(RouteVertex other) => segment != other.segment
      ? segment.compareTo(other.segment)
      : index.compareTo(other.index);

  @override
  bool operator ==(Object other) =>
      other is RouteVertex && other.segment == segment && other.index == index;

  @override
  int get hashCode => Object.hash(segment, index);

  @override
  String toString() => 'RouteVertex($segment, $index)';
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

/// A vertex found near a tapped spot.
class RouteVertexHit {
  final RouteVertex vertex;

  /// Distance from the tapped spot to the vertex, in logical pixels.
  final double distance;

  const RouteVertexHit(this.vertex, this.distance);
}

/// A flat point (screen pixels or local meters).
typedef FlatPoint = ({double x, double y});

/// Geometry for editing a saved route (splitting segments and moving vertices).
class RouteEditGeometry {
  RouteEditGeometry._();

  static const _earthRadius = 6371000.0;

  /// Whether [p] is a usable screen coordinate from Mapbox.
  ///
  /// Mapbox Core returns `(-1, -1)` (or null / non-finite values) for
  /// coordinates that are off-screen or behind the camera.
  static bool isValidScreenPoint(FlatPoint? p) {
    if (p == null) return false;
    if (!p.x.isFinite || !p.y.isFinite) return false;
    if (p.x == -1.0 && p.y == -1.0) return false;
    return true;
  }

  /// Projects [p] to Web Mercator logical pixels at Mapbox [zoom] (512 px tile).
  ///
  /// Used as a reliable fallback when one or both endpoints of a segment are
  /// off-screen so `pixelsForCoordinates` returns `(-1, -1)`.
  static FlatPoint mercatorPixel(GpxPoint p, double zoom) {
    final world = 512.0 * math.pow(2.0, zoom);
    final x = (p.lon + 180.0) / 360.0 * world;
    final latRad = p.lat.clamp(-85.05112878, 85.05112878) * math.pi / 180.0;
    final y =
        (1.0 - math.log(math.tan(latRad) + 1.0 / math.cos(latRad)) / math.pi) /
        2.0 *
        world;
    return (x: x, y: y);
  }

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

  /// Distance between two flat points.
  static double distanceBetween(FlatPoint a, FlatPoint b) {
    final dx = a.x - b.x, dy = a.y - b.y;
    return math.sqrt(dx * dx + dy * dy);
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

  /// Nearest leg using screen coordinates when both endpoints are valid on
  /// screen, falling back to Web Mercator logical pixels at [zoom] whenever
  /// either endpoint is off-screen or unprojectable (`null` or `(-1, -1)`).
  static RouteLegHit? nearestLegHybrid(
    GpxRoute route, {
    required FlatPoint tapScreen,
    required GpxPoint tapGeo,
    required double zoom,
    required FlatPoint? Function(int segment, int index) screenProject,
    double tolerance = 34,
  }) {
    final tapMerc = mercatorPixel(tapGeo, zoom);
    RouteLegHit? best;
    for (var s = 0; s < route.segments.length; s++) {
      final seg = route.segments[s];
      if (seg.length < 2) continue;
      var sa = screenProject(s, 0);
      var ma = mercatorPixel(seg[0], zoom);
      for (var i = 0; i + 1 < seg.length; i++) {
        final sb = screenProject(s, i + 1);
        final mb = mercatorPixel(seg[i + 1], zoom);
        final (d, t) = (isValidScreenPoint(sa) && isValidScreenPoint(sb))
            ? distanceToLeg(tapScreen, sa!, sb!)
            : distanceToLeg(tapMerc, ma, mb);
        if (d <= tolerance && (best == null || d < best.distance)) {
          best = RouteLegHit(RouteLeg(s, i), d, t);
        }
        sa = sb;
        ma = mb;
      }
    }
    return best;
  }

  /// Nearest vertex of [route] within [tolerance] logical pixels, or null.
  ///
  /// When [candidates] is provided (e.g. the currently drawn/unthinned dots),
  /// only those vertices are tested so invisible points on dense tracks do not
  /// steal segment taps.
  ///
  /// A vertex never claims a tap beyond halfway to its nearest neighbouring
  /// candidate, so the middle of a short segment stays selectable.
  static RouteVertexHit? nearestVertexHybrid(
    GpxRoute route, {
    required FlatPoint tapScreen,
    required GpxPoint tapGeo,
    required double zoom,
    required FlatPoint? Function(int segment, int index) screenProject,
    Iterable<RouteVertex>? candidates,
    double tolerance = 16,
  }) {
    final tapMerc = mercatorPixel(tapGeo, zoom);

    // Resolve the candidate list and each candidate's position once.
    final verts = <RouteVertex>[];
    final pos = <FlatPoint>[];
    final onScreen = <bool>[];
    void addVertex(int s, int i) {
      if (s < 0 || s >= route.segments.length) return;
      final seg = route.segments[s];
      if (i < 0 || i >= seg.length) return;
      final sp = screenProject(s, i);
      final valid = isValidScreenPoint(sp);
      verts.add(RouteVertex(s, i));
      pos.add(valid ? sp! : mercatorPixel(seg[i], zoom));
      onScreen.add(valid);
    }

    if (candidates != null) {
      for (final v in candidates) {
        addVertex(v.segment, v.index);
      }
    } else {
      for (var s = 0; s < route.segments.length; s++) {
        final seg = route.segments[s];
        for (var i = 0; i < seg.length; i++) {
          addVertex(s, i);
        }
      }
    }

    RouteVertexHit? best;
    for (var k = 0; k < verts.length; k++) {
      final d = distanceBetween(onScreen[k] ? tapScreen : tapMerc, pos[k]);
      if (d > tolerance) continue;
      // Keep a gap in the middle of short segments: a vertex only claims a
      // tap that is closer to it than to the halfway point towards the
      // nearest other drawn vertex (and never more than [tolerance]).
      var nearestOther = double.infinity;
      for (var j = 0; j < verts.length; j++) {
        if (j == k || verts[j] == verts[k]) continue;
        final n = onScreen[j] == onScreen[k]
            ? distanceBetween(pos[j], pos[k])
            : distanceBetween(
                mercatorPixel(
                  route.segments[verts[j].segment][verts[j].index],
                  zoom,
                ),
                mercatorPixel(
                  route.segments[verts[k].segment][verts[k].index],
                  zoom,
                ),
              );
        if (n < nearestOther) nearestOther = n;
      }
      final allowed = math.min(tolerance, nearestOther / 2 - 0.5);
      if (d <= allowed && (best == null || d < best.distance)) {
        best = RouteVertexHit(verts[k], d);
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
  /// that value is carried; when neither does, returns null.
  static double? interpolateElevation(GpxPoint a, GpxPoint b, GpxPoint c) {
    final ea = a.elevationMeters, eb = b.elevationMeters;
    if (ea == null) return eb;
    if (eb == null) return ea;
    final d1 = distanceMeters(a, c);
    final d2 = distanceMeters(c, b);
    final total = d1 + d2;
    if (total <= 0) return (ea + eb) / 2;
    return ea + (eb - ea) * (d1 / total);
  }

  /// Returns a copy of [route] with a new vertex inserted on [leg] at
  /// ([lat], [lon]), turning A-B into A-C-B. Invalid [leg] leaves [route]
  /// unchanged.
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

  /// Returns a copy of [route] with [vertex] moved to ([lat], [lon]), so its
  /// adjoining segment(s) follow it. Invalid [vertex] leaves [route] unchanged.
  static GpxRoute moveVertex(
    GpxRoute route,
    RouteVertex vertex, {
    required double lat,
    required double lon,
    double? elevationMeters,
  }) {
    if (vertex.segment < 0 || vertex.segment >= route.segments.length) {
      return route;
    }
    final seg = route.segments[vertex.segment];
    if (vertex.index < 0 || vertex.index >= seg.length) return route;
    final old = seg[vertex.index];
    final moved = GpxPoint(
      lat: lat,
      lon: lon,
      elevationMeters: elevationMeters ?? old.elevationMeters,
      time: old.time,
    );
    final newSeg = [
      for (var i = 0; i < seg.length; i++) i == vertex.index ? moved : seg[i],
    ];
    return route.copyWith(
      segments: [
        for (var s = 0; s < route.segments.length; s++)
          s == vertex.segment ? newSeg : route.segments[s],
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

  /// The point at [vertex], or null when it does not exist.
  static GpxPoint? vertexPoint(GpxRoute route, RouteVertex vertex) {
    if (vertex.segment < 0 || vertex.segment >= route.segments.length) {
      return null;
    }
    final seg = route.segments[vertex.segment];
    if (vertex.index < 0 || vertex.index >= seg.length) return null;
    return seg[vertex.index];
  }

  /// Polyline of [vertex] and its immediate neighbour(s) in the same segment
  /// (e.g. `[A, B, C]` for an interior vertex B, `[A, B]` for the start,
  /// `[B, C]` for the end). Empty when [vertex] is invalid or isolated.
  static List<GpxPoint> adjacentPoints(GpxRoute route, RouteVertex vertex) {
    if (vertex.segment < 0 || vertex.segment >= route.segments.length) {
      return const [];
    }
    final seg = route.segments[vertex.segment];
    if (vertex.index < 0 || vertex.index >= seg.length || seg.length < 2) {
      return const [];
    }
    return [
      if (vertex.index > 0) seg[vertex.index - 1],
      seg[vertex.index],
      if (vertex.index + 1 < seg.length) seg[vertex.index + 1],
    ];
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
