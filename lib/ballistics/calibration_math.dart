import 'dart:math';
import 'dart:ui' show Offset;

import '../models/shotgun_setup.dart';

/// Result of fitting a circular-Gaussian pattern to the pellets on a sheet.
class PatternFit {
  /// Estimated per-axis σ of the pattern (inches).
  final double sigmaInches;

  /// Estimated pattern centre / POI (inches from the aim point, Y up),
  /// corrected for sheet truncation.
  final Offset center;

  /// Radius of the largest circle around [center] that fits on the sheet.
  final double fitRadiusInches;

  /// Fraction of the *whole load* landing inside [fitRadiusInches].
  final double fractionInside;

  /// Radial quantiles about [center], ranked against the whole load (so
  /// pellets that missed the paper are accounted for). 0 when not observable.
  final double r50Inches;
  final double r75Inches;

  /// Predicted fraction of the load that landed off the sheet.
  final double offSheetFraction;

  /// Per-photo confidence in [0, 1].
  final double confidence;

  const PatternFit({
    required this.sigmaInches,
    required this.center,
    required this.fitRadiusInches,
    required this.fractionInside,
    required this.r50Inches,
    required this.r75Inches,
    required this.offSheetFraction,
    required this.confidence,
  });
}

/// Pure calibration maths (no I/O, no Flutter widgets) so it is unit-testable.
///
/// Model: pellets follow a 2-D circular Gaussian (Rayleigh radial) of σ about
/// the pattern centre. A square sheet truncates wide patterns, so instead of
/// radial quantiles of the detected pellets (which collapse when pellets miss
/// the paper) we use the fraction of the *whole load* inside the largest
/// on-sheet circle of radius R:
///
///   f = 1 − exp(−R² / 2σ²)  ⇒  σ = R / √(−2 ln(1 − f))
///
/// When nearly everything is on the sheet (f ≥ 0.9) the fraction estimator
/// gets noisy, so it is blended with the untruncated quantile estimates
/// R50 / 1.1774 and R75 / 1.6651.
class CalibrationMath {
  CalibrationMath._();

  static const minDistanceYards = 15.0;
  static const maxDistanceYards = 50.0;
  static const minMultiplier = 0.5;
  static const maxMultiplier = 2.0;

  /// Edge margin: holes right on the edge are often missed or cut.
  static const edgeMarginInches = 0.5;

  /// R50 = σ·√(2 ln 2), R75 = σ·√(2 ln 4).
  static final r50Factor = sqrt(2 * log(2)); // 1.1774
  static final r75Factor = sqrt(2 * log(4)); // 1.6651

  /// Warn when fewer than this fraction of the load is predicted on the sheet.
  static const overflowWarnOnSheet = 0.5;

  /// Mean-shift refinement steps (more steps wander onto noise clumps on
  /// sparse wide patterns).
  static const _meanShiftSteps = 1;

