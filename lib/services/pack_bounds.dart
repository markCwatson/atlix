import 'dart:math' as math;

import 'region_lookup.dart';

/// Helpers for matching downloadable map packs (trail packs, hunting-unit
/// packs) to a point or a viewport.
///
/// Pack bounding boxes are `[west, south, east, north]`. Most boxes have
/// `west <= east`, but a region that crosses the antimeridian can be stored
/// two ways:
///   * `west > east` (the GeoJSON / RFC 7946 convention), or
///   * as plain min/max longitudes, which puts `west` near -180 and `east`
///     near +180, so `east - west > 180`. The published `us-ak` trail pack
///     uses this form: `[-178.09, 51.36, 179.39, 71.39]`. Read literally it
///     spans almost every longitude, so Edmonton, Whitehorse, Yellowknife and
///     northern Quebec would all "match" Alaska.
///
/// For the min/max form the inner edges of the region are not recorded, so
/// callers should combine [packBoundsContainPoint] with the region check in
/// [PackRegionFilter] when the boundary data is available. Without it,
/// [datelineFallbackContains] uses Alaska's known longitude extent, which
/// is the only published pack that crosses the antimeridian.
class PackBounds {
  PackBounds._();

  /// Easternmost longitude (negative) of Alaska's panhandle, with margin.
  static const double _alaskaEastEdge = -129.0;

  /// Westernmost longitude (positive, east of the antimeridian) of the
  /// western Aleutians, with margin.
  static const double _aleutianWestEdge = 168.0;

  /// The Alaska/Yukon border follows the 141st meridian north of about
  /// 60.3 N. East of it, Alaska (the panhandle) only reaches about 60.34 N,
  /// so places further north and east of 141 W, such as Whitehorse
  /// (60.72 N, 135.06 W), are not Alaska even though they are west of the
  /// panhandle's eastern edge.
  static const double _alaskaYukonMeridian = -141.0;
  static const double _panhandleNorthEdge = 60.45;

  /// True when [b] is stored as min/max longitudes across the antimeridian.
  static bool isMinMaxDatelineBox(List<double> b) =>
      b.length == 4 && b[0] <= b[2] && (b[2] - b[0]) > 180;

  /// True when [b] crosses the antimeridian in either storage form.
  static bool crossesDateline(List<double> b) =>
      b.length == 4 && (b[0] > b[2] || isMinMaxDatelineBox(b));

  static bool latInBounds(List<double> b, double lat) =>
      b.length == 4 && lat >= b[1] && lat <= b[3];

  /// Test for a dateline-crossing box when the inner edges are unknown
  /// (min/max form). Uses Alaska's extent: west of the 141st meridian, the
  /// western Aleutians east of the antimeridian, or the panhandle east of
  /// 141 W and south of [_panhandleNorthEdge].
  static bool datelineFallbackContains(double lat, double lon) =>
      lon <= _alaskaYukonMeridian ||
      lon >= _aleutianWestEdge ||
      (lon <= _alaskaEastEdge && lat <= _panhandleNorthEdge);

  /// Whether [lon] falls inside the longitude range of pack box [b].
  static bool containsLon(List<double> b, double lat, double lon) {
    if (b.length != 4) return false;
    if (b[0] > b[2]) return lon >= b[0] || lon <= b[2];
    if (isMinMaxDatelineBox(b)) return datelineFallbackContains(lat, lon);
    return lon >= b[0] && lon <= b[2];
  }

  static bool packBoundsContainPoint(List<double> b, double lat, double lon) =>
      latInBounds(b, lat) && containsLon(b, lat, lon);

