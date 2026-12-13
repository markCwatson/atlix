import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/ballistics/atmosphere.dart';
import 'package:atlix/ballistics/solver.dart';
import 'package:atlix/models/rifle_profile.dart';
import 'package:atlix/models/weather_data.dart';

/// Test profile matching pyballistic's G1 test:
/// .308 168gr, BC 0.223 G1, MV 2750fps, 2" sight height, zero at 100yd
final _g1Profile = RifleProfile(
  name: 'G1 Test',
  caliber: '.308',
  barrelLengthInches: 24,
  twistRateInches: 10,
  sightHeightInches: 2,
  zeroDistanceYards: 100,
  clickValueMoa: 0.25,
  muzzleVelocityFps: 2750,
  bulletWeightGrains: 168,
  ballisticCoefficient: 0.223,
  dragModel: DragModel.g1,
);

/// Test profile matching pyballistic's G7 test:
/// .308 168gr, BC 0.223 G7, MV 2750fps, 2" sight height, zero at 100yd
final _g7Profile = RifleProfile(
  name: 'G7 Test',
  caliber: '.308',
  barrelLengthInches: 24,
  twistRateInches: 12,
  sightHeightInches: 2,
  zeroDistanceYards: 100,
  clickValueMoa: 0.25,
  muzzleVelocityFps: 2750,
  bulletWeightGrains: 168,
  ballisticCoefficient: 0.223,
  dragModel: DragModel.g7,
);

const _icaoWeather = WeatherData(
  temperatureF: 59,
  humidityPercent: 0,
  pressureInHg: 29.92,
  windSpeedMph: 0,
  windDirectionDeg: 0,
  source: WeatherSource.estimated,
);

