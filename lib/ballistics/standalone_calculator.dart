import 'dart:math';

import 'package:equatable/equatable.dart';

import '../models/rifle_profile.dart';
import '../models/shot_solution.dart';
import '../models/weather_data.dart';
import 'atmosphere.dart';
import 'solver.dart';

/// Scope angular display unit for firing solutions and DOPE cards.
enum ScopeUnit {
  moa('MOA'),
  mil('MIL'),
  clicks('Clicks');

  final String label;
  const ScopeUnit(this.label);
}

/// Bullet flight speed regime at the target relative to local speed of sound.
enum FlightRegime {
  supersonic('Supersonic'),
  transonic('Transonic'),
  subsonic('Subsonic');

  final String label;
  const FlightRegime(this.label);
}

/// Convert meteorological wind-from bearing and shooting azimuth into a
/// relative 12-hour wind clock angle in degrees (0° = 12 o'clock headwind,
/// 90° = 3 o'clock from right, 180° = 6 o'clock tailwind, 270° = 9 o'clock
/// from left) so that [BallisticSolver.solve] with azimuth 0° yields the exact
/// same headwind and crosswind components.
double relativeWindClockDeg({
  required double windFromDeg,
  required double shootingAzimuthDeg,
}) => ((windFromDeg - shootingAzimuthDeg) % 360.0 + 360.0) % 360.0;

/// Exact MOA per milliradian (1 mrad = 3.4377467707849396 MOA).
const double kMoaPerMil = 3.4377467707849396;

/// Convert MOA to milliradians (MIL).
double moaToMil(double moa) => moa / kMoaPerMil;

/// Convert inches to centimeters.
double inchesToCm(double inches) => inches * 2.54;

/// Convert foot-pounds to Joules.
double ftLbsToJoules(double ftLbs) => ftLbs * 1.3558179483;

/// Convert feet to meters.
double feetToMeters(double feet) => feet * 0.3048;

/// Convert meters to feet.
double metersToFeetExact(double meters) => meters / 0.3048;

/// Convert yards to meters.
double yardsToMetersExact(double yards) => yards * 0.9144;

/// Convert meters to yards.
double metersToYardsExact(double meters) => meters / 0.9144;

/// Convert fps to m/s.
double fpsToMs(double fps) => fps * 0.3048;

/// Label for how the standalone calculator's atmospheric values were supplied.
enum AtmoSource {
  icao('ICAO'),
  live('LIVE'),
  custom('CUSTOM');

  final String label;
  const AtmoSource(this.label);
}

/// All inputs needed for a standalone ballistic calculation (always stored in
/// the solver's native imperial units; the UI converts to/from metric for display).
class BallisticCalcInput extends Equatable {
  /// Line-of-sight (rangefinder) distance to target in yards.
  final double distanceYards;

  /// Shot incline angle in degrees (+ uphill, - downhill).
  final double shotAngleDeg;

  /// Wind speed in mph.
  final double windSpeedMph;

  /// Wind direction as a clock angle in degrees relative to the line of fire:
  /// 0° = 12 o'clock (headwind), 90° = 3 o'clock (from right),
  /// 180° = 6 o'clock (tailwind), 270° = 9 o'clock (from left).
  final double windClockDeg;

  /// Ambient temperature in °F.
  final double temperatureF;

  /// Station barometric pressure in inHg.
  final double pressureInHg;

  /// Relative humidity in percent (0–100).
  final double humidityPercent;

  /// Station altitude in feet.
  final double altitudeFt;

  /// Source of the atmospheric conditions.
  final AtmoSource atmoSource;

  const BallisticCalcInput({
    this.distanceYards = 300.0,
    this.shotAngleDeg = 0.0,
    this.windSpeedMph = 10.0,
    this.windClockDeg = 90.0,
    this.temperatureF = 59.0,
    this.pressureInHg = 29.92,
    this.humidityPercent = 50.0,
    this.altitudeFt = 0.0,
    this.atmoSource = AtmoSource.icao,
  });

  /// Build calculator inputs that reproduce a map [ShotSolution] computed from
  /// [weather] along [shootingAzimuthDeg].
  factory BallisticCalcInput.fromMapShot({
    required ShotSolution solution,
    required WeatherData weather,
    required double shootingAzimuthDeg,
  }) => BallisticCalcInput(
    distanceYards: solution.rangeYards,
    shotAngleDeg: solution.shotAngleDeg,
    windSpeedMph: weather.windSpeedMph,
    windClockDeg: relativeWindClockDeg(
      windFromDeg: weather.windDirectionDeg,
      shootingAzimuthDeg: shootingAzimuthDeg,
    ),
    temperatureF: weather.temperatureF,
    pressureInHg: weather.pressureInHg,
    humidityPercent: weather.humidityPercent,
    altitudeFt: weather.altitudeFt,
    atmoSource: switch (weather.source) {
      WeatherSource.live => AtmoSource.live,
      WeatherSource.cached => AtmoSource.custom,
      WeatherSource.estimated => AtmoSource.icao,
    },
  );