  /// Splits a longitude interval into one or two non-wrapping intervals.
  /// For the min/max dateline form, [south] is the southern edge of the
  /// area being tested: north of [_panhandleNorthEdge] the Alaska side only
  /// reaches the 141st meridian, so Yukon places like Whitehorse are not
  /// treated as overlapping Alaska.
  static List<(double, double)> _lonIntervals(
    double west,
    double east, {
    double south = -90,
  }) {
    if (west <= east && (east - west) > 180) {
      // Min/max form of a dateline-crossing box.
      final eastEdge = south > _panhandleNorthEdge
          ? _alaskaYukonMeridian
          : _alaskaEastEdge;
      return [(-180.0, eastEdge), (_aleutianWestEdge, 180.0)];
    }
    if (west <= east) return [(west, east)];
    return [(west, 180.0), (-180.0, east)];
  }

  static bool _intervalsOverlap(
    List<(double, double)> a,
    List<(double, double)> c,
  ) {
    for (final (a0, a1) in a) {
      for (final (c0, c1) in c) {
        if (a0 <= c1 && a1 >= c0) return true;
      }
    }
    return false;
  }

  /// Whether pack box [b] (`[west, south, east, north]`) overlaps the area
  /// `[south, west, north, east]`. Handles dateline-crossing boxes on either
  /// side.
  static bool packBoundsIntersectArea(
    List<double> b,
    double south,
    double west,
    double north,
    double east,
  ) {
    if (b.length != 4) return false;
    if (!(b[1] <= north && b[3] >= south)) return false;
    final packLon = b[0] > b[2]
        ? [(b[0], 180.0), (-180.0, b[2])]
        : _lonIntervals(b[0], b[2], south: south);
    final areaLon = west <= east
        ? [(west, east)]
        : [(west, 180.0), (-180.0, east)];
    return _intervalsOverlap(packLon, areaLon);
  }

  /// Region code (`NS`, `AK`, ...) a pack id such as `ca-ns` belongs to.
  static String? regionCodeOfPack(String id) {
    final dash = id.indexOf('-');
    if (dash < 0 || dash + 1 >= id.length) return null;
    final code = id.substring(dash + 1).toUpperCase();
    // Split packs would look like `ca-qc1`; packs are per region today.
    return code;
  }
}

/// Narrows bounding-box pack matches to the packs whose own state/province
/// is at, or close to, the point or viewport, using the bundled offline
/// boundary polygons ([RegionLookup]).
///
/// Neighbouring regions' bounding boxes overlap a lot (northern Nova Scotia
/// is inside the New Brunswick and Quebec boxes; Toronto is inside the New
/// York box), which otherwise downloads tens of MB of packs that draw
/// nothing at the current location. A neighbouring pack is kept when any
/// sampled point is inside its region or within [marginKm] of it, so trails
/// or units across a nearby border still load. Nothing is dropped when the
/// boundary data is unavailable or no sampled point resolves to a region.
class PackRegionFilter {
  PackRegionFilter._();

  /// How close (km) a sampled point must be to a neighbouring region for that
  /// region's pack to be kept.
  static const double marginKm = 20.0;

  /// Samples a grid over `[south, west, north, east]` ([n] x [n] points).
  static List<(double, double)> sampleArea(
    double south,
    double west,
    double north,
    double east, {
    int n = 5,
  }) {
    var lonSpan = east - west;
    if (lonSpan < 0) lonSpan += 360; // area crosses the antimeridian
    final out = <(double, double)>[];
    for (var i = 0; i < n; i++) {
      for (var j = 0; j < n; j++) {
        var lon = west + lonSpan * j / (n - 1);
        if (lon > 180) lon -= 360;
        out.add((south + (north - south) * i / (n - 1), lon));
      }
    }
    return out;
  }

  static bool _inside(String code, double lat, double lon) {
    final polys = RegionLookup.polygonsForTesting;
    final rings = polys?[code];
    if (rings == null) return false;
    for (final ring in rings) {
      if (_pointInRing(lon, lat, ring)) return true;
    }
    return false;
  }

