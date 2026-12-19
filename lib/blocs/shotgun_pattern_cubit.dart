import 'dart:io';

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../models/calibration_record.dart';
import '../models/calibration_session.dart';
import '../models/pattern_result.dart';
import '../models/shotgun_setup.dart';
import '../models/weapon_profile.dart';
import '../services/pattern_calibrator.dart';
import '../ballistics/max_range.dart';
import '../ballistics/pattern_engine.dart';
import '../services/calibration_blender.dart';
import '../services/shotgun_service.dart';

// ── States ───────────────────────────────────────────────────────────

abstract class ShotgunPatternState extends Equatable {
  const ShotgunPatternState();
  @override
  List<Object?> get props => [];
}

class PatternIdle extends ShotgunPatternState {
  const PatternIdle();
}

class PatternComputing extends ShotgunPatternState {
  const PatternComputing();
}

class PatternReady extends ShotgunPatternState {
  final PatternResult result;
  final ShotgunSetup setup;
  final double? shooterLat;
  final double? shooterLon;
  final double? targetLat;
  final double? targetLon;
  final String? lineId;

  /// True when the pattern was computed from a user-picked shooter origin
  /// instead of the current location.
  final bool customOrigin;
  const PatternReady(
    this.result, {
    required this.setup,
    this.shooterLat,
    this.shooterLon,
    this.targetLat,
    this.targetLon,
    this.lineId,
    this.customOrigin = false,
  });
  @override
  List<Object?> get props => [
    result,
    setup,
    shooterLat,
    shooterLon,
    targetLat,
    targetLon,
    lineId,
    customOrigin,
  ];
}

class PatternError extends ShotgunPatternState {
  final String message;
  const PatternError(this.message);
  @override
  List<Object?> get props => [message];
}

// Calibration sub-states
class CalibrationAnalyzing extends ShotgunPatternState {
  const CalibrationAnalyzing();
}

class CalibrationReady extends ShotgunPatternState {
  final CalibrationSession session;
  final PatternResult before;
  final PatternResult after;
  final ShotgunSetup setup;
  final Uint8List rectifiedImage;
  const CalibrationReady({
    required this.session,
    required this.before,
    required this.after,
    required this.setup,
    required this.rectifiedImage,
  });
  @override
  List<Object?> get props => [session, before, after, setup, rectifiedImage];
}

class CalibrationError extends ShotgunPatternState {
  final String message;
  const CalibrationError(this.message);
  @override
  List<Object?> get props => [message];
}

// ── Cubit ────────────────────────────────────────────────────────────

class ShotgunPatternCubit extends Cubit<ShotgunPatternState> {
  final PatternEngine _engine;
  final ShotgunService _service;
  final PatternCalibrator _calibrator;

  ShotgunPatternCubit({
    required PatternEngine engine,
    required ShotgunService service,
    PatternCalibrator? calibrator,
  }) : _engine = engine,
       _service = service,
       _calibrator = calibrator ?? PatternCalibrator(),
       super(const PatternIdle());

  /// The pattern on screen before a calibration flow started, restored when
  /// the flow finishes so no coordinate-less result pops a stray map card.
  ShotgunPatternState? _beforeCalibration;

  Future<CalibrationRecord?> _loadCal(ShotgunSetup setup) =>
      _service.loadCalibrationFor(setup);

  /// Predict pattern at a given distance using stored calibration if available.
  Future<void> predict({
    required ShotgunSetup setup,
    required double distanceYards,
    double? shooterLat,
    double? shooterLon,
    double? targetLat,
    double? targetLon,
    String? lineId,
    bool customOrigin = false,
  }) async {
    emit(const PatternComputing());
    if (exceedsMaxRange(distanceYards, WeaponType.shotgun)) {
      emit(PatternError(targetTooFarMessage(WeaponType.shotgun)));
      return;
    }
    try {
      // Calibration is looked up strictly by this profile's own id.
      final calibration = await _loadCal(setup);

      final result = _engine.predict(
        setup: setup,
        distanceYards: distanceYards,
        calibration: calibration,
      );

      emit(
        PatternReady(
          result,
          setup: setup,
          shooterLat: shooterLat,
          shooterLon: shooterLon,
          targetLat: targetLat,
          targetLon: targetLon,
          lineId: lineId,
          customOrigin: customOrigin,
        ),
      );
    } catch (e) {
      emit(PatternError('Pattern prediction failed: $e'));
    }
  }

  /// Remember the on-screen pattern so it can be restored after calibrating.
  void beginCalibration() {
    final current = state;
    if (current is PatternReady || current is PatternIdle) {
      _beforeCalibration = current;
    }
  }