  /// Fallback when opening a legacy saved map shot whose original [WeatherData]
  /// is not in memory: reconstructs range, angle, wind speed, and wind clock
  /// from [ShotSolution]'s headwind/crosswind components.
  factory BallisticCalcInput.fromSolutionFallback(ShotSolution solution) {
    final speed = sqrt(
      solution.headwindMph * solution.headwindMph +
          solution.crosswindMph * solution.crosswindMph,
    );
    final clockDeg = speed < 1e-6
        ? 0.0
        : ((atan2(-solution.crosswindMph, solution.headwindMph) * 180.0 / pi) +
                360.0) %
            360.0;
    return BallisticCalcInput(
      distanceYards: solution.rangeYards,
      shotAngleDeg: solution.shotAngleDeg,
      windSpeedMph: speed,
      windClockDeg: clockDeg,
      atmoSource: solution.weatherSource == WeatherSource.live
          ? AtmoSource.live
          : AtmoSource.icao,
    );
  }

  BallisticCalcInput copyWith({
    double? distanceYards,
    double? shotAngleDeg,
    double? windSpeedMph,
    double? windClockDeg,
    double? temperatureF,
    double? pressureInHg,
    double? humidityPercent,
    double? altitudeFt,
    AtmoSource? atmoSource,
  }) => BallisticCalcInput(
    distanceYards: distanceYards ?? this.distanceYards,
    shotAngleDeg: shotAngleDeg ?? this.shotAngleDeg,
    windSpeedMph: windSpeedMph ?? this.windSpeedMph,
    windClockDeg: windClockDeg ?? this.windClockDeg,
    temperatureF: temperatureF ?? this.temperatureF,
    pressureInHg: pressureInHg ?? this.pressureInHg,
    humidityPercent: humidityPercent ?? this.humidityPercent,
    altitudeFt: altitudeFt ?? this.altitudeFt,
    atmoSource: atmoSource ?? this.atmoSource,
  );

  WeatherData toWeatherData() => WeatherData(
    temperatureF: temperatureF,
    humidityPercent: humidityPercent,
    pressureInHg: pressureInHg,
    windSpeedMph: windSpeedMph,
    windDirectionDeg: ((windClockDeg % 360) + 360) % 360,
    altitudeFt: altitudeFt,
    source: atmoSource == AtmoSource.live ? WeatherSource.live : WeatherSource.estimated,
  );

  /// Apply atmospheric values from a live [WeatherData] fetch while preserving
  /// the user's current target distance, shot angle, and clock wind direction.
  BallisticCalcInput withLiveWeather(WeatherData weather) => copyWith(
    temperatureF: weather.temperatureF,
    pressureInHg: weather.pressureInHg,
    humidityPercent: weather.humidityPercent,
    altitudeFt: weather.altitudeFt,
    windSpeedMph: weather.windSpeedMph,
    atmoSource: weather.source == WeatherSource.live ? AtmoSource.live : AtmoSource.icao,
  );

  @override
  List<Object?> get props => [
    distanceYards,
    shotAngleDeg,
    windSpeedMph,
    windClockDeg,
    temperatureF,
    pressureInHg,
    humidityPercent,
    altitudeFt,
    atmoSource,
  ];
}

/// Enriched firing solution for the standalone calculator UI.
class BallisticCalcResult extends Equatable {
  final ShotSolution solution;
  final double dropMil;
  final double windDriftMil;
  final double speedOfSoundFps;
  final double machAtTarget;
  final FlightRegime flightRegime;

  const BallisticCalcResult({
    required this.solution,
    required this.dropMil,
    required this.windDriftMil,
    required this.speedOfSoundFps,
    required this.machAtTarget,
    required this.flightRegime,
  });

  /// Format elevation adjustment in the selected [ScopeUnit].
  String formatElevation(ScopeUnit unit) => switch (unit) {
    ScopeUnit.moa => '${solution.dropMoa.abs().toStringAsFixed(1)} MOA',
    ScopeUnit.mil => '${dropMil.abs().toStringAsFixed(2)} MIL',
    ScopeUnit.clicks => '${solution.dropClicks.abs()} clk',
  };

  /// Format windage adjustment in the selected [ScopeUnit].
  String formatWindage(ScopeUnit unit) => switch (unit) {
    ScopeUnit.moa => '${solution.windDriftMoa.abs().toStringAsFixed(1)} MOA',
    ScopeUnit.mil => '${windDriftMil.abs().toStringAsFixed(2)} MIL',
    ScopeUnit.clicks => '${solution.windDriftClicks.abs()} clk',
  };

  /// Compact numeric-only elevation value for DOPE table rows.
  String compactElevation(ScopeUnit unit) {
    final dir = solution.dropMoa.abs() < 0.05
        ? ''
        : (solution.dropInches < 0 ? 'U' : 'D');
    final val = switch (unit) {
      ScopeUnit.moa => solution.dropMoa.abs().toStringAsFixed(1),
      ScopeUnit.mil => dropMil.abs().toStringAsFixed(2),
      ScopeUnit.clicks => '${solution.dropClicks.abs()}',
    };
    return dir.isEmpty ? val : '$dir $val';
  }

