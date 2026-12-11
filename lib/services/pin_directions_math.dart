import '../ballistics/conversions.dart';
import 'units.dart';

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

  /// Imperial: yards under a mile, otherwise miles. Metric: m / km.
  static String formatDistance(double yards, [Units units = Units.imperial]) =>
      units.distanceYards(yards);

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
