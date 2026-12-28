import 'dart:math' show max, min, pow;

import '../ballistics/conversions.dart';
import '../models/hike_calorie_profile.dart';
import '../models/hike_track.dart';

/// Result of estimating gross energy expenditure for a hike track.
class HikeCalorieEstimate {
  /// Estimated gross calories burned (kcal), including resting & standing
  /// metabolic cost during active hike time (paused time excluded).
  final double totalKcal;

  /// Active seconds classified as moving (speed >= minMovingSpeedMs).
  final double movingSeconds;

  /// Active seconds classified as standing / stationary.
  final double standingSeconds;

  /// Average whole-body metabolic power across active time (watts).
  final double averageWatts;

  /// Inputs used for this estimate (stored alongside saved hikes for
  /// transparency and retroactive refresh).
  final double bodyWeightKg;
  final double packWeightKg;
  final double terrainFactor;
  final bool usedDefaultBodyWeight;

  const HikeCalorieEstimate({
    required this.totalKcal,
    required this.movingSeconds,
    required this.standingSeconds,
    required this.averageWatts,
    required this.bodyWeightKg,
    required this.packWeightKg,
    required this.terrainFactor,
    required this.usedDefaultBodyWeight,
  });

  factory HikeCalorieEstimate.zero(HikeCalorieProfile profile) =>
      HikeCalorieEstimate(
        totalKcal: 0,
        movingSeconds: 0,
        standingSeconds: 0,
        averageWatts: 0,
        bodyWeightKg: profile.effectiveBodyWeightKg,
        packWeightKg: profile.effectivePackWeightKg,
        terrainFactor: profile.terrain.factor,
        usedDefaultBodyWeight: !profile.hasCustomBodyWeight,
      );
}

/// Estimates gross hike calorie expenditure using the U.S. Army Research
/// Institute of Environmental Medicine (USARIEM) Load Carriage Decision Aid
/// (LCDA) backpacking equation with graded walking and terrain factors.
///
/// Published models & citations:
/// 1. Looney, D. P., Lavoie, E. M., Vangala, S. V., Holden, L. D.,
///    Figueiredo, P. S., Friedl, K. E., & Potter, A. W. (2022).
///    "Modeling the Metabolic Costs of Heavy Military Backpacking."
///    Medicine & Science in Sports & Exercise, 54(4), 646-654.
///    Equations 2, 3 & 4 (PMC8919998):
///      M_dot (W/kg) = M_rest + [0.19 + eta * (1.78*S^0.58 + 0.27*S^4 + M_grade)]
///                              * (1 + 1.96 * L_Bp^1.36)
/// 2. Looney, D. P., Santee, W. R., Hansen, E. O., Bonventre, P. J.,
///    Chalmers, C. R., & Potter, A. W. (2019).
///    "Estimating Energy Expenditure during Level, Uphill, and Downhill Walking."
///    Medicine & Science in Sports & Exercise, 51(9), 1954-1959.
///    Graded walking term (rewritten for decimal grade G = rise/run):
///      M_grade (W/kg) = 34 * S * G * (1 - 1.05^(1 - 1.1^(100*G + 32)))
///    Unloaded standing metabolic rate = 1.44 W/kg => M_rest = 1.25 W/kg
///    (since standing adds +0.19 W/kg in Eq. 2).
/// 3. Soule, R. G., & Goldman, R. F. (1972), J. Appl. Physiol. 32(5):706-708,
///    and Pandolf, K. B., Givoni, B., & Goldman, R. F. (1977),
///    J. Appl. Physiol. 43(4):577-581 (Fig. 5) for terrain coefficients (eta).
///
/// Why LCDA (2019/2022) over Pandolf (1977) + Santee (2003):
/// - Captures nonlinear heavy backpack costs during walking (validated up to
///   66% body mass; Pandolf underestimates slow walking and heavy packs).
/// - Smoothly models the J-shaped downhill metabolic curve (energy savings
///   around -10% grade and eccentric braking costs on steep descents) in a
///   single continuous equation without a discontinuity at 0% grade.
/// - Includes standing/resting cost natively for stops.
class HikeCalorieCalculator {
  const HikeCalorieCalculator._();

