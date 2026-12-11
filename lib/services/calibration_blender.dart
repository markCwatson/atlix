import 'dart:math';

import '../ballistics/calibration_math.dart';
import '../ballistics/pattern_engine.dart';
import '../models/calibration_record.dart';
import '../models/calibration_session.dart';
import '../models/shotgun_setup.dart';

/// Turns calibration photos into a [CalibrationRecord] for one profile.
class CalibrationBlender {
  CalibrationBlender._();

  /// Floor so a single poor photo still counts a little.
  static const minWeight = 0.05;

  /// σ multiplier implied by one session for [setup].
  static double sessionMultiplier(
    CalibrationSession session,
    ShotgunSetup setup,
  ) {
    var sigma = session.measuredSigmaInches;
    if (sigma <= 0 && session.pelletCoordinates.isNotEmpty) {
      sigma = session
          .copyWithPellets(session.pelletCoordinates, setup.pelletCount)
          .measuredSigmaInches;
    }
    return CalibrationMath.sigmaMultiplier(
      sigma,
      PatternEngine.modelSigmaInches(setup, session.distanceYards),
    );
  }

  /// Bounded aggregate confidence from the summed photo weights.
  static double aggregateFromWeight(double weightSum) =>
      (1 - exp(-weightSum)).clamp(0.0, 1.0);

  /// Blend [session] into [existing] (confidence-weighted running mean).
  ///
  /// A stale or legacy [existing] record (different load/choke, or v1
  /// maths) is discarded rather than mixed in.
  static CalibrationRecord blend({
    CalibrationRecord? existing,
    required CalibrationSession session,
    required ShotgunSetup setup,
  }) {
    final fp = setup.calibrationFingerprint;
    final prior =
        (existing == null || existing.isLegacy || existing.isStaleFor(fp))
        ? null
        : existing;
    final w = max(session.sessionConfidence, minWeight);
    final d = max(session.distanceYards, 1.0);
    final mult = sessionMultiplier(session, setup);
    final poiX = session.poiOffsetXInches / d;
    final poiY = session.poiOffsetYInches / d;

    if (prior == null || prior.weightSum <= 0) {
      return CalibrationRecord(
        setupId: setup.id,
        sigmaMultiplier: mult,
        poiXInchesPerYard: poiX,
        poiYInchesPerYard: poiY,
        sampleCount: 1,
        weightSum: w,
        aggregateConfidence: aggregateFromWeight(w),
        calibrationDistanceYards: d,
        fingerprint: fp,
      );
    }
    final w0 = prior.weightSum;
    final total = w0 + w;
    double mix(double a, double b) => (a * w0 + b * w) / total;
    return CalibrationRecord(
      setupId: setup.id,
      sigmaMultiplier: mix(prior.sigmaMultiplier, mult),
      poiXInchesPerYard: mix(prior.poiXInchesPerYard, poiX),
      poiYInchesPerYard: mix(prior.poiYInchesPerYard, poiY),
      sampleCount: prior.sampleCount + 1,
      weightSum: total,
      aggregateConfidence: aggregateFromWeight(total),
      calibrationDistanceYards: mix(prior.calibrationDistanceYards, d),
      fingerprint: fp,
      ellipseRatio: prior.ellipseRatio,
      ellipseAngleDeg: prior.ellipseAngleDeg,
    );
  }

  /// Rebuild a record from stored sessions (used to migrate legacy records).
  static CalibrationRecord? rebuild(
    List<CalibrationSession> sessions,
    ShotgunSetup setup,
  ) {
    CalibrationRecord? rec;
    // Sessions are stored newest-first; replay oldest-first.
    for (final s in sessions.reversed) {
      if (s.pelletCoordinates.isEmpty) continue;
      final fresh = s.copyWithPellets(s.pelletCoordinates, setup.pelletCount);
      rec = blend(existing: rec, session: fresh, setup: setup);
    }
    return rec;
  }
}
