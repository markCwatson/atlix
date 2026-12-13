import 'dart:math';

import '../models/shotgun_setup.dart';
import '../models/weather_data.dart';
import 'atmosphere.dart';
import 'drag_tables.dart';

/// Single pellet trajectory point containing velocity, kinetic energy, drop, and time of flight.
class PelletTrajectoryPoint {
  final double distanceYards;
  final double velocityFps;
  final double energyFtLbs;
  final double dropInches;
  final double timeOfFlightSec;

  const PelletTrajectoryPoint({
    required this.distanceYards,
    required this.velocityFps,
    required this.energyFtLbs,
    required this.dropInches,
    required this.timeOfFlightSec,
  });
}

/// Shotgun pellet ballistics using a point-mass RK4 solver with a standard
/// sphere (TableGS scaled by 0.83) drag model in local atmosphere.
/// Used to compute velocity retention, per-pellet energy, bullet drop,
/// and lethal effective hunting range.
class ShotgunBallistics {
  ShotgunBallistics._();

  static const double _kSdf = 2.08551e-04;
  static const double _g = 32.17405;
  static const double _dt = 0.002; // seconds

  static PchipSpline? _sphereSpline;
  static PchipSpline get _spline =>
      _sphereSpline ??= PchipSpline.fromTable(sphereDragTable);

  /// Pattern efficiency at 40 yards — mirrors PatternEngine.
  static const _patternEfficiency = <ChokeType, double>{
    ChokeType.cylinder: 0.40,
    ChokeType.skeet: 0.45,
    ChokeType.improvedCylinder: 0.50,
    ChokeType.modified: 0.60,
    ChokeType.improvedModified: 0.65,
    ChokeType.full: 0.70,
    ChokeType.extraFull: 0.73,
  };

  /// Gauge modifier — mirrors PatternEngine.
  static const _gaugeModifier = <Gauge, double>{
    Gauge.g12: 1.00,
    Gauge.g20: 1.05,
    Gauge.g28: 1.08,
    Gauge.g410: 1.12,
  };

  /// Shot material hardness modifier — mirrors PatternEngine.
  static const _hardnessModifier = <ShotCategory, double>{
    ShotCategory.lead: 1.00,
    ShotCategory.steel: 0.85,
    ShotCategory.bismuth: 0.93,
    ShotCategory.tungsten: 0.87,
    ShotCategory.tss: 0.85,
  };

  /// Mass of a single pellet in grains.
  static double pelletMassGrains(ShotgunSetup setup) {
    // Volume of sphere: V = (4/3) π r³ (inches)
    // Mass = V × density(g/cc) × (inches³→cm³) × (g→grains)
    // 1 in³ = 16.387064 cm³ ; 1 g = 15.4324 grains
    final r = setup.shotSize.diameterInches / 2.0;
    final volumeIn3 = (4.0 / 3.0) * pi * r * r * r;
    final volumeCc = volumeIn3 * 16.387064;
    final massGrams = volumeCc * setup.shotCategory.densityGcc;
    return massGrams * 15.4324;
  }

  /// Ballistic coefficient of a spherical pellet against the sphere drag table.
  ///
  /// BC = mass(lbs) / diameter(inches)²
  static double pelletBc(ShotgunSetup setup) {
    final massLbs = pelletMassGrains(setup) / 7000.0;
    final d = setup.shotSize.diameterInches;
    return massLbs / (d * d);
  }