  /// Assumed resting metabolic rate (W/kg) when only body mass is known.
  /// Gives 1.25 + 0.19 = 1.44 W/kg unloaded standing rate, matching Looney
  /// et al. (2019).
  static const double defaultRestMetabolicRateWPerKg = 1.25;

  /// Thermochemical kilocalorie in joules (exact NIST/ISO definition).
  static const double joulesPerKcal = 4184.0;

  /// Speeds below this threshold (0.25 m/s = 0.9 km/h = 0.56 mph) are treated
  /// as standing/stationary to reject GPS jitter during stops.
  static const double minMovingSpeedMs = 0.25;

  /// Upper walking speed clamp (2.5 m/s = 9.0 km/h = 5.6 mph) so GPS
  /// teleports or vehicle glitches cannot blow up the S^4 term.
  static const double maxWalkingSpeedMs = 2.5;

  /// Minimum horizontal distance within a resampling window to count as
  /// walking rather than GPS drift.
  static const double minWindowMovingDistanceMeters = 3.0;

  /// Valid decimal grade bounds (-40% to +40%, matching Looney et al. 2019
  /// validation range of -36% to +40%).
  static const double minGradeDecimal = -0.40;
  static const double maxGradeDecimal = 0.40;

  /// Track resampling window thresholds to tame GPS altitude & speed noise.
  static const double minWindowDistanceMeters = 20.0;
  static const double minWindowDurationSeconds = 15.0;

  /// Radius of the centered moving average used to smooth GPS altitude
  /// (radius 2 => up to 5-point centered window).
  static const int elevationSmoothRadius = 2;

  /// Inter-point time gap above which excess wall-clock time (beyond
  /// activeDurationSeconds) is treated as a pause gap and trimmed.
  static const double pauseGapThresholdSeconds = 30.0;

  /// LCDA graded walking term (Equation 3 of Looney et al., 2022; Looney
  /// et al., 2019), in W/kg.
  ///
  /// [speedMs] is walking speed in m/s; [gradeDecimal] is rise/run (e.g.
  /// +0.10 for +10% uphill, -0.10 for -10% downhill).
  static double gradeTermWPerKg(double speedMs, double gradeDecimal) {
    if (speedMs <= 0 || gradeDecimal == 0) return 0.0;
    final g = gradeDecimal.clamp(minGradeDecimal, maxGradeDecimal);
    final gPct = 100.0 * g;
    final inner = 1.0 - pow(1.1, gPct + 32.0).toDouble();
    final factor = 1.0 - pow(1.05, inner).toDouble();
    return 34.0 * speedMs * g * factor;
  }

  /// Standing metabolic rate (S = 0) in W/kg for a given [loadRatio] (L/W).
  static double standingMetabolicRateWPerKg({
    required double loadRatio,
    double restWPerKg = defaultRestMetabolicRateWPerKg,
  }) {
    final l = loadRatio.clamp(0.0, 1.5);
    final loadMult = 1.0 + 1.96 * pow(l, 1.36).toDouble();
    return restWPerKg + 0.19 * loadMult;
  }

  /// Whole-body mass-specific gross metabolic rate (W/kg) from LCDA Equation 4.
  static double metabolicRateWPerKg({
    required double speedMs,
    required double gradeDecimal,
    required double loadRatio,
    double terrainFactor = 1.1,
    double restWPerKg = defaultRestMetabolicRateWPerKg,
  }) {
    final l = loadRatio.clamp(0.0, 1.5);
    final eta = terrainFactor.clamp(0.5, 5.0);
    final loadMult = 1.0 + 1.96 * pow(l, 1.36).toDouble();
    final standing = restWPerKg + 0.19 * loadMult;

    if (!speedMs.isFinite || speedMs < minMovingSpeedMs) {
      return standing;
    }

    final s = speedMs.clamp(0.0, maxWalkingSpeedMs);
    final g = gradeDecimal.isFinite
        ? gradeDecimal.clamp(minGradeDecimal, maxGradeDecimal)
        : 0.0;

    final mGrade = gradeTermWPerKg(s, g);
    final walking =
        1.78 * pow(s, 0.58).toDouble() + 0.27 * pow(s, 4.0).toDouble() + mGrade;
    final total = restWPerKg + (0.19 + eta * walking) * loadMult;

    // Walking cannot burn less energy than standing with the same load.
    return max(standing, total);
  }