  static bool _pointInRing(double x, double y, List<double> ring) {
    final n = ring.length ~/ 2;
    var inside = false;
    var j = n - 1;
    for (var i = 0; i < n; i++) {
      final xi = ring[2 * i], yi = ring[2 * i + 1];
      final xj = ring[2 * j], yj = ring[2 * j + 1];
      if ((yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi) {
        inside = !inside;
      }
      j = i;
    }
    return inside;
  }

  /// Distance in km from [lat]/[lon] to region [code]; 0 when inside.
  static double distanceKmToRegion(String code, double lat, double lon) {
    final rings = RegionLookup.polygonsForTesting?[code];
    if (rings == null) return double.infinity;
    if (_inside(code, lat, lon)) return 0;
    final kx = math.cos(lat * math.pi / 180);
    var best = double.infinity;
    for (final ring in rings) {
      final n = ring.length ~/ 2;
      for (var i = 0; i < n; i++) {
        final j = (i + 1) % n;
        final ax = ring[2 * i] * kx, ay = ring[2 * i + 1];
        final bx = ring[2 * j] * kx, by = ring[2 * j + 1];
        final dx = bx - ax, dy = by - ay;
        final l2 = dx * dx + dy * dy;
        var t = l2 == 0 ? 0.0 : ((lon * kx - ax) * dx + (lat - ay) * dy) / l2;
        t = t.clamp(0.0, 1.0);
        final qx = ax + t * dx, qy = ay + t * dy;
        final d = math.sqrt(
          (lon * kx - qx) * (lon * kx - qx) + (lat - qy) * (lat - qy),
        );
        if (d < best) best = d;
      }
    }
    return best * 111.195;
  }

  /// Distance in km from the area `[south, west, north, east]` to region
  /// [code]; 0 when the area touches or contains part of the region, and
  /// infinity when a longitude span crosses the antimeridian (callers then
  /// fall back to point samples).
  ///
  /// Unlike a grid of samples this cannot miss a small region (DC, PEI,
  /// Rhode Island) that lies between sample points of a zoomed-out view.
  static double distanceKmFromAreaToRegion(
    String code,
    double south,
    double west,
    double north,
    double east,
  ) {
    final rings = RegionLookup.polygonsForTesting?[code];
    if (rings == null) return double.infinity;
    if (west > east || east - west > 180) return double.infinity;
    final kx = math.cos((south + north) / 2 * math.pi / 180);
    final rx0 = west * kx, rx1 = east * kx;
    final ry0 = south, ry1 = north;

    // Any area corner inside the region: the area overlaps it.
    for (final (lat, lon) in [
      (south, west),
      (south, east),
      (north, west),
      (north, east),
      ((south + north) / 2, (west + east) / 2),
    ]) {
      if (_inside(code, lat, lon)) return 0;
    }

    double ptRect(double px, double py) {
      final dx = px < rx0 ? rx0 - px : (px > rx1 ? px - rx1 : 0.0);
      final dy = py < ry0 ? ry0 - py : (py > ry1 ? py - ry1 : 0.0);
      return math.sqrt(dx * dx + dy * dy);
    }

    double cross(
      double ox,
      double oy,
      double ax,
      double ay,
      double bx,
      double by,
    ) => (ax - ox) * (by - oy) - (ay - oy) * (bx - ox);

    bool segmentsIntersect(
      double ax,
      double ay,
      double bx,
      double by,
      double cx,
      double cy,
      double dx,
      double dy,
    ) {
      final d1 = cross(cx, cy, dx, dy, ax, ay);
      final d2 = cross(cx, cy, dx, dy, bx, by);
      final d3 = cross(ax, ay, bx, by, cx, cy);
      final d4 = cross(ax, ay, bx, by, dx, dy);
      if (((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) &&
          ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))) {
        return true;
      }
      bool onSeg(
        double px,
        double py,
        double qx,
        double qy,
        double x,
        double y,
      ) =>
          x >= math.min(px, qx) &&
          x <= math.max(px, qx) &&
          y >= math.min(py, qy) &&
          y <= math.max(py, qy);
      if (d1 == 0 && onSeg(cx, cy, dx, dy, ax, ay)) return true;
      if (d2 == 0 && onSeg(cx, cy, dx, dy, bx, by)) return true;
      if (d3 == 0 && onSeg(ax, ay, bx, by, cx, cy)) return true;
      if (d4 == 0 && onSeg(ax, ay, bx, by, dx, dy)) return true;
      return false;
    }

    double ptSeg(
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
      return math.sqrt((px - qx) * (px - qx) + (py - qy) * (py - qy));
    }

    final edges = [
      (rx0, ry0, rx1, ry0),
      (rx1, ry0, rx1, ry1),
      (rx1, ry1, rx0, ry1),
      (rx0, ry1, rx0, ry0),
    ];
    final corners = [(rx0, ry0), (rx1, ry0), (rx1, ry1), (rx0, ry1)];

    var best = double.infinity;
    for (final ring in rings) {
      final n = ring.length ~/ 2;
      for (var i = 0; i < n; i++) {
        final j = (i + 1) % n;
        final ax = ring[2 * i] * kx, ay = ring[2 * i + 1];
        final bx = ring[2 * j] * kx, by = ring[2 * j + 1];
        // Region vertex inside the area (small regions inside the view).
        if (ax >= rx0 && ax <= rx1 && ay >= ry0 && ay <= ry1) return 0;
        final d0 = ptRect(ax, ay);
        if (d0 < best) best = d0;
        for (final (cx, cy, dx, dy) in edges) {
          if (segmentsIntersect(ax, ay, bx, by, cx, cy, dx, dy)) return 0;
        }
        for (final (cx, cy) in corners) {
          final d = ptSeg(cx, cy, ax, ay, bx, by);
          if (d < best) best = d;
        }
      }
    }
    return best * 111.195;
  }

