import '../ballistics/conversions.dart';

/// Formatting helpers for the "directions to a point" pin: straight-line
/// distance, bearing and coordinates. Distance and bearing reuse the
/// ballistics haversine / initial-bearing implementations.
class PinDirectionsMath {
  const PinDirectionsMath._();

  static const _cardinals = [
    'N', 'NNE', 'NE', 'ENE', //
    'E', 'ESE', 'SE', 'SSE', //
    'S', 'SSW', 'SW', 'WSW', //
    'W', 'WNW', 'NW', 'NNW', //
  ];

  /// Straight-line (great-circle) distance in yards.
  static double distanceYards(
    double fromLat,
    double fromLon,
    double toLat,
    double toLon,
  ) => haversineYards(fromLat, fromLon, toLat, toLon);

  /// Initial bearing from the first point to the second, 0–360°, 0 = north.
  static double bearingDegrees(
    double fromLat,
    double fromLon,
    double toLat,
    double toLon,
  ) => bearing(fromLat, fromLon, toLat, toLon);

  /// 16-point compass label for a bearing in degrees.
  static String cardinal(double degrees) {
    final normalized = (degrees % 360 + 360) % 360;
    final index = ((normalized + 11.25) ~/ 22.5) % 16;
    return _cardinals[index];
  }

  /// Yards under a mile, otherwise miles (matching the app's imperial units).
  static String formatDistance(double yards) {
    if (yards < 1760) {
      if (yards < 10) return '${yards.toStringAsFixed(1)} yd';
      return '${yards.round()} yd';
    }
    final miles = yards / 1760.0;
    return '${miles.toStringAsFixed(miles < 10 ? 2 : 1)} mi';
  }

  /// e.g. "214° SW".
  static String formatBearing(double degrees) {
    final normalized = (degrees % 360 + 360) % 360;
    var rounded = normalized.round() % 360;
    if (rounded == 360) rounded = 0;
    return '$rounded° ${cardinal(normalized)}';
  }

  /// e.g. "39.73920, -104.99030".
  static String formatCoordinates(double lat, double lng) =>
      '${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}';
}