  /// Gross energy expenditure (kcal) for a single uniform segment.
  static double segmentKcal({
    required double bodyWeightKg,
    required double packWeightKg,
    required double speedMs,
    required double gradeDecimal,
    required double durationSeconds,
    double terrainFactor = 1.1,
    double restWPerKg = defaultRestMetabolicRateWPerKg,
  }) {
    if (durationSeconds <= 0 || bodyWeightKg <= 0) return 0.0;
    final loadRatio = packWeightKg > 0 ? packWeightKg / bodyWeightKg : 0.0;
    final wPerKg = metabolicRateWPerKg(
      speedMs: speedMs,
      gradeDecimal: gradeDecimal,
      loadRatio: loadRatio,
      terrainFactor: terrainFactor,
      restWPerKg: restWPerKg,
    );
    return (wPerKg * bodyWeightKg * durationSeconds) / joulesPerKcal;
  }

  /// Standing gross energy expenditure (kcal) for [durationSeconds].
  static double standingKcal({
    required HikeCalorieProfile profile,
    required double durationSeconds,
    double restWPerKg = defaultRestMetabolicRateWPerKg,
  }) {
    if (durationSeconds <= 0) return 0.0;
    final wPerKg = standingMetabolicRateWPerKg(
      loadRatio: profile.loadRatio,
      restWPerKg: restWPerKg,
    );
    return (wPerKg * profile.effectiveBodyWeightKg * durationSeconds) /
        joulesPerKcal;
  }

  /// Smooth raw GPS altitudes with a 5-point binomial (Gaussian-like) kernel
  /// [1, 4, 6, 4, 1] / 16 to suppress vertical GPS jitter while preserving
  /// true linear slopes without distortion.
  static List<double> smoothElevations(List<HikePoint> points) {
    final n = points.length;
    if (n == 0) return const [];
    const weights = [1.0, 4.0, 6.0, 4.0, 1.0];
    final out = List<double>.filled(n, 0.0);
    for (var i = 0; i < n; i++) {
      var sum = 0.0;
      var weightSum = 0.0;
      for (var offset = -2; offset <= 2; offset++) {
        final idx = (i + offset).clamp(0, n - 1);
        final alt = points[idx].altitudeMeters;
        if (alt.isFinite) {
          final w = weights[offset + 2];
          sum += alt * w;
          weightSum += w;
        }
      }
      out[i] = weightSum > 0 ? sum / weightSum : 0.0;
    }
    return out;
  }

