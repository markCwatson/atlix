import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/ballistics/conversions.dart';
import 'package:atlix/ballistics/max_range.dart';
import 'package:atlix/ballistics/pattern_engine.dart';
import 'package:atlix/ballistics/solver.dart';
import 'package:atlix/blocs/shotgun_pattern_cubit.dart';
import 'package:atlix/blocs/solution_cubit.dart';
import 'package:atlix/models/calibration_record.dart';
import 'package:atlix/models/rifle_profile.dart';
import 'package:atlix/models/shotgun_setup.dart';
import 'package:atlix/models/weapon_profile.dart';
import 'package:atlix/models/weather_data.dart';
import 'package:atlix/services/elevation_service.dart';
import 'package:atlix/services/shotgun_service.dart';
import 'package:atlix/services/weather_service.dart';

class _FakeElevation extends ElevationService {
  @override
  Future<(double, double)?> getElevationPairFeetOrNull(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) async => (0.0, 0.0);
}

class _FakeWeather extends WeatherService {
  @override
  Future<WeatherData> fetchWeather(double lat, double lon) async =>
      const WeatherData(
        temperatureF: 59,
        humidityPercent: 50,
        pressureInHg: 29.92,
        windSpeedMph: 0,
        windDirectionDeg: 0,
        source: WeatherSource.live,
      );
}

class _FakeShotgunService extends ShotgunService {
  @override
  Future<CalibrationRecord?> loadCalibration(String setupId) async => null;
}

const _icao = WeatherData(
  temperatureF: 59,
  humidityPercent: 0,
  pressureInHg: 29.92,
  windSpeedMph: 0,
  windDirectionDeg: 0,
  source: WeatherSource.estimated,
);

final _rifle = RifleProfile.default308();

/// Slow, low-BC rimfire-like load: the solver's 10 s limit stops it well
/// short of very long targets.
final _slowRifle = RifleProfile(
  name: 'slow test',
  caliber: '.22 LR',
  barrelLengthInches: 20,
  twistRateInches: 16,
  sightHeightInches: 1.5,
  zeroDistanceYards: 50,
  clickValueMoa: 0.25,
  muzzleVelocityFps: 900,
  bulletWeightGrains: 40,
  ballisticCoefficient: 0.08,
  dragModel: DragModel.g1,
);

final _shotgun = ShotgunSetup(
  name: '12ga Mod',
  gauge: Gauge.g12,
  barrelLengthInches: 28,
  chokeType: ChokeType.modified,
  loadName: '#6 Lead',
  shotCategory: ShotCategory.lead,
  shotSize: ShotSize.s6,
  pelletCount: 281,
  muzzleVelocityFps: 1330,
  wadType: WadType.plastic,
  ammoSpreadClass: AmmoSpreadClass.standard,
);

// Halifax, NS.
const _sLat = 44.6488, _sLon = -63.5752;