  /// Point-mass RK4 trajectory for a single pellet at [distanceYards]
  /// in local atmosphere (or ICAO standard atmosphere if not provided).
  static PelletTrajectoryPoint trajectoryAtDistance(
    ShotgunSetup setup,
    double distanceYards, {
    WeatherData? weather,
  }) {
    final massGr = pelletMassGrains(setup);
    final v0 = setup.muzzleVelocityFps;

    if (distanceYards <= 0) {
      final ke0 = (massGr * v0 * v0) / 450437.0;
      return PelletTrajectoryPoint(
        distanceYards: 0,
        velocityFps: v0,
        energyFtLbs: ke0,
        dropInches: 0,
        timeOfFlightSec: 0,
      );
    }

    final bc = pelletBc(setup);
    final atmo = weather != null
        ? AtmoState.fromWeather(
            tempF: weather.temperatureF,
            pressureInHg: weather.pressureInHg,
            humidityPercent: weather.humidityPercent,
            altitudeFt: weather.altitudeFt,
          )
        : AtmoState.icao();

    final spline = _spline;
    final targetDistFt = distanceYards * 3.0;

    double x = 0, y = 0;
    double vx = v0, vy = 0;
    double t = 0;
    const dt = _dt;

    double xPrev = 0, yPrev = 0;
    double vxPrev = vx, vyPrev = 0;
    double tPrev = 0;

    while (x < targetDistFt && t < 3.0) {
      xPrev = x;
      yPrev = y;
      vxPrev = vx;
      vyPrev = vy;
      tPrev = t;

      final (densityRatio, machFps) = atmo.densityAndMachAt(
        atmo.baseAltitudeFt + y,
      );

      (double, double) accel(double curVx, double curVy) {
        final speed = sqrt(curVx * curVx + curVy * curVy);
        final mach = speed / machFps;
        final cd = spline.eval(mach);
        final km = densityRatio * cd * _kSdf / bc;
        return (-km * curVx * speed, -km * curVy * speed - _g);
      }

      final (a1x, a1y) = accel(vx, vy);
      final (a2x, a2y) = accel(vx + 0.5 * dt * a1x, vy + 0.5 * dt * a1y);
      final (a3x, a3y) = accel(vx + 0.5 * dt * a2x, vy + 0.5 * dt * a2y);
      final (a4x, a4y) = accel(vx + dt * a3x, vy + dt * a3y);

      final v1x = vx, v1y = vy;
      vx += dt / 6.0 * (a1x + 2 * a2x + 2 * a3x + a4x);
      vy += dt / 6.0 * (a1y + 2 * a2y + 2 * a3y + a4y);

      // Position update uses the RK4 stage velocities built from the
      // START-of-step velocity (v1), not the already-advanced vx/vy.
      x +=
          dt /
          6.0 *
          (v1x +
              2 * (v1x + 0.5 * dt * a1x) +
              2 * (v1x + 0.5 * dt * a2x) +
              (v1x + dt * a3x));
      y +=
          dt /
          6.0 *
          (v1y +
              2 * (v1y + 0.5 * dt * a1y) +
              2 * (v1y + 0.5 * dt * a2y) +
              (v1y + dt * a3y));
      t += dt;

      if (x >= targetDistFt) {
        final dx = x - xPrev;
        final frac = dx > 0 ? (targetDistFt - xPrev) / dx : 0.0;
        final interpVx = vxPrev + frac * (vx - vxPrev);
        final interpVy = vyPrev + frac * (vy - vyPrev);
        final speed = sqrt(interpVx * interpVx + interpVy * interpVy);
        final ke = (massGr * speed * speed) / 450437.0;
        final dropIn = (yPrev + frac * (y - yPrev)) * 12.0;
        final tof = tPrev + frac * dt;
        return PelletTrajectoryPoint(
          distanceYards: distanceYards,
          velocityFps: speed,
          energyFtLbs: ke,
          dropInches: dropIn,
          timeOfFlightSec: tof,
        );
      }
    }

    final speed = sqrt(vx * vx + vy * vy);
    return PelletTrajectoryPoint(
      distanceYards: distanceYards,
      velocityFps: speed,
      energyFtLbs: (massGr * speed * speed) / 450437.0,
      dropInches: y * 12.0,
      timeOfFlightSec: t,
    );
  }

  /// Per-pellet velocity at [distanceYards].
  static double velocityAtDistance(
    ShotgunSetup setup,
    double distanceYards, [
    WeatherData? weather,
  ]) {
    return trajectoryAtDistance(
      setup,
      distanceYards,
      weather: weather,
    ).velocityFps;
  }

  /// Per-pellet kinetic energy (ft-lbs) at [distanceYards].
  static double energyAtDistance(
    ShotgunSetup setup,
    double distanceYards, [
    WeatherData? weather,
  ]) {
    return trajectoryAtDistance(
      setup,
      distanceYards,
      weather: weather,
    ).energyFtLbs;
  }

  /// Per-pellet vertical drop (inches) at [distanceYards].
  static double dropAtDistance(
    ShotgunSetup setup,
    double distanceYards, [
    WeatherData? weather,
  ]) {
    return trajectoryAtDistance(
      setup,
      distanceYards,
      weather: weather,
    ).dropInches;
  }