  /// Estimate gross calories burned across a full or in-progress hike track.
  ///
  /// Uses smoothed altitudes and 20 m / 15 s resampling windows to filter GPS
  /// noise, trims pause gaps when point timestamps span longer than
  /// [activeDurationSeconds], and adds standing metabolic cost for any active
  /// stationary time after the last GPS fix.
  static HikeCalorieEstimate estimateTrack({
    required List<HikePoint> points,
    required int activeDurationSeconds,
    required HikeCalorieProfile profile,
    double? fallbackDistanceMeters,
    double? fallbackElevGainMeters,
    double? fallbackElevLossMeters,
  }) {
    if (activeDurationSeconds <= 0) {
      return HikeCalorieEstimate.zero(profile);
    }

    final bodyKg = profile.effectiveBodyWeightKg;
    final packKg = profile.effectivePackWeightKg;
    final eta = profile.terrain.factor;
    final activeSec = activeDurationSeconds.toDouble();

    if (points.length < 2) {
      return _estimateFromSummary(
        activeSec: activeSec,
        distanceMeters: fallbackDistanceMeters ?? 0.0,
        elevGainMeters: fallbackElevGainMeters ?? 0.0,
        elevLossMeters: fallbackElevLossMeters ?? 0.0,
        profile: profile,
      );
    }

    final smoothedAlt = smoothElevations(points);
    final rawSteps = <_RawStep>[];
    var rawTotalDt = 0.0;

    for (var i = 1; i < points.length; i++) {
      final prev = points[i - 1];
      final curr = points[i];
      final dt = curr.timestamp.difference(prev.timestamp).inMilliseconds /
          1000.0;
      if (dt <= 0) continue;
      final dist = haversineMeters(prev.lat, prev.lon, curr.lat, curr.lon);
      final dElev = smoothedAlt[i] - smoothedAlt[i - 1];
      rawSteps.add(_RawStep(dt: dt, dist: dist, dElev: dElev));
      rawTotalDt += dt;
    }

    if (rawSteps.isEmpty) {
      return _estimateFromSummary(
        activeSec: activeSec,
        distanceMeters: fallbackDistanceMeters ?? 0.0,
        elevGainMeters: fallbackElevGainMeters ?? 0.0,
        elevLossMeters: fallbackElevLossMeters ?? 0.0,
        profile: profile,
      );
    }

    // Reconcile pause gaps: when the user pauses and later resumes, point
    // timestamps span longer than activeDurationSeconds. Trim the largest
    // gaps (> 30 s) by the pause excess and break windows across pauses.
    var excess = rawTotalDt - activeSec;
    if (excess > 1.0) {
      final gapIndices = <int>[
        for (var i = 0; i < rawSteps.length; i++)
          if (rawSteps[i].dt > pauseGapThresholdSeconds) i,
      ]..sort((a, b) => rawSteps[b].dt.compareTo(rawSteps[a].dt));

      for (final idx in gapIndices) {
        if (excess <= 0.5) break;
        final step = rawSteps[idx];
        final trim = min(step.dt, excess);
        rawSteps[idx] = _RawStep(
          dt: step.dt - trim,
          dist: trim >= step.dt - 1e-6 ? 0.0 : step.dist,
          dElev: trim >= step.dt - 1e-6 ? 0.0 : step.dElev,
          isBreakAfter: true,
        );
        excess -= trim;
      }
    }

    // Recompute remaining duration; if still slightly above activeSec, scale
    // step durations proportionally so total integrated time never exceeds
    // activeDurationSeconds.
    var remainingDt = 0.0;
    for (final s in rawSteps) {
      remainingDt += s.dt;
    }
    final dtScale =
        remainingDt > activeSec && remainingDt > 0 ? activeSec / remainingDt : 1.0;

    // Resample into >= 20 m or >= 15 s windows and integrate LCDA energy.
    var totalKcal = 0.0;
    var movingSec = 0.0;
    var standingSec = 0.0;

    var winDist = 0.0;
    var winElev = 0.0;
    var winDt = 0.0;

    void flushWindow() {
      if (winDt <= 0) return;
      final speed = winDist / winDt;
      if (winDist < minWindowMovingDistanceMeters ||
          speed < minMovingSpeedMs) {
        totalKcal += standingKcal(profile: profile, durationSeconds: winDt);
        standingSec += winDt;
      } else {
        final grade = (winElev / winDist).clamp(
          minGradeDecimal,
          maxGradeDecimal,
        );
        totalKcal += segmentKcal(
          bodyWeightKg: bodyKg,
          packWeightKg: packKg,
          speedMs: speed,
          gradeDecimal: grade,
          durationSeconds: winDt,
          terrainFactor: eta,
        );
        movingSec += winDt;
      }
      winDist = 0.0;
      winElev = 0.0;
      winDt = 0.0;
    }

    for (final step in rawSteps) {
      final dt = step.dt * dtScale;
      if (dt > 0) {
        winDist += step.dist;
        winElev += step.dElev;
        winDt += dt;
        if (winDist >= minWindowDistanceMeters ||
            winDt >= minWindowDurationSeconds) {
          flushWindow();
        }
      }
      if (step.isBreakAfter) {
        flushWindow();
      }
    }
    flushWindow();

    // Any remaining active time after the last GPS fix (e.g. hiker stopped
    // without pausing while distanceFilter suppressed new GPS fixes) accrues
    // standing metabolic cost.
    final integratedSec = movingSec + standingSec;
    if (integratedSec < activeSec) {
      final tailStand = activeSec - integratedSec;
      totalKcal += standingKcal(profile: profile, durationSeconds: tailStand);
      standingSec += tailStand;
    }

    final totalSec = movingSec + standingSec;
    final avgWatts = totalSec > 0 ? (totalKcal * joulesPerKcal) / totalSec : 0.0;

    return HikeCalorieEstimate(
      totalKcal: totalKcal,
      movingSeconds: movingSec,
      standingSeconds: standingSec,
      averageWatts: avgWatts,
      bodyWeightKg: bodyKg,
      packWeightKg: packKg,
      terrainFactor: eta,
      usedDefaultBodyWeight: !profile.hasCustomBodyWeight,
    );
  }

