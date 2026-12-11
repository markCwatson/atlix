import 'dart:math';

/// Opacity envelope for a particle at normalised age [t] (0 = birth, 1 = death).
///
/// Smooth fade-in over the first [fadeIn] of life and smooth fade-out over the
/// last [fadeOut], with a flat plateau in between. Using smoothstep keeps the
/// transitions free of visible "pops" when a particle is (re)spawned or
/// recycled, which is what hides the respawn jump entirely.
double windAlphaEnvelope(
  double t, {
  double fadeIn = 0.14,
  double fadeOut = 0.22,
}) {
  if (t <= 0 || t >= 1) return 0;
  if (t < fadeIn) return _smoothstep(t / fadeIn);
  if (t > 1 - fadeOut) return _smoothstep((1 - t) / fadeOut);
  return 1;
}

double _smoothstep(double x) {
  final c = x.clamp(0.0, 1.0);
  return c * c * (3 - 2 * c);
}

/// Screen-space motion derived from a geographic wind vector, the current map
/// bearing and zoom. Pure maths so it can be unit tested without a widget.
class WindMotion {
  /// Direction the particles travel on screen, radians (0 = right, pi/2 = down).
  final double screenAngleRad;

  /// Particle speed in screen pixels per second (0 when calm).
  final double pxPerSec;

  /// Length of the streak behind each particle head, in pixels.
  final double trailLength;

  const WindMotion({
    required this.screenAngleRad,
    required this.pxPerSec,
    required this.trailLength,
  });

  /// Below this wind speed the overlay shows nothing rather than jitter.
  static const double calmThresholdKmh = 0.5;

  bool get isCalm => pxPerSec <= 0;

  /// [towardsDeg] is the geographic direction the wind blows TOWARDS
  /// (0 = north, clockwise). [mapBearingDeg] is the map camera bearing.
  factory WindMotion.from({
    required double speedKmh,
    required double towardsDeg,
    required double mapBearingDeg,
    required double zoom,
  }) {
    // Geographic north is screen-up (-pi/2); a map rotated by `bearing`
    // shows every geographic direction rotated CCW by that bearing.
    final angle = (towardsDeg - mapBearingDeg) * pi / 180 - pi / 2;
    if (speedKmh < calmThresholdKmh) {
      return WindMotion(screenAngleRad: angle, pxPerSec: 0, trailLength: 0);
    }
    // Perceptual (not geographic) speed: always readable, grows with wind,
    // only gently nudged by zoom so it never crawls or races.
    final zoomFactor = pow(2, (zoom - 14) * 0.2).toDouble().clamp(0.75, 1.35);
    final speed = (28 + 7 * speedKmh).clamp(28.0, 420.0) * zoomFactor;
    final trail = (speed * 0.32).clamp(18.0, 84.0);
    return WindMotion(
      screenAngleRad: angle,
      pxPerSec: speed,
      trailLength: trail.toDouble(),
    );
  }
}