/// Latitude [yards] due north of the shooter.
double _north(double yards) {
  var lo = _sLat, hi = _sLat + 60;
  for (var i = 0; i < 100; i++) {
    final mid = (lo + hi) / 2;
    if (haversineYards(_sLat, _sLon, mid, _sLon) < yards) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return (lo + hi) / 2;
}

SolutionCubit _solutionCubit() => SolutionCubit(
  weatherService: _FakeWeather(),
  elevationService: _FakeElevation(),
);

Future<void> _shoot(
  SolutionCubit c,
  double yards, {
  RifleProfile? profile,
  bool customOrigin = false,
}) => c.compute(
  profile: profile ?? _rifle,
  shooterLat: _sLat,
  shooterLon: _sLon,
  targetLat: _north(yards),
  targetLon: _sLon,
  customOrigin: customOrigin,
  skipWeatherApi: true,
);

void main() {
  group('max range constants and messages', () {
    test('limits are 1,500 yd rifle and 200 yd shotgun', () {
      expect(maxRangeYardsFor(WeaponType.rifle), 1500);
      expect(maxRangeYardsFor(WeaponType.shotgun), 200);
    });

    test('the limit itself is allowed, anything beyond is not', () {
      expect(exceedsMaxRange(1500, WeaponType.rifle), isFalse);
      expect(exceedsMaxRange(1500.01, WeaponType.rifle), isTrue);
      expect(exceedsMaxRange(200, WeaponType.shotgun), isFalse);
      expect(exceedsMaxRange(200.01, WeaponType.shotgun), isTrue);
    });

    test('messages match the requested wording', () {
      expect(
        targetTooFarMessage(WeaponType.rifle),
        'Target too far (max 1,500 yd)',
      );
      expect(
        targetTooFarMessage(WeaponType.shotgun),
        'Target too far (max 200 yd)',
      );
    });
  });

  group('SolutionCubit max range (rifle)', () {
    test('1,500 yd passes', () async {
      final c = _solutionCubit();
      await _shoot(c, 1500);
      expect(c.state, isA<SolutionReady>());
      expect((c.state as SolutionReady).solution.rangeYards, closeTo(1500, 1));
      await c.close();
    });

    test('just over 1,500 yd is rejected with "Target too far"', () async {
      final c = _solutionCubit();
      await _shoot(c, 1510);
      expect(c.state, isA<SolutionError>());
      expect(
        (c.state as SolutionError).message,
        'Target too far (max 1,500 yd)',
      );
      await c.close();
    });

    test('cross-country target (Halifax to Vancouver) is rejected', () async {
      final c = _solutionCubit();
      await c.compute(
        profile: _rifle,
        shooterLat: _sLat,
        shooterLon: _sLon,
        targetLat: 49.2827,
        targetLon: -123.1207,
        skipWeatherApi: true,
      );
      expect(c.state, isA<SolutionError>());
      expect(
        (c.state as SolutionError).message,
        'Target too far (max 1,500 yd)',
      );
      await c.close();
    });

    test('point-to-point (custom origin) is rejected the same way', () async {
      final c = _solutionCubit();
      await _shoot(c, 5000, customOrigin: true);
      expect(c.state, isA<SolutionError>());
      expect(
        (c.state as SolutionError).message,
        'Target too far (max 1,500 yd)',
      );
      await c.close();
    });

    test('showTooFar() emits the error banner state', () async {
      final c = _solutionCubit();
      c.showTooFar(targetTooFarMessage(WeaponType.rifle));
      expect(c.state, isA<SolutionError>());
      expect(
        (c.state as SolutionError).message,
        'Target too far (max 1,500 yd)',
      );
      await c.close();
    });

    test('normal hunting ranges still compute', () async {
      final c = _solutionCubit();
      await _shoot(c, 300);
      expect(c.state, isA<SolutionReady>());
      await c.close();
    });
  });

  group('ShotgunPatternCubit max range', () {
    ShotgunPatternCubit cubit() => ShotgunPatternCubit(
      engine: PatternEngine(),
      service: _FakeShotgunService(),
    );

    test('200 yd passes', () async {
      final c = cubit();
      await c.predict(setup: _shotgun, distanceYards: 200);
      expect(c.state, isA<PatternReady>());
      await c.close();
    });

    test('over 200 yd is rejected with "Target too far"', () async {
      final c = cubit();
      await c.predict(
        setup: _shotgun,
        distanceYards: 250,
        shooterLat: _sLat,
        shooterLon: _sLon,
        targetLat: _north(250),
        targetLon: _sLon,
        customOrigin: true,
      );
      expect(c.state, isA<PatternError>());
      expect((c.state as PatternError).message, 'Target too far (max 200 yd)');
      await c.close();
    });

    test('showTooFar() emits the error banner state', () async {
      final c = cubit();
      c.showTooFar(targetTooFarMessage(WeaponType.shotgun));
      expect(c.state, isA<PatternError>());
      await c.close();
    });
  });

  group('solver 10 s cutoff safety net', () {
    test('slow load that cannot reach the target in 10 s throws', () {
      expect(
        () => BallisticSolver.solve(
          profile: _slowRifle,
          weather: _icao,
          horizontalRangeYards: 5000,
          elevationDiffFt: 0,
          shootingAzimuthDeg: 0,
        ),
        throwsA(isA<TargetNotReachedException>()),
      );
    });

    test('cubit maps the safety net to "Target too far"', () async {
      // Within the 1,500 yd rifle cap, so only the solver safety net can
      // reject it.
      final c = _solutionCubit();
      await _shoot(c, 1400, profile: _slowRifle);
      expect(c.state, isA<SolutionError>());
      expect(
        (c.state as SolutionError).message,
        'Target too far (max 1,500 yd)',
      );
      await c.close();
    });

    test('normal long shots within the limit still solve', () {
      final s = BallisticSolver.solve(
        profile: _rifle,
        weather: _icao,
        horizontalRangeYards: 1500,
        elevationDiffFt: 0,
        shootingAzimuthDeg: 0,
      );
      expect(s.rangeYards, closeTo(1500, 0.01));
      expect(s.velocityAtTargetFps, greaterThan(0));
      expect(s.timeOfFlightSec, lessThan(10));
    });
  });

  group('shot error messages', () {
    test('range-limit messages are warnings, failures are not', () {
      expect(
        isRangeLimitMessage(targetTooFarMessage(WeaponType.rifle)),
        isTrue,
      );
      expect(
        isRangeLimitMessage(targetTooFarMessage(WeaponType.shotgun)),
        isTrue,
      );
      expect(isRangeLimitMessage('Target too close'), isTrue);
      expect(isRangeLimitMessage('Computation failed: boom'), isFalse);
      expect(isRangeLimitMessage('Pattern prediction failed: boom'), isFalse);
    });

    test('after clear(), the same too-far message is emitted again', () async {
      final c = _solutionCubit();
      final seen = <SolutionState>[];
      final sub = c.stream.listen(seen.add);
      final msg = targetTooFarMessage(WeaponType.rifle);
      c.showTooFar(msg);
      c.showTooFar(msg); // identical state: suppressed while still in error
      await Future<void>.delayed(Duration.zero);
      expect(seen.whereType<SolutionError>().length, 1);
      c.clear();
      c.showTooFar(msg);
      await Future<void>.delayed(Duration.zero);
      expect(seen.whereType<SolutionError>().length, 2);
      expect(seen.last, isA<SolutionError>());
      await sub.cancel();
      await c.close();
    });
  });
}
