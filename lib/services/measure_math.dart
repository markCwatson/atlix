import '../ballistics/conversions.dart' show bearing, haversineMeters;
import 'pin_directions_math.dart';

/// A tapped point in the map measurement tool.
class MeasurePoint {
  final double lat;
  final double lon;

  const MeasurePoint(this.lat, this.lon);
}

/// Elevation gain and loss along a route, in meters (both >= 0).
class ElevationChange {
  final double gainMeters;
  final double lossMeters;

  const ElevationChange(this.gainMeters, this.lossMeters);
}

/// Pure distance / bearing / elevation math and formatting for the map
/// measurement tool. Distance and bearing reuse the app's haversine and
/// initial-bearing implementations.
class MeasureMath {
  const MeasureMath._();

  static const double metersPerMile = 1609.344;
  static const double feetPerMeter = 3.28084;

  /// Great-circle distance between two points in meters.
  static double distanceMeters(MeasurePoint a, MeasurePoint b) =>
      haversineMeters(a.lat, a.lon, b.lat, b.lon);

  /// Length of each segment between consecutive points, in meters.
  static List<double> segmentMeters(List<MeasurePoint> points) => [
    for (var i = 1; i < points.length; i++)
      distanceMeters(points[i - 1], points[i]),
  ];

  /// Total route length in meters (0 for fewer than two points).
  static double totalMeters(List<MeasurePoint> points) =>
      segmentMeters(points).fold(0.0, (sum, d) => sum + d);

  /// Initial bearing from [a] to [b], 0–360°, 0 = north.
  static double bearingDegrees(MeasurePoint a, MeasurePoint b) =>
      bearing(a.lat, a.lon, b.lat, b.lon);

  static double metersToKm(double m) => m / 1000.0;
  static double metersToMiles(double m) => m / metersPerMile;
  static double metersToFeet(double m) => m * feetPerMeter;

  /// Sum of climbs and descents between consecutive elevations.
  ///
  /// Returns null when any elevation is unknown (offline / lookup failed),
  /// so callers can still show distance and bearing. Changes smaller than
  /// [thresholdMeters] are ignored as noise.
  static ElevationChange? elevationChange(
    List<double?> elevations, {
    double thresholdMeters = 0,
  }) {
    if (elevations.length < 2 || elevations.any((e) => e == null)) {
      return null;
    }
    var gain = 0.0;
    var loss = 0.0;
    for (var i = 1; i < elevations.length; i++) {
      final delta = elevations[i]! - elevations[i - 1]!;
      if (delta.abs() < thresholdMeters) continue;
      if (delta > 0) {
        gain += delta;
      } else {
        loss -= delta;
      }
    }
    return ElevationChange(gain, loss);
  }

  /// e.g. "1.24 km · 0.77 mi", or "350 m · 0.22 mi" under a kilometre.
  static String formatDistance(double meters) {
    final miles = metersToMiles(meters);
    final metric = meters < 1000
        ? '${meters.round()} m'
        : '${metersToKm(meters).toStringAsFixed(2)} km';
    return '$metric · ${miles.toStringAsFixed(2)} mi';
  }

  /// e.g. "394 ft (120 m)".
  static String formatElevation(double meters) =>
      '${metersToFeet(meters).round()} ft (${meters.round()} m)';

  /// e.g. "45° NE".
  static String formatBearing(double degrees) =>
      PinDirectionsMath.formatBearing(degrees);
}