  /// P(X ≥ k) where X ~ Binomial(n, p).
  ///
  /// Computes the exact CDF up to k-1 and subtracts from 1.
  static double _binomialSurvival(int n, double p, int k) {
    if (k <= 0) return 1.0;
    if (k > n || p <= 0) return 0.0;
    if (p >= 1.0) return 1.0;

    final q = 1.0 - p;
    double term = pow(q, n).toDouble();
    double cdf = term;
    for (int i = 1; i < k; i++) {
      term *= (n - i + 1) / i * p / q;
      cdf += term;
    }
    return (1.0 - cdf).clamp(0.0, 1.0);
  }

  /// Probability that a single pellet lands inside a circle of
  /// [diameterInches] at [distanceYards] (Rayleigh CDF).
  ///
  /// Uses the PE-anchored sigma model consistent with PatternEngine.
  static double _pInVital(
    ShotgunSetup setup,
    double distanceYards,
    double diameterInches, [
    double sigmaMultiplier = 1.0,
  ]) {
    final pe = _patternEfficiency[setup.chokeType]!;
    // σ₄₀ = 15 / √(−2 ln(1 − PE))
    final sigma40 = 15.0 / sqrt(-2.0 * log(1.0 - pe));

    final gaugeMod = _gaugeModifier[setup.gauge]!;
    final hardnessMod = _hardnessModifier[setup.shotCategory]!;
    final wadMod = setup.wadType.spreadModifier;
    final ammoMod = setup.ammoSpreadClass.sigmaMultiplier;

    final sigma =
        sigma40 *
        gaugeMod *
        hardnessMod *
        wadMod *
        ammoMod *
        sigmaMultiplier *
        (distanceYards / 40.0);
    if (sigma <= 0) return 1.0;

    final r = diameterInches / 2.0;
    return 1.0 - exp(-r * r / (2 * sigma * sigma));
  }

  /// Effective hunting range in yards for the setup's [GameTarget], or
  /// **0 when the load is not effective** on that target at any range.
  ///
  /// The range is the **minimum** of two constraints:
  ///  1. Per-pellet energy must exceed the target's penetration threshold.
  ///  2. With >= 80 % confidence (binomial distribution), enough pellets hit
  ///     the vital zone to deliver the required total energy.
  ///
  /// If either constraint can't be met even at [minEffectiveYards], the result
  /// is 0 (never the energy-limited range alone). Uses binary search (within
  /// 0.5 yards).
  ///
  /// [sigmaMultiplier] is the profile's calibrated σ multiplier
  /// (`CalibrationRecord.sigmaMultiplier`): a tighter real pattern (< 1)
  /// extends the range, a wider one (> 1) shortens it.
  static double effectiveRangeYards(
    ShotgunSetup setup, [
    WeatherData? weather,
    double sigmaMultiplier = 1.0,
  ]) {
    final target = setup.gameTarget;
    final energyThreshold = target.minPelletEnergyFtLbs;
    final vitalDiameter = target.vitalDiameterInches;
    final vitalEnergy = target.minVitalEnergyFtLbs;
    const confidence = 0.80;
    final n = setup.pelletCount;
    if (n < 1) return 0;

    // ── 1. Energy-limited range ──
    if (energyAtDistance(setup, 0, weather) < energyThreshold) return 0;
    double lo = 0, hi = 200;
    while (hi - lo > 0.5) {
      final mid = (lo + hi) / 2;
      if (energyAtDistance(setup, mid, weather) >= energyThreshold) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final energyRange = (lo + hi) / 2;
    if (energyRange < minEffectiveYards) return 0;

    // ── 2. Confidence-limited range ──
    // Probability of delivering >= vitalEnergy ft-lbs to the vital zone.
    bool qualifies(double d) {
      final ePellet = energyAtDistance(setup, d, weather);
      final kMin = (ePellet > 0) ? (vitalEnergy / ePellet).ceil() : n + 1;
      final p = _pInVital(setup, d, vitalDiameter, sigmaMultiplier);
      return _binomialSurvival(n, p, kMin) >= confidence;
    }

    // Nothing qualifies even point-blank: not effective.
    if (!qualifies(minEffectiveYards)) return 0;
    lo = minEffectiveYards;
    hi = energyRange;
    if (qualifies(hi)) return hi;
    while (hi - lo > 0.5) {
      final mid = (lo + hi) / 2;
      if (qualifies(mid)) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return min(energyRange, (lo + hi) / 2);
  }

  /// Shortest distance (yards) treated as a real effective range; anything
  /// that doesn't qualify here counts as "not effective" (0).
  static const double minEffectiveYards = 1.0;
}
