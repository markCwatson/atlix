import 'package:equatable/equatable.dart';

/// Persisted calibration for exactly one shotgun profile (`cal_<profileId>`).
///
/// Schema v2: a single σ multiplier relative to the PE model, plus an angular
/// POI offset (inches per yard) so the offset scales linearly with range.
class CalibrationRecord extends Equatable {
  static const currentSchema = 2;

  /// Legacy (v1) records assumed this distance (the old default).
  static const legacyDistanceYards = 20.0;

  final String setupId;

  /// Measured σ ÷ model σ. 1.0 = gun patterns exactly like the model.
  final double sigmaMultiplier;

  /// POI offset in inches per yard of range (X = right, Y = up).
  final double poiXInchesPerYard;
  final double poiYInchesPerYard;

  final int sampleCount;

  /// Sum of per-photo confidence weights (used for weighted blending).
  final double weightSum;

  /// Bounded aggregate confidence in [0, 1].
  final double aggregateConfidence;

  /// Confidence-weighted mean distance the photos were shot at.
  final double calibrationDistanceYards;

  /// Fingerprint of the load/choke the calibration was measured with.
  final String? fingerprint;

  /// True when this record was read from the legacy v1 schema and must be
  /// rebuilt (its multipliers came from the broken dual-ratio maths).
  final bool isLegacy;

  // Reserved for future elliptical pattern modeling
  final double? ellipseRatio;
  final double? ellipseAngleDeg;

  const CalibrationRecord({
    required this.setupId,
    required this.sigmaMultiplier,
    this.poiXInchesPerYard = 0,
    this.poiYInchesPerYard = 0,
    required this.sampleCount,
    double? weightSum,
    required this.aggregateConfidence,
    this.calibrationDistanceYards = legacyDistanceYards,
    this.fingerprint,
    this.isLegacy = false,
    this.ellipseRatio,
    this.ellipseAngleDeg,
  }) : weightSum = weightSum ?? aggregateConfidence;

  /// POI offset (inches) at [distanceYards].
  double poiXAt(double distanceYards) => poiXInchesPerYard * distanceYards;
  double poiYAt(double distanceYards) => poiYInchesPerYard * distanceYards;

  /// True when the record was measured for a different load/choke.
  bool isStaleFor(String currentFingerprint) =>
      fingerprint != null && fingerprint != currentFingerprint;

  Map<String, dynamic> toJson() => {
    'schemaVersion': currentSchema,
    'setupId': setupId,
    'sigmaMultiplier': sigmaMultiplier,
    'poiXInchesPerYard': poiXInchesPerYard,
    'poiYInchesPerYard': poiYInchesPerYard,
    'sampleCount': sampleCount,
    'weightSum': weightSum,
    'aggregateConfidence': aggregateConfidence,
    'calibrationDistanceYards': calibrationDistanceYards,
    if (fingerprint != null) 'fingerprint': fingerprint,
    if (ellipseRatio != null) 'ellipseRatio': ellipseRatio,
    if (ellipseAngleDeg != null) 'ellipseAngleDeg': ellipseAngleDeg,
  };

  static double _d(Object? v, double fallback) =>
      v is num && v.isFinite ? v.toDouble() : fallback;

  /// Tolerant of the legacy v1 schema (diameterMultiplier / sigmaMultiplier /
  /// raw-inch POI). Legacy records are flagged [isLegacy] with a neutral
  /// multiplier so the broken values are never applied.
  factory CalibrationRecord.fromJson(Map<String, dynamic> json) {
    final schema = (json['schemaVersion'] as num?)?.toInt() ?? 1;
    final setupId = json['setupId'] as String? ?? '';
    final count = (json['sampleCount'] as num?)?.toInt() ?? 0;
    final agg = _d(json['aggregateConfidence'], 0).clamp(0.0, 1.0).toDouble();
    final ellipseRatio = (json['ellipseRatio'] as num?)?.toDouble();
    final ellipseAngle = (json['ellipseAngleDeg'] as num?)?.toDouble();
    if (schema < 2) {
      return CalibrationRecord(
        setupId: setupId,
        sigmaMultiplier: 1.0,
        poiXInchesPerYard:
            _d(json['poiOffsetXInches'], 0) / legacyDistanceYards,
        poiYInchesPerYard:
            _d(json['poiOffsetYInches'], 0) / legacyDistanceYards,
        sampleCount: count,
        aggregateConfidence: agg,
        isLegacy: true,
        ellipseRatio: ellipseRatio,
        ellipseAngleDeg: ellipseAngle,
      );
    }
    return CalibrationRecord(
      setupId: setupId,
      sigmaMultiplier: _d(json['sigmaMultiplier'], 1.0),
      poiXInchesPerYard: _d(json['poiXInchesPerYard'], 0),
      poiYInchesPerYard: _d(json['poiYInchesPerYard'], 0),
      sampleCount: count,
      weightSum: _d(json['weightSum'], agg),
      aggregateConfidence: agg,
      calibrationDistanceYards: _d(
        json['calibrationDistanceYards'],
        legacyDistanceYards,
      ),
      fingerprint: json['fingerprint'] as String?,
      ellipseRatio: ellipseRatio,
      ellipseAngleDeg: ellipseAngle,
    );
  }

  @override
  List<Object?> get props => [
    setupId,
    sigmaMultiplier,
    poiXInchesPerYard,
    poiYInchesPerYard,
    sampleCount,
    weightSum,
    aggregateConfidence,
    calibrationDistanceYards,
    fingerprint,
    isLegacy,
    ellipseRatio,
    ellipseAngleDeg,
  ];
}