  static PatternFit fit({
    required List<Offset> pellets,
    required int expectedPelletCount,
    required double sheetSizeInches,
  }) {
    final half = sheetSizeInches / 2;
    final n = max(max(expectedPelletCount, pellets.length), 1);
    if (pellets.isEmpty) {
      return PatternFit(
        sigmaInches: 0,
        center: Offset.zero,
        fitRadiusInches: half - edgeMarginInches,
        fractionInside: 0,
        r50Inches: 0,
        r75Inches: 0,
        offSheetFraction: 1,
        confidence: 0,
      );
    }

    double radiusFor(Offset c) => max(
      half / 2 - edgeMarginInches,
      half - edgeMarginInches - max(c.dx.abs(), c.dy.abs()),
    );
    Offset clampCenter(Offset c) => Offset(
      c.dx.clamp(-half / 2, half / 2),
      c.dy.clamp(-half / 2, half / 2),
    );

    // Mean-shift from the centroid: the mean of the pellets inside a circle
    // moves towards the true pattern centre, undoing the truncation bias of
    // the plain centroid.
    var c = clampCenter(
      Offset(
        pellets.map((p) => p.dx).reduce((a, b) => a + b) / pellets.length,
        pellets.map((p) => p.dy).reduce((a, b) => a + b) / pellets.length,
      ),
    );
    for (var i = 0; i < _meanShiftSteps; i++) {
      final r = radiusFor(c);
      final inside = pellets.where((p) => (p - c).distance <= r).toList();
      if (inside.isEmpty) break;
      final next = clampCenter(
        Offset(
          inside.map((p) => p.dx).reduce((a, b) => a + b) / inside.length,
          inside.map((p) => p.dy).reduce((a, b) => a + b) / inside.length,
        ),
      );
      if ((next - c).distance < 1e-3) {
        c = next;
        break;
      }
      c = next;
    }

    final rFit = radiusFor(c);
    final dists = pellets.map((p) => (p - c).distance).toList()..sort();
    final nIn = dists.where((d) => d <= rFit).length;
    final fLo = max(0.5 / n, 0.01);
    final fHi = min(1 - 0.5 / n, 0.995);
    final f = (nIn / n).clamp(fLo, fHi);
    final sigmaF = rFit / sqrt(-2 * log(1 - f));

    // Quantiles ranked against the whole load (valid only inside rFit).
    double quantile(double q) {
      final k = (n * q).ceil();
      if (k < 1 || k > dists.length) return 0;
      final r = dists[k - 1];
      return r <= rFit ? r : 0;
    }

    final r50 = quantile(0.5);
    final r75 = quantile(0.75);
    final qs = <double>[
      if (r50 > 0) r50 / r50Factor,
      if (r75 > 0) r75 / r75Factor,
    ];
    var sigma = sigmaF;
    if (qs.isNotEmpty && f >= 0.9) {
      final sigmaQ = qs.reduce((a, b) => a + b) / qs.length;
      final w = ((f - 0.9) / 0.08).clamp(0.0, 1.0);
      sigma = (1 - w) * sigmaF + w * sigmaQ;
    }

    final onSheet = fractionOnSquare(sigma, c, half);

    // Confidence = statistical precision × detection-count consistency.
    // Off-sheet pellets are *expected* for wide patterns and are not
    // penalised: the count check compares against the predicted on-sheet
    // count, not the whole load.
    final l = -log(1 - f);
    final relSe = 0.5 * sqrt(f / ((1 - f) * n)) / l;
    final precision = 1 / (1 + pow(relSe / 0.1, 2));
    final expectedOnSheet = n * onSheet;
    final ratio = expectedOnSheet > 0 ? pellets.length / expectedOnSheet : 0.0;
    final consistency = ratio <= 0 ? 0.0 : (ratio <= 1 ? ratio : 1 / ratio);
    final confidence = (precision * consistency).clamp(0.0, 1.0).toDouble();

    // POI: truncation-corrected centroid. The plain centroid of on-sheet
    // pellets is pulled towards the sheet centre; invert the truncated-normal
    // mean per axis using the fitted σ.
    final poi = Offset(
      _untruncatedMean(
        pellets.map((p) => p.dx).reduce((a, b) => a + b) / pellets.length,
        sigma,
        half,
      ),
      _untruncatedMean(
        pellets.map((p) => p.dy).reduce((a, b) => a + b) / pellets.length,
        sigma,
        half,
      ),
    );

    return PatternFit(
      sigmaInches: sigma,
      center: poi,
      fitRadiusInches: rFit,
      fractionInside: nIn / n,
      r50Inches: r50,
      r75Inches: r75,
      offSheetFraction: (1 - onSheet).clamp(0.0, 1.0),
      confidence: confidence,
    );
  }

  /// Fraction of a circular Gaussian (σ, centre [c]) landing on a square of
  /// half-side [half] centred on the origin.
  static double fractionOnSquare(double sigma, Offset c, double half) {
    if (sigma <= 0) return 1;
    final s = sigma * sqrt2;
    double axis(double m) => 0.5 * (erf((half - m) / s) + erf((half + m) / s));
    return (axis(c.dx) * axis(c.dy)).clamp(0.0, 1.0);
  }

  /// Solve for μ such that the mean of N(μ, σ²) truncated to [−half, half]
  /// equals the observed mean [m].
  static double _untruncatedMean(double m, double sigma, double half) {
    if (sigma <= 0) return m;
    double phi(double z) => exp(-z * z / 2) / sqrt(2 * pi);
    double cdf(double z) => 0.5 * (1 + erf(z / sqrt2));
    var mu = m;
    for (var i = 0; i < 30; i++) {
      final a = (-half - mu) / sigma;
      final b = (half - mu) / sigma;
      final z = cdf(b) - cdf(a);
      if (z < 1e-9) break;
      mu = m - sigma * (phi(a) - phi(b)) / z;
      mu = mu.clamp(-half, half);
    }
    return mu;
  }

  /// Abramowitz & Stegun 7.1.26 (|error| < 1.5e-7).
  static double erf(double x) {
    final sign = x < 0 ? -1.0 : 1.0;
    final ax = x.abs();
    final t = 1 / (1 + 0.3275911 * ax);
    final y =
        1 -
        (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t -
                        0.284496736) *
                    t +
                0.254829592) *
            t *
            exp(-ax * ax);
    return sign * y;
  }

  /// Choke-smart default calibration distance (yards).
  static double recommendedDistanceYards(ShotgunSetup setup) {
    if (setup.shotSize.isBuckshot) return 20;
    return switch (setup.chokeType) {
      ChokeType.cylinder || ChokeType.skeet || ChokeType.improvedCylinder => 25,
      ChokeType.modified || ChokeType.improvedModified => 30,
      ChokeType.full => 35,
      ChokeType.extraFull => 40,
    };
  }

  /// σ multiplier = measured σ / model σ, clamped to a physical range.
  static double sigmaMultiplier(double measuredSigma, double modelSigma) {
    if (measuredSigma <= 0 || modelSigma <= 0) return 1.0;
    return (measuredSigma / modelSigma).clamp(minMultiplier, maxMultiplier);
  }
}