void main() {
  group('G1 trajectory (pyballistic reference)', () {
    test('100yd: velocity ~2351fps, drop ~0"', () {
      final sol = BallisticSolver.solve(
        profile: _g1Profile,
        weather: _icaoWeather,
        horizontalRangeYards: 100,
        elevationDiffFt: 0,
        shootingAzimuthDeg: 0,
      );
      expect(sol.velocityAtTargetFps, closeTo(2351, 15));
      expect(sol.dropInches.abs(), lessThan(1.0)); // zeroed at 100yd
    });

    test('500yd: velocity ~1169fps, drop ~-87.9"', () {
      final sol = BallisticSolver.solve(
        profile: _g1Profile,
        weather: _icaoWeather,
        horizontalRangeYards: 500,
        elevationDiffFt: 0,
        shootingAzimuthDeg: 0,
      );
      expect(sol.velocityAtTargetFps, closeTo(1169, 15));
      expect(sol.dropInches, closeTo(-88.3, 3));
    });

    test('1000yd: velocity ~776fps, drop ~-824"', () {
      final sol = BallisticSolver.solve(
        profile: _g1Profile,
        weather: _icaoWeather,
        horizontalRangeYards: 1000,
        elevationDiffFt: 0,
        shootingAzimuthDeg: 0,
      );
      expect(sol.velocityAtTargetFps, closeTo(776, 15));
      expect(sol.dropInches, closeTo(-824, 15));
    });

    test('500yd with 5mph wind: windage includes crosswind and spin drift', () {
      const windWeather = WeatherData(
        temperatureF: 59,
        humidityPercent: 0,
        pressureInHg: 29.92,
        windSpeedMph: 5,
        windDirectionDeg: 270, // from west, shooting north = pure crosswind
        source: WeatherSource.estimated,
      );
      final sol = BallisticSolver.solve(
        profile: _g1Profile,
        weather: windWeather,
        horizontalRangeYards: 500,
        elevationDiffFt: 0,
        shootingAzimuthDeg: 0,
      );
      // Pure 5mph crosswind at 500yd: crosswind drift + spin drift
      expect(sol.windDriftInches.abs(), greaterThan(15));
      expect(sol.windDriftInches.abs(), lessThan(35));
    });

    test('G1 regression pinned within 0.1 MOA to 600 yd', () {
      // Pinned pyballistic G1 reference drop in MOA to 600 yd
      final refMoa = <double, double>{
        100: 0.00,
        200: -2.08,
        300: -5.62,
        400: -10.44,
        500: -16.87,
        600: -25.24,
      };

      for (final entry in refMoa.entries) {
        final sol = BallisticSolver.solve(
          profile: _g1Profile,
          weather: _icaoWeather,
          horizontalRangeYards: entry.key,
          elevationDiffFt: 0,
          shootingAzimuthDeg: 0,
        );
        expect(
          sol.dropMoa,
          closeTo(entry.value, 0.10),
          reason: 'G1 drop at ${entry.key} yd should match within 0.1 MOA',
        );
      }
    });
  });

  group('G7 trajectory (pyballistic reference)', () {
    test('100yd: velocity ~2545fps, drop ~0"', () {
      final sol = BallisticSolver.solve(
        profile: _g7Profile,
        weather: _icaoWeather,
        horizontalRangeYards: 100,
        elevationDiffFt: 0,
        shootingAzimuthDeg: 0,
      );
      expect(sol.velocityAtTargetFps, closeTo(2545, 15));
      expect(sol.dropInches.abs(), lessThan(1.0));
    });

    test('500yd: velocity ~1814fps, drop ~-56.2"', () {
      final sol = BallisticSolver.solve(
        profile: _g7Profile,
        weather: _icaoWeather,
        horizontalRangeYards: 500,
        elevationDiffFt: 0,
        shootingAzimuthDeg: 0,
      );
      expect(sol.velocityAtTargetFps, closeTo(1814, 15));
      expect(sol.dropInches, closeTo(-56.3, 3));
    });

    test('1000yd: velocity ~1086fps, drop ~-400"', () {
      final sol = BallisticSolver.solve(
        profile: _g7Profile,
        weather: _icaoWeather,
        horizontalRangeYards: 1000,
        elevationDiffFt: 0,
        shootingAzimuthDeg: 0,
      );
      expect(sol.velocityAtTargetFps, closeTo(1086, 15));
      expect(sol.dropInches, closeTo(-400, 10));
    });

    test('G7 regression pinned within 0.1 MOA to 600 yd', () {
      // Pinned pyballistic G7 reference drop in MOA to 600 yd
      final refMoa = <double, double>{
        100: 0.00,
        200: -1.61,
        300: -4.16,
        400: -7.22,
        500: -10.76,
        600: -14.80,
      };

      for (final entry in refMoa.entries) {
        final sol = BallisticSolver.solve(
          profile: _g7Profile,
          weather: _icaoWeather,
          horizontalRangeYards: entry.key,
          elevationDiffFt: 0,
          shootingAzimuthDeg: 0,
        );
        expect(
          sol.dropMoa,
          closeTo(entry.value, 0.10),
          reason: 'G7 drop at ${entry.key} yd should match within 0.1 MOA',
        );
      }
    });
  });

  group('Spin Drift & Twist Direction', () {
    test('.308 with 1:11 right twist produces ~2.0" drift at 500 yd', () {
      final rightProfile = RifleProfile.default308();
      final sol = BallisticSolver.solve(
        profile: rightProfile,
        weather: WeatherData.standard(),
        horizontalRangeYards: 500,
        elevationDiffFt: 0,
        shootingAzimuthDeg: 0,
      );
      expect(sol.spinDriftInches, closeTo(2.05, 0.3));
      expect(sol.windDriftInches, closeTo(2.05, 0.3));
      expect(
        sol.windDirection,
        'LEFT',
      ); // Bullet drifts right, shooter dials LEFT
    });

    test('Left twist reverses spin drift direction', () {
      final leftProfile = RifleProfile(
        name: 'Left Twist 308',
        caliber: '.308 Win',
        barrelLengthInches: 24,
        twistRateInches: 11,
        twistDirection: TwistDirection.left,
        sightHeightInches: 1.75,
        zeroDistanceYards: 100,
        clickValueMoa: 0.25,
        muzzleVelocityFps: 2642,
        bulletWeightGrains: 175,
        ballisticCoefficient: 0.224,
        dragModel: DragModel.g7,
      );
      final sol = BallisticSolver.solve(
        profile: leftProfile,
        weather: WeatherData.standard(),
        horizontalRangeYards: 500,
        elevationDiffFt: 0,
        shootingAzimuthDeg: 0,
      );
      expect(sol.spinDriftInches, closeTo(-2.05, 0.3));
      expect(sol.windDriftInches, closeTo(-2.05, 0.3));
      expect(
        sol.windDirection,
        'RIGHT',
      ); // Bullet drifts left, shooter dials RIGHT
    });

    test('Default twist rate is inferred by caliber when not set', () {
      final uncalibrated = RifleProfile(
        name: 'Auto Caliber',
        caliber: '.223 Rem',
        barrelLengthInches: 20,
        twistRateInches: 0, // unconfigured
        sightHeightInches: 1.5,
        zeroDistanceYards: 100,
        clickValueMoa: 0.25,
        muzzleVelocityFps: 3000,
        bulletWeightGrains: 55, // 1:12 SAAMI twist stabilises 55 gr
        ballisticCoefficient: 0.170,
        dragModel: DragModel.g7,
      );
      // Falls back to the SAAMI test-barrel twist from the caliber table.
      expect(uncalibrated.effectiveTwistRate, 12.0);
      expect(uncalibrated.bulletDiameterInches, 0.224);
      expect(uncalibrated.gyroscopicStability, greaterThan(1.0));
    });
  });

  group('Density Altitude Sanity', () {
    test('Sea level standard atmosphere yields ~0 ft density altitude', () {
      final da = densityAltitude(
        tempF: 59.0,
        pressureInHg: 29.92,
        humidityPercent: 0.0,
      );
      expect(da, closeTo(0, 50));
    });

    test('5000 ft standard altitude yields ~5000 ft density altitude', () {
      // ISA at 5000 ft: temp ~41.17°F, pressure ~24.896 inHg
      final da = densityAltitude(
        tempF: 41.17,
        pressureInHg: 24.896,
        humidityPercent: 0.0,
      );
      expect(da, closeTo(5000, 50));
    });

    test(
      'Hot day at sea level produces realistic positive DA (not negative)',
      () {
        // 90°F at sea level (29.92 inHg, 50% RH)
        final da = densityAltitude(
          tempF: 90.0,
          pressureInHg: 29.92,
          humidityPercent: 50.0,
        );
        expect(da, greaterThan(2000));
        expect(da, lessThan(4000));
      },
    );
  });

  group('Free Tier Atmosphere at Elevation', () {
    test(
      'Standard atmosphere at 5000 ft has lower temperature and pressure',
      () {
        final w5k = WeatherData.standard(altitudeFt: 5000);
        expect(w5k.altitudeFt, 5000);
        expect(w5k.temperatureF, closeTo(41.17, 0.5));
        expect(w5k.pressureInHg, closeTo(24.90, 0.2));
      },
    );

    test('Shooting at 5000 ft has less bullet drop than sea level', () {
      final profile = RifleProfile.default308();
      final solSea = BallisticSolver.solve(
        profile: profile,
        weather: WeatherData.standard(altitudeFt: 0),
        horizontalRangeYards: 500,
        elevationDiffFt: 0,
        shootingAzimuthDeg: 0,
      );
      final sol5k = BallisticSolver.solve(
        profile: profile,
        weather: WeatherData.standard(altitudeFt: 5000),
        horizontalRangeYards: 500,
        elevationDiffFt: 0,
        shootingAzimuthDeg: 0,
      );
      // Thinner air at 5000 ft reduces aerodynamic drag → bullet retains more velocity and drops less
      expect(
        sol5k.velocityAtTargetFps,
        greaterThan(solSea.velocityAtTargetFps),
      );
      expect(sol5k.dropInches.abs(), lessThan(solSea.dropInches.abs()));
    });
  });

  group('Basic sanity checks', () {
    test('.308 default profile at 500y produces reasonable values', () {
      final profile = RifleProfile.default308();
      final weather = WeatherData.standard();
      final sol = BallisticSolver.solve(
        profile: profile,
        weather: weather,
        horizontalRangeYards: 500,
        elevationDiffFt: 0,
        shootingAzimuthDeg: 0,
      );
      expect(sol.dropInches.abs(), greaterThan(20));
      expect(sol.dropInches.abs(), lessThan(80));
      expect(sol.velocityAtTargetFps, greaterThan(1500));
      expect(sol.velocityAtTargetFps, lessThan(2400));
      // No wind: lateral drift is pure spin drift (~2.05 inches)
      expect(sol.spinDriftInches, closeTo(2.05, 0.5));
      expect(sol.windDriftInches, closeTo(2.05, 0.5));
    });

    test('Crosswind produces lateral drift', () {
      final profile = RifleProfile.default308();
      const weather = WeatherData(
        temperatureF: 59,
        humidityPercent: 50,
        pressureInHg: 29.92,
        windSpeedMph: 10,
        windDirectionDeg: 270,
        source: WeatherSource.live,
      );
      final sol = BallisticSolver.solve(
        profile: profile,
        weather: weather,
        horizontalRangeYards: 500,
        elevationDiffFt: 0,
        shootingAzimuthDeg: 0,
      );
      expect(sol.windDriftInches.abs(), greaterThan(3));
    });

    test('100yd with 50ft elevation diff gives sane drop', () {
      final profile = RifleProfile.default308();
      final weather = WeatherData.standard();
      final sol = BallisticSolver.solve(
        profile: profile,
        weather: weather,
        horizontalRangeYards: 100,
        elevationDiffFt: 50, // target 50ft above shooter
        shootingAzimuthDeg: 0,
      );
      expect(sol.dropMoa.abs(), lessThan(2.0));
    });

    test('100yd with 200ft elevation diff gives sane drop', () {
      final profile = RifleProfile.default308();
      final weather = WeatherData.standard();
      final sol = BallisticSolver.solve(
        profile: profile,
        weather: weather,
        horizontalRangeYards: 100,
        elevationDiffFt: 200, // steep uphill
        shootingAzimuthDeg: 0,
      );
      expect(sol.dropMoa.abs(), lessThan(5.0));
    });
  });
}