  /// Fallback estimate when a hike has fewer than 2 GPS points (e.g. very
  /// short hike or summary-only record).
  static HikeCalorieEstimate _estimateFromSummary({
    required double activeSec,
    required double distanceMeters,
    required double elevGainMeters,
    required double elevLossMeters,
    required HikeCalorieProfile profile,
  }) {
    final bodyKg = profile.effectiveBodyWeightKg;
    final packKg = profile.effectivePackWeightKg;
    final eta = profile.terrain.factor;

    if (distanceMeters < minWindowMovingDistanceMeters ||
        (distanceMeters / activeSec) < minMovingSpeedMs) {
      final kcal = standingKcal(profile: profile, durationSeconds: activeSec);
      return HikeCalorieEstimate(
        totalKcal: kcal,
        movingSeconds: 0,
        standingSeconds: activeSec,
        averageWatts: (kcal * joulesPerKcal) / activeSec,
        bodyWeightKg: bodyKg,
        packWeightKg: packKg,
        terrainFactor: eta,
        usedDefaultBodyWeight: !profile.hasCustomBodyWeight,
      );
    }

    final speed = distanceMeters / activeSec;
    final totalVert = elevGainMeters + elevLossMeters;
    double kcal;
    if (totalVert > 0) {
      // Split distance/time proportionally between uphill and downhill
      // portions to preserve asymmetric uphill vs downhill costs.
      final upFrac = elevGainMeters / totalVert;
      final downFrac = elevLossMeters / totalVert;
      kcal = 0.0;
      if (upFrac > 0) {
        final upDist = distanceMeters * upFrac;
        final upGrade = upDist > 0 ? elevGainMeters / upDist : 0.0;
        kcal += segmentKcal(
          bodyWeightKg: bodyKg,
          packWeightKg: packKg,
          speedMs: speed,
          gradeDecimal: upGrade,
          durationSeconds: activeSec * upFrac,
          terrainFactor: eta,
        );
      }
      if (downFrac > 0) {
        final downDist = distanceMeters * downFrac;
        final downGrade = downDist > 0 ? -elevLossMeters / downDist : 0.0;
        kcal += segmentKcal(
          bodyWeightKg: bodyKg,
          packWeightKg: packKg,
          speedMs: speed,
          gradeDecimal: downGrade,
          durationSeconds: activeSec * downFrac,
          terrainFactor: eta,
        );
      }
    } else {
      kcal = segmentKcal(
        bodyWeightKg: bodyKg,
        packWeightKg: packKg,
        speedMs: speed,
        gradeDecimal: 0.0,
        durationSeconds: activeSec,
        terrainFactor: eta,
      );
    }

    return HikeCalorieEstimate(
      totalKcal: kcal,
      movingSeconds: activeSec,
      standingSeconds: 0,
      averageWatts: (kcal * joulesPerKcal) / activeSec,
      bodyWeightKg: bodyKg,
      packWeightKg: packKg,
      terrainFactor: eta,
      usedDefaultBodyWeight: !profile.hasCustomBodyWeight,
    );
  }

  /// Convenience helper for estimating a saved [HikeTrack].
  static HikeCalorieEstimate estimateSavedTrack(
    HikeTrack track,
    HikeCalorieProfile profile,
  ) => estimateTrack(
    points: track.points,
    activeDurationSeconds: track.activeDurationSeconds,
    profile: profile,
    fallbackDistanceMeters: track.totalDistanceMeters,
    fallbackElevGainMeters: track.elevationGainMeters,
    fallbackElevLossMeters: track.elevationLossMeters,
  );

  /// Formats a calorie estimate as e.g. "568 kcal", or "-- kcal" if null.
  static String formatKcal(double? kcal) {
    if (kcal == null || kcal.isNaN || kcal.isInfinite) return '-- kcal';
    return '${kcal.round()} kcal';
  }
}

class _RawStep {
  final double dt;
  final double dist;
  final double dElev;
  final bool isBreakAfter;

  const _RawStep({
    required this.dt,
    required this.dist,
    required this.dElev,
    this.isBreakAfter = false,
  });
}
