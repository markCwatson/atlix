import 'dart:ui' show FontFeature;

import 'package:flutter/foundation.dart';

import '../ballistics/conversions.dart' as conv;
import '../services/coordinate_format.dart';
import '../services/gps_fix_store.dart';
import '../services/pin_directions_math.dart';
import '../services/units.dart';

/// Pure formatting and signal mapping for the GPS HUD.

/// Monospace family per platform, with generic fallbacks.
String get gpsHudMonoFamily =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS
    ? 'Menlo'
    : 'monospace';

const List<String> gpsHudMonoFallback = [
  'Menlo',
  'Roboto Mono',
  'Droid Sans Mono',
  'Courier New',
  'Courier',
  'monospace',
];

const List<FontFeature> gpsHudTabular = [FontFeature.tabularFigures()];

/// Latitude as "44.64880° N" (decimal degrees, 5 dp, hemisphere letter).
String formatHudLatitude(double lat) =>
    '${lat.abs().toStringAsFixed(5)}° ${lat < 0 ? 'S' : 'N'}';

/// Longitude as "063.57520° W" (3-digit degrees so columns line up).
String formatHudLongitude(double lon) {
  final deg = lon.abs().toStringAsFixed(5).padLeft(9, '0');
  return '$deg° ${lon < 0 ? 'W' : 'E'}';
}

/// Coordinates as copied to the clipboard, in the chosen [format].
/// Decimal keeps the plain "lat, lon" form with 5 dp.
String formatHudCopyText(
  double lat,
  double lon, {
  CoordinateFormat format = CoordinateFormat.decimal,
}) => CoordinateFormatter.format(lat, lon, format);

/// One-line coordinates for the collapsed GPS panel.
String formatHudLine(
  double lat,
  double lon,
  CoordinateFormat format,
) => format == CoordinateFormat.decimal
    ? '${formatHudLatitude(lat)}  ${formatHudLongitude(lon)}'
    : CoordinateFormatter.format(lat, lon, format);

/// "±4 m" / "±13 ft". Null accuracy shows "--".
String formatHudAccuracy(double? meters, Units units) {
  if (meters == null || !meters.isFinite || meters <= 0) return '±--';
  final v = units.elevationValue(meters);
  final n = v < 10 ? v.toStringAsFixed(1) : v.round().toString();
  return '±$n ${units.elevationUnit}';
}

/// Altitude in the user's elevation units, or "--".
String formatHudAltitude(double? meters, Units units) {
  if (meters == null || !meters.isFinite) return '--';
  return '${units.elevationValue(meters).round()} ${units.elevationUnit}';
}

/// Ground speed from m/s: "4.3 km/h" / "2.7 mph". Below 0.3 m/s shows 0.
String formatHudSpeed(double? mps, Units units) {
  if (mps == null || !mps.isFinite || mps < 0) return '--';
  final s = mps < 0.3 ? 0.0 : mps;
  final v = units.isMetric ? s * 3.6 : conv.msToMph(s);
  return '${v.toStringAsFixed(1)} ${units.speedUnit}';
}

/// Course as "214° SW", or "--" when unknown (e.g. standing still).
String formatHudHeading(double? deg) {
  if (deg == null || !deg.isFinite || deg < 0) return '--';
  return PinDirectionsMath.formatBearing(deg);
}

/// Fix age: "now", "2s", "45s", "3m", "2h".
String formatHudAge(Duration age) {
  final s = age.inSeconds;
  if (s < 1) return 'now';
  if (s < 60) return '${s}s';
  if (s < 3600) return '${s ~/ 60}m';
  return '${s ~/ 3600}h';
}

/// Signal quality, best to worst.
enum GpsSignalQuality { none, poor, fair, good, excellent }

/// Number of lit bars (0-5) on the signal meter.
int barsForQuality(GpsSignalQuality q) => switch (q) {
  GpsSignalQuality.none => 0,
  GpsSignalQuality.poor => 1,
  GpsSignalQuality.fair => 2,
  GpsSignalQuality.good => 4,
  GpsSignalQuality.excellent => 5,
};

/// Quality from the horizontal accuracy radius (meters).
/// ≤5 m excellent, ≤10 m good, ≤25 m fair, otherwise poor.
GpsSignalQuality qualityFromAccuracy(double? accuracyMeters) {
  if (accuracyMeters == null ||
      !accuracyMeters.isFinite ||
      accuracyMeters <= 0) {
    return GpsSignalQuality.none;
  }
  if (accuracyMeters <= 5) return GpsSignalQuality.excellent;
  if (accuracyMeters <= 10) return GpsSignalQuality.good;
  if (accuracyMeters <= 25) return GpsSignalQuality.fair;
  return GpsSignalQuality.poor;
}

/// Quality from mean C/N0 (dB-Hz) of the satellites used in the fix.
GpsSignalQuality qualityFromCn0(double? cn0) {
  if (cn0 == null || !cn0.isFinite || cn0 <= 0) return GpsSignalQuality.none;
  if (cn0 >= 40) return GpsSignalQuality.excellent;
  if (cn0 >= 35) return GpsSignalQuality.good;
  if (cn0 >= 25) return GpsSignalQuality.fair;
  return GpsSignalQuality.poor;
}

String qualityLabel(GpsSignalQuality q) => switch (q) {
  GpsSignalQuality.none => '--',
  GpsSignalQuality.poor => 'POOR',
  GpsSignalQuality.fair => 'FAIR',
  GpsSignalQuality.good => 'GOOD',
  GpsSignalQuality.excellent => 'EXCELLENT',
};

/// A fix older than this is treated as stale.
const Duration kGpsFixStaleAfter = Duration(seconds: 30);

/// Fix state shown next to the status dot.
enum GpsFixState { noFix, searching, stale, fix2d, fix3d, denied }

String fixStateLabel(GpsFixState s) => switch (s) {
  GpsFixState.noFix => 'NO FIX',
  GpsFixState.searching => 'SEARCHING',
  GpsFixState.stale => 'STALE',
  GpsFixState.fix2d => '2D FIX',
  GpsFixState.fix3d => '3D FIX',
  GpsFixState.denied => 'GPS OFF',
};

GpsFixState fixStateFor(
  GpsFix? fix, {
  required DateTime now,
  bool denied = false,
}) {
  if (denied) return GpsFixState.denied;
  if (fix == null) return GpsFixState.searching;
  if (fix.ageAt(now) > kGpsFixStaleAfter) return GpsFixState.stale;
  return fix.altitude != null ? GpsFixState.fix3d : GpsFixState.fix2d;
}
