import 'dart:math' as math;

import 'units.dart';

/// Equatorial circumference of the earth (m), WGS84.
const double kEarthCircumferenceMeters = 40075016.68557849;

/// Mapbox GL / Maps SDK use 512 px world tiles at zoom 0.
const double kMapboxTileSize = 512.0;

const double _feetPerMeter = 3.280839895013123;
const double _metersPerMile = 1609.344;

/// Target bar width range (logical px).
const double kScaleBarMinWidth = 60;
const double kScaleBarMaxWidth = 110;

/// One "nice" scale step: its ground distance in meters and its label.
class ScaleStep {
  const ScaleStep(this.meters, this.label);
  final double meters;
  final String label;
}

/// Result of choosing a scale bar for the current camera.
class ScaleBarChoice {
  const ScaleBarChoice({
    required this.meters,
    required this.label,
    required this.widthPx,
  });

  /// Ground distance represented by the bar.
  final double meters;

  /// Human label, e.g. "500 ft", "2 mi", "200 m", "5 km".
  final String label;

  /// Rendered bar width in logical pixels.
  final double widthPx;
}

/// Ground meters per logical pixel for a Mapbox map at [zoom] and [latitude].
/// Latitude is clamped to [-85, 85] to stay away from the poles.
double metersPerPixel(double zoom, double latitude) {
  final lat = latitude.isNaN ? 0.0 : latitude.clamp(-85.0, 85.0).toDouble();
  return kEarthCircumferenceMeters *
      math.cos(lat * math.pi / 180.0) /
      (kMapboxTileSize * math.pow(2.0, zoom));
}

String _num(double v) {
  if (v == v.roundToDouble()) return v.round().toString();
  return v.toString();
}

/// Metric steps: 1 m .. 50000 km (1-2-5 series).
final List<ScaleStep> kMetricScaleSteps = List.unmodifiable([
  for (final v in const [1, 2, 5])
    for (final decade in const [1, 10, 100])
      ScaleStep(v * decade * 1.0, '${v * decade} m'),
  for (final v in const [1, 2, 5])
    for (final decade in const [1, 10, 100, 1000, 10000])
      ScaleStep(v * decade * 1000.0, '${v * decade} km'),
]);

/// Imperial steps: 5 ft .. 1000 ft, then 0.25 mi .. 5000 mi.
final List<ScaleStep> kImperialScaleSteps = List.unmodifiable([
  for (final ft in const [5, 10, 20, 50, 100, 200, 500, 1000])
    ScaleStep(ft / _feetPerMeter, '$ft ft'),
  for (final mi in const [
    0.25, 0.5, 1, 2, 5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000, //
  ])
    ScaleStep(mi * _metersPerMile, '${_num(mi.toDouble())} mi'),
]);

/// Picks the nice step whose bar width is within [kScaleBarMinWidth,
/// kScaleBarMaxWidth] and closest to the middle of that range; if none fits,
/// the step whose width is closest to the range.
ScaleBarChoice chooseScaleBar({
  required double zoom,
  required double latitude,
  required Units units,
}) {
  final mpp = metersPerPixel(zoom, latitude);
  final steps = units.isMetric ? kMetricScaleSteps : kImperialScaleSteps;
  const mid = (kScaleBarMinWidth + kScaleBarMaxWidth) / 2;
  ScaleStep? best;
  double bestScore = double.infinity;
  bool bestFits = false;
  for (final s in steps) {
    final w = s.meters / mpp;
    if (!w.isFinite || w <= 0) continue;
    final fits = w >= kScaleBarMinWidth && w <= kScaleBarMaxWidth;
    final score = fits
        ? (w - mid).abs()
        : (w < kScaleBarMinWidth
              ? kScaleBarMinWidth - w
              : w - kScaleBarMaxWidth);
    if ((fits && !bestFits) || (fits == bestFits && score < bestScore)) {
      best = s;
      bestScore = score;
      bestFits = fits;
    }
  }
  final s = best ?? steps.first;
  return ScaleBarChoice(
    meters: s.meters,
    label: s.label,
    widthPx: s.meters / mpp,
  );
}
