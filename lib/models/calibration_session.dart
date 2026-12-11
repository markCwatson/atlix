import 'dart:ui';

import 'package:equatable/equatable.dart';

import '../ballistics/calibration_math.dart';

/// Metrics from one calibration photo. All derived values come from
/// [CalibrationMath.fit] so the calibrator and the manual pellet editor
/// always agree.
class CalibrationSession extends Equatable {
  final double distanceYards;
  final double sheetSizeInches;
  final int expectedPelletCount;
  final int detectedPelletCount;

  /// Truncation-aware σ estimate of the pattern (inches).
  final double measuredSigmaInches;

  /// R50/R75 about the pattern centre, ranked against the whole load
  /// (0 when that radius isn't observable on the sheet).
  final double measuredR50Inches;
  final double measuredR75Inches;
  final int pelletsIn10Circle;
  final int pelletsIn20Circle;

  /// Pattern centre relative to the aim point (sheet centre), inches.
  final double poiOffsetXInches;
  final double poiOffsetYInches;

  /// Predicted fraction of the load that missed the sheet.
  final double clippingLikelihood;
  final double sessionConfidence;
  final DateTime timestamp;
  final List<Offset> pelletCoordinates; // inches relative to page center

  const CalibrationSession({
    required this.distanceYards,
    this.sheetSizeInches = 24.0,
    this.expectedPelletCount = 0,
    required this.detectedPelletCount,
    this.measuredSigmaInches = 0,
    required this.measuredR50Inches,
    required this.measuredR75Inches,
    required this.pelletsIn10Circle,
    required this.pelletsIn20Circle,
    required this.poiOffsetXInches,
    required this.poiOffsetYInches,
    required this.clippingLikelihood,
    required this.sessionConfidence,
    required this.timestamp,
    required this.pelletCoordinates,
  });

  /// Build a session from raw pellet positions.
  factory CalibrationSession.fromPellets({
    required List<Offset> pellets,
    required int expectedPelletCount,
    required double sheetSizeInches,
    required double distanceYards,
    DateTime? timestamp,
  }) {
    final fit = CalibrationMath.fit(
      pellets: pellets,
      expectedPelletCount: expectedPelletCount,
      sheetSizeInches: sheetSizeInches,
    );
    final c = fit.center;
    return CalibrationSession(
      distanceYards: distanceYards,
      sheetSizeInches: sheetSizeInches,
      expectedPelletCount: expectedPelletCount,
      detectedPelletCount: pellets.length,
      measuredSigmaInches: fit.sigmaInches,
      measuredR50Inches: fit.r50Inches,
      measuredR75Inches: fit.r75Inches,
      pelletsIn10Circle: pellets.where((p) => (p - c).distance <= 5).length,
      pelletsIn20Circle: pellets.where((p) => (p - c).distance <= 10).length,
      poiOffsetXInches: pellets.isEmpty ? 0 : c.dx,
      poiOffsetYInches: pellets.isEmpty ? 0 : c.dy,
      clippingLikelihood: pellets.isEmpty ? 0 : fit.offSheetFraction,
      sessionConfidence: fit.confidence,
      timestamp: timestamp ?? DateTime.now(),
      pelletCoordinates: List.unmodifiable(pellets),
    );
  }

  /// Build a new session with the given [pellets], recomputing all metrics.
  CalibrationSession copyWithPellets(
    List<Offset> pellets,
    int expectedPelletCount,
  ) => CalibrationSession.fromPellets(
    pellets: pellets,
    expectedPelletCount: expectedPelletCount,
    sheetSizeInches: sheetSizeInches,
    distanceYards: distanceYards,
    timestamp: timestamp,
  );

  Map<String, dynamic> toJson() => {
    'distanceYards': distanceYards,
    'sheetSizeInches': sheetSizeInches,
    'expectedPelletCount': expectedPelletCount,
    'detectedPelletCount': detectedPelletCount,
    'measuredSigmaInches': measuredSigmaInches,
    'measuredR50Inches': measuredR50Inches,
    'measuredR75Inches': measuredR75Inches,
    'pelletsIn10Circle': pelletsIn10Circle,
    'pelletsIn20Circle': pelletsIn20Circle,
    'poiOffsetXInches': poiOffsetXInches,
    'poiOffsetYInches': poiOffsetYInches,
    'clippingLikelihood': clippingLikelihood,
    'sessionConfidence': sessionConfidence,
    'timestamp': timestamp.toIso8601String(),
    'pelletCoordinates': pelletCoordinates.map((o) => [o.dx, o.dy]).toList(),
  };

  static double _d(Object? v) => v is num ? v.toDouble() : 0.0;

  /// Tolerant of legacy sessions (no σ / expected count stored); callers can
  /// recompute via [copyWithPellets] once the load's pellet count is known.
  factory CalibrationSession.fromJson(Map<String, dynamic> json) {
    final coords = ((json['pelletCoordinates'] as List?) ?? const [])
        .map((e) => Offset((e[0] as num).toDouble(), (e[1] as num).toDouble()))
        .toList();
    return CalibrationSession(
      distanceYards: (json['distanceYards'] as num?)?.toDouble() ?? 20.0,
      sheetSizeInches: (json['sheetSizeInches'] as num?)?.toDouble() ?? 24.0,
      expectedPelletCount: (json['expectedPelletCount'] as num?)?.toInt() ?? 0,
      detectedPelletCount:
          (json['detectedPelletCount'] as num?)?.toInt() ?? coords.length,
      measuredSigmaInches: _d(json['measuredSigmaInches']),
      measuredR50Inches: _d(json['measuredR50Inches']),
      measuredR75Inches: _d(json['measuredR75Inches']),
      pelletsIn10Circle: (json['pelletsIn10Circle'] as num?)?.toInt() ?? 0,
      pelletsIn20Circle: (json['pelletsIn20Circle'] as num?)?.toInt() ?? 0,
      poiOffsetXInches: _d(json['poiOffsetXInches']),
      poiOffsetYInches: _d(json['poiOffsetYInches']),
      clippingLikelihood: _d(json['clippingLikelihood']),
      sessionConfidence: _d(json['sessionConfidence']),
      timestamp:
          DateTime.tryParse(json['timestamp'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      pelletCoordinates: coords,
    );
  }

  @override
  List<Object?> get props => [
    distanceYards,
    sheetSizeInches,
    expectedPelletCount,
    detectedPelletCount,
    measuredSigmaInches,
    measuredR50Inches,
    measuredR75Inches,
    pelletsIn10Circle,
    pelletsIn20Circle,
    poiOffsetXInches,
    poiOffsetYInches,
    clippingLikelihood,
    sessionConfidence,
    timestamp,
    pelletCoordinates,
  ];
}