  /// Analyse a calibration photo and emit before/after prediction comparisons.
  Future<void> analyzePhoto({
    required File imageFile,
    required ShotgunSetup setup,
    required double distanceYards,
    double sheetSizeInches = 24.0,
  }) async {
    beginCalibration();
    emit(const CalibrationAnalyzing());
    try {
      final analysis = await _calibrator.analyze(
        imageFile,
        expectedPelletCount: setup.pelletCount,
        sheetSizeInches: sheetSizeInches,
        distanceYards: distanceYards,
      );
      emit(
        await buildCalibrationReady(
          session: analysis.session,
          setup: setup,
          rectifiedImage: analysis.rectifiedImage,
        ),
      );
    } catch (e) {
      emit(CalibrationError('Calibration failed: $e'));
    }
  }

  /// Before/after comparison for a session at its own calibration distance.
  @visibleForTesting
  Future<CalibrationReady> buildCalibrationReady({
    required CalibrationSession session,
    required ShotgunSetup setup,
    required Uint8List rectifiedImage,
  }) async {
    final d = session.distanceYards;
    final before = _engine.predict(setup: setup, distanceYards: d);
    final after = await previewCalibration(
      session: session,
      setup: setup,
      distanceYards: d,
    );
    return CalibrationReady(
      session: session,
      before: before,
      after: after,
      setup: setup,
      rectifiedImage: rectifiedImage,
    );
  }

  /// Accept the most recent calibration and persist it to this profile only.
  Future<CalibrationRecord> acceptCalibration({
    required CalibrationSession session,
    required ShotgunSetup setup,
    required double distanceYards,
  }) async {
    final existing = await _loadCal(setup);
    final record = CalibrationBlender.blend(
      existing: existing,
      session: session,
      setup: setup,
    );
    await _service.saveCalibration(setup.id, record);
    await _service.saveSession(setup.id, session);
    await _restoreAfterCalibration();
    return record;
  }

  /// Leave the calibration flow without saving.
  Future<void> cancelCalibration() => _restoreAfterCalibration();

  Future<void> _restoreAfterCalibration() async {
    final prev = _beforeCalibration;
    _beforeCalibration = null;
    if (prev is PatternReady) {
      // Re-predict the pattern that was on screen with the latest calibration.
      final calibration = await _loadCal(prev.setup);
      emit(
        PatternReady(
          _engine.predict(
            setup: prev.setup,
            distanceYards: prev.result.distanceYards,
            calibration: calibration,
          ),
          setup: prev.setup,
          shooterLat: prev.shooterLat,
          shooterLon: prev.shooterLon,
          targetLat: prev.targetLat,
          targetLon: prev.targetLon,
          lineId: prev.lineId,
          customOrigin: prev.customOrigin,
        ),
      );
    } else if (state is! PatternReady) {
      emit(const PatternIdle());
    }
  }

  /// Preview what the calibrated result would look like for an edited session
  /// without persisting anything. Returns the "after" [PatternResult].
  Future<PatternResult> previewCalibration({
    required CalibrationSession session,
    required ShotgunSetup setup,
    required double distanceYards,
  }) async {
    final existing = await _loadCal(setup);
    final tentative = CalibrationBlender.blend(
      existing: existing,
      session: session,
      setup: setup,
    );
    return _engine.predict(
      setup: setup,
      distanceYards: distanceYards,
      calibration: tentative,
    );
  }

  /// Shows the "too far" error banner without computing a shot. Used by the
  /// map when a target is beyond the weapon's maximum range, before any pin
  /// or line is drawn.
  void showTooFar(String message) => emit(PatternError(message));

  void clear() => emit(const PatternIdle());

  /// Re-show a previously computed pattern (e.g. when tapping a saved line).
  /// Re-predicts using stored calibration so post-calibration results are
  /// reflected even if the original cached result was uncalibrated.
  Future<void> show(
    PatternResult result, {
    required ShotgunSetup setup,
    double? shooterLat,
    double? shooterLon,
    double? targetLat,
    double? targetLon,
    String? lineId,
    bool customOrigin = false,
  }) async {
    final calibration = await _loadCal(setup);
    final fresh = _engine.predict(
      setup: setup,
      distanceYards: result.distanceYards,
      calibration: calibration,
    );

    emit(
      PatternReady(
        fresh,
        setup: setup,
        shooterLat: shooterLat,
        shooterLon: shooterLon,
        targetLat: targetLat,
        targetLon: targetLon,
        lineId: lineId,
        customOrigin: customOrigin,
      ),
    );
  }
}
