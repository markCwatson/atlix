import 'dart:convert';
import 'dart:math' as math;

/// Geometry for saved weather areas: a circle around a saved spot.
/// Pure Dart so it can be unit tested without Mapbox.
class SavedWeatherArea {
  SavedWeatherArea._();

  /// Mean Earth radius in metres.
  static const double earthRadiusMeters = 6371008.8;

  static double _rad(double deg) => deg * math.pi / 180;
  static double _deg(double rad) => rad * 180 / math.pi;

  /// Great-circle distance between two points, in metres (haversine).
  static double distanceMeters(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    final dLat = _rad(lat2 - lat1);
    final dLon = _rad(lon2 - lon1);
    final a =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_rad(lat1)) *
            math.cos(_rad(lat2)) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return 2 * earthRadiusMeters * math.asin(math.min(1, math.sqrt(a)));
  }

  /// True when [lat]/[lon] is within [radiusMeters] of the centre.
  static bool contains({
    required double centerLat,
    required double centerLon,
    required double radiusMeters,
    required double lat,
    required double lon,
  }) => distanceMeters(centerLat, centerLon, lat, lon) <= radiusMeters;

  /// Wind overlay opacity for a camera centre [distanceMeters] from the
  /// saved centre: fully visible inside the circle, fading linearly to
  /// hidden over the next 25% of the radius, then 0.
  static double windOpacity(double distanceMeters, double radiusMeters) {
    if (radiusMeters <= 0) return 1;
    if (distanceMeters <= radiusMeters) return 1;
    final fadeEnd = radiusMeters * 1.25;
    if (distanceMeters >= fadeEnd) return 0;
    return 1 - (distanceMeters - radiusMeters) / (fadeEnd - radiusMeters);
  }

  /// Point reached from [lat]/[lon] travelling [distanceM] metres along
  /// [bearingDeg] (spherical direct geodesic). Returns (lat, lon) degrees.
  static (double, double) destination(
    double lat,
    double lon,
    double bearingDeg,
    double distanceM,
  ) {
    final d = distanceM / earthRadiusMeters;
    final br = _rad(bearingDeg);
    final p1 = _rad(lat);
    final l1 = _rad(lon);
    final p2 = math.asin(
      math.sin(p1) * math.cos(d) + math.cos(p1) * math.sin(d) * math.cos(br),
    );
    final l2 =
        l1 +
        math.atan2(
          math.sin(br) * math.sin(d) * math.cos(p1),
          math.cos(d) - math.sin(p1) * math.sin(p2),
        );
    final lon2 = _deg(l2);
    return (_deg(p2), ((lon2 + 540) % 360) - 180);
  }

  /// Closed ring of [steps] points around the centre, as [lon, lat] pairs
  /// (GeoJSON order). Longitudes are unwrapped so a ring crossing the
  /// antimeridian stays continuous.
  static List<List<double>> circleRing({
    required double centerLat,
    required double centerLon,
    required double radiusMeters,
    int steps = 96,
  }) {
    final ring = <List<double>>[];
    double? prevLon;
    for (var i = 0; i <= steps; i++) {
      final (lat, lon) = destination(
        centerLat,
        centerLon,
        360.0 * i / steps,
        radiusMeters,
      );
      var l = lon;
      if (prevLon != null) {
        while (l - prevLon > 180) {
          l -= 360;
        }
        while (prevLon - l > 180) {
          l += 360;
        }
      }
      prevLon = l;
      ring.add([l, lat]);
    }
    return ring;
  }

  /// GeoJSON FeatureCollection: the circle polygon, a label point at the
  /// northern edge, and the centre point.
  static String geoJson({
    required double centerLat,
    required double centerLon,
    required double radiusMeters,
    required String label,
  }) {
    final ring = circleRing(
      centerLat: centerLat,
      centerLon: centerLon,
      radiusMeters: radiusMeters,
    );
    final (nLat, nLon) = destination(centerLat, centerLon, 0, radiusMeters);
    return jsonEncode({
      'type': 'FeatureCollection',
      'features': [
        {
          'type': 'Feature',
          'geometry': {
            'type': 'Polygon',
            'coordinates': [ring],
          },
          'properties': {'kind': 'area'},
        },
        {
          'type': 'Feature',
          'geometry': {
            'type': 'Point',
            'coordinates': [nLon, nLat],
          },
          'properties': {'kind': 'label', 'label': label},
        },
        {
          'type': 'Feature',
          'geometry': {
            'type': 'Point',
            'coordinates': [centerLon, centerLat],
          },
          'properties': {'kind': 'center'},
        },
      ],
    });
  }

  /// South, west, north, east bounds of the circle.
  static ({double south, double west, double north, double east}) bounds({
    required double centerLat,
    required double centerLon,
    required double radiusMeters,
  }) {
    final (nLat, _) = destination(centerLat, centerLon, 0, radiusMeters);
    final (sLat, _) = destination(centerLat, centerLon, 180, radiusMeters);
    final (_, eLon) = destination(centerLat, centerLon, 90, radiusMeters);
    final (_, wLon) = destination(centerLat, centerLon, 270, radiusMeters);
    return (south: sLat, west: wLon, north: nLat, east: eLon);
  }

  /// Zoom level that frames the circle comfortably on a phone-sized map.
  static double fitZoom({
    required double centerLat,
    required double radiusMeters,
  }) {
    final b = bounds(
      centerLat: centerLat,
      centerLon: 0,
      radiusMeters: radiusMeters,
    );
    final latSpan = (b.north - b.south).abs();
    var lonSpan = (b.east - b.west).abs();
    if (lonSpan > 180) lonSpan = 360 - lonSpan;
    final cosLat = math.cos(_rad(centerLat)).abs().clamp(0.05, 1.0);
    final lonFit = math.log(360 / math.max(lonSpan, 1e-6) * cosLat) / math.ln2;
    final latFit = math.log(360 / math.max(latSpan, 1e-6)) / math.ln2;
    return (math.min(lonFit, latFit) - 1.6).clamp(3.0, 16.0);
  }
}
