import 'package:equatable/equatable.dart';

import 'conversions.dart' as conv;

/// Geometry of a shot from a shooter origin to a target, independent of
/// where the shooter physically is. The origin can be the live GPS fix or any
/// point the user picked on the map.
///
/// All inputs are plain coordinates and elevations (feet) so the math is
/// easy to unit test without maps, network or cubits.
class ShotGeometry extends Equatable {
  /// Horizontal (ground) distance origin → target, in yards.
  final double horizontalRangeYards;

  /// Slant (line-of-sight) distance, in yards.
  final double slantRangeYards;

  /// True bearing origin → target in degrees (0 = N, 90 = E).
  final double azimuthDeg;

  /// Target elevation minus origin elevation, in feet (positive = uphill).
  final double elevationDiffFt;

  /// Inclination angle of the shot in degrees (positive = shooting uphill).
  final double shotAngleDeg;

  final double originElevationFt;
  final double targetElevationFt;

  const ShotGeometry({
    required this.horizontalRangeYards,
    required this.slantRangeYards,
    required this.azimuthDeg,
    required this.elevationDiffFt,
    required this.shotAngleDeg,
    required this.originElevationFt,
    required this.targetElevationFt,
  });

  /// Computes the geometry for origin → target. Elevations default to 0 ft
  /// (level shot) when terrain data is unavailable, e.g. offline.
  factory ShotGeometry.compute({
    required double originLat,
    required double originLon,
    required double targetLat,
    required double targetLon,
    double originElevationFt = 0,
    double targetElevationFt = 0,
  }) {
    final horiz = conv.haversineYards(
      originLat,
      originLon,
      targetLat,
      targetLon,
    );
    final diff = targetElevationFt - originElevationFt;
    return ShotGeometry(
      horizontalRangeYards: horiz,
      slantRangeYards: conv.slantRange(horiz, diff),
      azimuthDeg: conv.bearing(originLat, originLon, targetLat, targetLon),
      elevationDiffFt: diff,
      shotAngleDeg: conv.shotAngleDeg(horiz, diff),
      originElevationFt: originElevationFt,
      targetElevationFt: targetElevationFt,
    );
  }

  /// Wind relative to the shot line: (headwind, crosswind) in the units of
  /// [windSpeedMph]. Headwind is positive into the shooter's face; crosswind
  /// is positive when the wind comes from the shooter's left.
  (double headwind, double crosswind) windComponents({
    required double windSpeedMph,
    required double windFromDeg,
  }) => conv.decomposeWind(
    windSpeedMph: windSpeedMph,
    windFromDeg: windFromDeg,
    shootingAzimuthDeg: azimuthDeg,
  );

  @override
  List<Object?> get props => [
    horizontalRangeYards,
    slantRangeYards,
    azimuthDeg,
    elevationDiffFt,
    shotAngleDeg,
    originElevationFt,
    targetElevationFt,
  ];
}
