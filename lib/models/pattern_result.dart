import 'package:equatable/equatable.dart';

class PatternResult extends Equatable {
  final double distanceYards;
  final double spreadDiameterInches;
  final double r50Inches;
  final double r75Inches;
  final int pelletsIn10Circle;
  final int pelletsIn20Circle;
  final double poiOffsetXInches;
  final double poiOffsetYInches;
  final bool isCalibrated;
  final int totalPellets;
  final double patternEfficiency;

  /// σ multiplier applied from calibration (1.0 when uncalibrated).
  final double sigmaMultiplier;

  /// True when the applied calibration was measured for a different
  /// load/choke than the current profile.
  final bool calibrationStale;

  const PatternResult({
    required this.distanceYards,
    required this.spreadDiameterInches,
    required this.r50Inches,
    required this.r75Inches,
    required this.pelletsIn10Circle,
    required this.pelletsIn20Circle,
    required this.poiOffsetXInches,
    required this.poiOffsetYInches,
    required this.isCalibrated,
    required this.totalPellets,
    this.patternEfficiency = 0.0,
    this.sigmaMultiplier = 1.0,
    this.calibrationStale = false,
  });

  @override
  List<Object?> get props => [
    distanceYards,
    spreadDiameterInches,
    r50Inches,
    r75Inches,
    pelletsIn10Circle,
    pelletsIn20Circle,
    poiOffsetXInches,
    poiOffsetYInches,
    isCalibrated,
    totalPellets,
    patternEfficiency,
    sigmaMultiplier,
    calibrationStale,
  ];
}