  /// Keeps candidates (by pack id) whose region is at or within [marginKm]
  /// of the query. With [area] (`[south, west, north, east]`, the visible
  /// map area or a saved offline region) a pack is kept when its region
  /// touches the area or is within [marginKm] of it, so zoomed-out views keep
  /// every region they show, including small ones between sample points.
  /// Without [area], [samples] are points (map centre, prefetch points).
  /// Returns [ids] unchanged when boundaries are not loaded or no sample
  /// resolves to a US/Canadian region.
  static List<String> filter(
    List<String> ids,
    List<(double, double)> samples, {
    double marginKm = PackRegionFilter.marginKm,
    List<double>? area,
  }) {
    if (ids.length <= 1 || !RegionLookup.isLoaded) return ids;
    final resolved = <(double, double)>[];
    final home = <String>{};
    for (final (lat, lon) in samples) {
      final code = RegionLookup.lookup(lat, lon);
      if (code == null) continue;
      resolved.add((lat, lon));
      home.add(code);
    }
    if (resolved.isEmpty) return ids;
    final useArea =
        area != null &&
        area.length == 4 &&
        area[1] <= area[3] &&
        area[3] - area[1] <= 180;
    final out = <String>[];
    for (final id in ids) {
      final code = PackBounds.regionCodeOfPack(id);
      if (code == null) {
        out.add(id);
        continue;
      }
      // The pack's own region contains a sampled point. RegionLookup
      // reports DC as MD, so also check the pack's polygon itself below.
      if (home.contains(code)) {
        out.add(id);
        continue;
      }
      if (RegionLookup.polygonsForTesting?[code] == null) {
        out.add(id);
        continue;
      }
      var near = false;
      if (useArea) {
        near =
            distanceKmFromAreaToRegion(
              code,
              area[0],
              area[1],
              area[2],
              area[3],
            ) <=
            marginKm;
      } else {
        for (final (lat, lon) in resolved) {
          if (distanceKmToRegion(code, lat, lon) <= marginKm) {
            near = true;
            break;
          }
        }
      }
      if (near) out.add(id);
    }
    // Never drop everything: if no candidate is near, keep the box matches.
    return out.isEmpty ? ids : out;
  }
}