  /// Compact numeric-only windage value for DOPE table rows.
  String compactWindage(ScopeUnit unit) {
    final dir = solution.windDirection.isEmpty
        ? ''
        : solution.windDirection[0]; // 'L' or 'R'
    final val = switch (unit) {
      ScopeUnit.moa => solution.windDriftMoa.abs().toStringAsFixed(1),
      ScopeUnit.mil => windDriftMil.abs().toStringAsFixed(2),
      ScopeUnit.clicks => '${solution.windDriftClicks.abs()}',
    };
    return dir.isEmpty ? val : '$dir $val';
  }

  @override
  List<Object?> get props => [
    solution,
    dropMil,
    windDriftMil,
    speedOfSoundFps,
    machAtTarget,
    flightRegime,
  ];
}

/// One row of a generated range card / DOPE table.
class RangeCardRow extends Equatable {
  /// Display distance in the user's chosen unit (yards or meters).
  final int displayRange;

  /// Actual range in yards passed to the solver.
  final double rangeYards;

  /// Null if the bullet could not reach this range within the solver's limit.
  final BallisticCalcResult? result;

  const RangeCardRow({
    required this.displayRange,
    required this.rangeYards,
    required this.result,
  });

  @override
  List<Object?> get props => [displayRange, rangeYards, result];
}

/// Runs standalone ballistic calculations using the exact same [BallisticSolver]
/// engine as the map mode.
class StandaloneBallisticCalculator {
  /// Compute a single firing solution for [profile] and [input].
  ///
  /// Throws [TargetNotReachedException] if the bullet cannot reach the target
  /// within the solver's integration time limit.
  static BallisticCalcResult compute({
    required RifleProfile profile,
    required BallisticCalcInput input,
  }) {
    final clampedDist = input.distanceYards.clamp(10.0, 5000.0);
    final clampedAngle = input.shotAngleDeg.clamp(-60.0, 60.0);
    final angleRad = clampedAngle * pi / 180.0;

    // Decompose line-of-sight rangefinder distance + shot angle into
    // horizontal range (yds) and elevation difference (ft) so that
    // BallisticSolver recovers the exact slant range and shot angle.
    final horizontalYards = clampedDist * cos(angleRad);
    final elevationDiffFt = clampedDist * 3.0 * sin(angleRad);

    final solution = BallisticSolver.solve(
      profile: profile,
      weather: input.toWeatherData(),
      horizontalRangeYards: horizontalYards,
      elevationDiffFt: elevationDiffFt,
      shootingAzimuthDeg: 0.0,
    );

    final sosFps = speedOfSound(tempF: input.temperatureF);
    final mach = sosFps > 0 ? solution.velocityAtTargetFps / sosFps : 0.0;
    final regime = mach >= 1.2
        ? FlightRegime.supersonic
        : (mach >= 0.9 ? FlightRegime.transonic : FlightRegime.subsonic);

    return BallisticCalcResult(
      solution: solution,
      dropMil: moaToMil(solution.dropMoa),
      windDriftMil: moaToMil(solution.windDriftMoa),
      speedOfSoundFps: sosFps,
      machAtTarget: mach,
      flightRegime: regime,
    );
  }

  /// Generate a range card / DOPE table from [minRange] to [maxRange] in
  /// increments of [step] (in yards when [metric] is false, or meters when
  /// [metric] is true).
  static List<RangeCardRow> computeRangeCard({
    required RifleProfile profile,
    required BallisticCalcInput input,
    required bool metric,
    int minRange = 100,
    int maxRange = 1000,
    int step = 100,
  }) {
    final rows = <RangeCardRow>[];
    for (int r = minRange; r <= maxRange; r += step) {
      final rangeYards = metric ? metersToYardsExact(r.toDouble()) : r.toDouble();
      BallisticCalcResult? res;
      try {
        res = compute(
          profile: profile,
          input: input.copyWith(distanceYards: rangeYards),
        );
      } on TargetNotReachedException {
        res = null;
      }
      rows.add(
        RangeCardRow(
          displayRange: r,
          rangeYards: rangeYards,
          result: res,
        ),
      );
    }
    return rows;
  }

  /// Human-readable clock label for a wind direction in degrees (0° = 12:00).
  static String clockLabel(double deg) {
    final norm = ((deg % 360) + 360) % 360;
    final halfHours = (norm / 15.0).round() % 24;
    final hour = halfHours ~/ 2;
    final isHalf = halfHours.isOdd;
    final displayHour = hour == 0 ? 12 : hour;
    return isHalf ? '$displayHour:30' : '$displayHour o\'clock';
  }

  /// Short wind-type descriptor for a clock angle.
  static String windTypeLabel(double deg) {
    final norm = ((deg % 360) + 360) % 360;
    if (norm < 15 || norm >= 345) return 'Headwind';
    if (norm >= 165 && norm < 195) return 'Tailwind';
    if (norm >= 75 && norm < 105) return 'Full from R';
    if (norm >= 255 && norm < 285) return 'Full from L';
    if (norm < 180) return 'Quartering R';
    return 'Quartering L';
  }
}
