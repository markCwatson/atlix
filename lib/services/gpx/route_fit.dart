import 'dart:math' as math;

import '../../models/gpx_route.dart';

/// A geographic box to frame on the map.
class RouteFitBounds {
  final double south;
  final double west;
  final double north;
  final double east;

  const RouteFitBounds({
    required this.south,
    required this.west,
    required this.north,
    required this.east,
  });

  @override
  String toString() => 'RouteFitBounds($south, $west, $north, $east)';
}

/// Screen padding (pt) kept clear around a framed route.
class RouteFitPadding {
  final double top;
  final double left;
  final double bottom;
  final double right;

  const RouteFitPadding({
    required this.top,
    required this.left,
    required this.bottom,
    required this.right,
  });
}

/// Camera framing for "show route on map".
class RouteFit {
  const RouteFit._();

  /// Closest the camera goes, so a very short route isn't zoomed to street
  /// level.
  static const maxZoom = 16.0;

  /// Smallest box side (degrees, about 220 m) for a route that barely moves.
  static const minSpanDegrees = 0.002;

  /// Web Mercator latitude limit.
  static const _maxLat = 85.05112878;

  /// Side margin: clears the collapsed side menu toggles (12 pt margin plus
  /// a ~48 pt button) with a little breathing room.
  static const sidePadding = 68.0;

  /// Space above the route card reserved for the expanded card (header,
  /// stats, elevation chart, Follow route and offline download rows).
  static const expandedCardHeight = 290.0;

  /// The box around every point of [route], or null when it has no points.
  ///
  /// Longitudes are unwrapped relative to the first point, so a route that
  /// crosses the antimeridian gets a narrow box (east may be > 180) instead
  /// of one spanning the whole world. A tiny box is grown to
  /// [minSpanDegrees] so the camera never gets a zero-size box.
  static RouteFitBounds? boundsOf(GpxRoute route) {
    final pts = route.points;
    if (pts.isEmpty) return null;
    var prevLon = pts.first.lon;
    var unwrapped = prevLon;
    var west = unwrapped, east = unwrapped;
    var south = pts.first.lat, north = pts.first.lat;
    for (final p in pts.skip(1)) {
      var d = p.lon - prevLon;
      if (d > 180) d -= 360;
      if (d < -180) d += 360;
      unwrapped += d;
      prevLon = p.lon;
      west = math.min(west, unwrapped);
      east = math.max(east, unwrapped);
      south = math.min(south, p.lat);
      north = math.max(north, p.lat);
    }
    if (north - south < minSpanDegrees) {
      final mid = (north + south) / 2;
      south = mid - minSpanDegrees / 2;
      north = mid + minSpanDegrees / 2;
    }
    if (east - west < minSpanDegrees) {
      final mid = (east + west) / 2;
      west = mid - minSpanDegrees / 2;
      east = mid + minSpanDegrees / 2;
    }
    south = math.max(-_maxLat, south);
    north = math.min(_maxLat, north);
    // Mapbox wants longitudes within [-180, 180]. A box that runs past
    // either edge (a route across the antimeridian) is widened to the
    // world span rather than handed over out of range.
    if (east > 180 || west < -180) {
      west = -180;
      east = 180;
    }
    return RouteFitBounds(south: south, west: west, north: north, east: east);
  }

  /// Geographic midpoint of [bounds] as `(lat, lon)`.
  static (double, double) centerOf(RouteFitBounds bounds) => (
    (bounds.south + bounds.north) / 2,
    (bounds.west + bounds.east) / 2,
  );

  /// Returns true when the current camera center (`camLat`, `camLon`) is
  /// well outside [bounds], indicating a previous `flyTo` was dropped (e.g.
  /// while a pushed Routes page was popping) and should be re-applied.
  static bool needsRefit({
    required double camLat,
    required double camLon,
    required RouteFitBounds bounds,
  }) {
    final latMargin = math.max((bounds.north - bounds.south) * 0.75, 0.005);
    final lonMargin = math.max((bounds.east - bounds.west) * 0.75, 0.005);
    return camLat < bounds.south - latMargin ||
        camLat > bounds.north + latMargin ||
        camLon < bounds.west - lonMargin ||
        camLon > bounds.east + lonMargin;
  }

  /// Padding that keeps the route clear of the top HUD (compass, GPS panel
  /// and weather pill), the bottom route card and the side toggles.
  ///
  /// [topHudBottom] is the y of the bottom of the top HUD row; [cardBottom]
  /// is the distance from the screen bottom to the bottom of the route card.
  /// On short screens (landscape) the padding is shrunk so at least a third
  /// of the map height stays usable.
  static RouteFitPadding padding({
    required double mapHeight,
    required double topHudBottom,
    required double cardBottom,
    double gap = 12,
  }) {
    var top = topHudBottom + gap;
    var bottom = cardBottom + expandedCardHeight + gap;
    final maxVertical = math.max(0.0, mapHeight * 2 / 3);
    if (top + bottom > maxVertical && top + bottom > 0) {
      final scale = maxVertical / (top + bottom);
      top *= scale;
      bottom *= scale;
    }
    return RouteFitPadding(
      top: top,
      left: sidePadding,
      bottom: bottom,
      right: sidePadding,
    );
  }
}
