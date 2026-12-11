import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/blocs/shotgun_pattern_cubit.dart';
import 'package:atlix/blocs/solution_cubit.dart';
import 'package:atlix/ballistics/pattern_engine.dart';
import 'package:atlix/models/calibration_record.dart';
import 'package:atlix/models/pattern_result.dart';
import 'package:atlix/models/rifle_profile.dart';
import 'package:atlix/models/saved_line.dart';
import 'package:atlix/models/shot_solution.dart';
import 'package:atlix/models/shotgun_setup.dart';
import 'package:atlix/models/weather_data.dart';
import 'package:atlix/services/elevation_service.dart';
import 'package:atlix/services/shotgun_service.dart';
import 'package:atlix/services/weather_service.dart';

class _FakeElevation extends ElevationService {
  final (double, double)? pair;
  final calls = <List<double>>[];
  _FakeElevation(this.pair);

  @override
  Future<(double, double)?> getElevationPairFeetOrNull(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) async {
    calls.add([lat1, lon1, lat2, lon2]);
    return pair;
  }
}

class _FakeWeather extends WeatherService {
  final calls = <(double, double)>[];

  @override
  Future<WeatherData> fetchWeather(double lat, double lon) async {
    calls.add((lat, lon));
    return const WeatherData(
      temperatureF: 59,
      humidityPercent: 50,
      pressureInHg: 29.92,
      windSpeedMph: 0,
      windDirectionDeg: 0,
      source: WeatherSource.live,
    );
  }
}

class _FakeShotgunService extends ShotgunService {
  @override
  Future<CalibrationRecord?> loadCalibration(String setupId) async => null;
}

final _rifle = RifleProfile(
  name: '.308 test',
  caliber: '.308',
  barrelLengthInches: 24,
  twistRateInches: 10,
  sightHeightInches: 1.5,
  zeroDistanceYards: 100,
  clickValueMoa: 0.25,
  muzzleVelocityFps: 2700,
  bulletWeightGrains: 168,
  ballisticCoefficient: 0.223,
  dragModel: DragModel.g7,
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

// Shooter and target ~0.01° of latitude apart (≈ 1216 yd, due north).
const _sLat = 45.0, _sLon = -66.0;
const _tLat = 45.01, _tLon = -66.0;

SolutionCubit _cubit(_FakeElevation e, _FakeWeather w) =>
    SolutionCubit(weatherService: w, elevationService: e);

SolutionReady _ready(SolutionCubit c) {
  expect(c.state, isA<SolutionReady>());
  return c.state as SolutionReady;
}

void main() {
  group('SolutionCubit: custom shooter origin', () {
    test('samples elevation at BOTH origin and target', () async {
      final elev = _FakeElevation((1000, 1500));
      final cubit = _cubit(elev, _FakeWeather());
      await cubit.compute(
        profile: _rifle,
        shooterLat: _sLat,
        shooterLon: _sLon,
        targetLat: _tLat,
        targetLon: _tLon,
        customOrigin: true,
        skipWeatherApi: true,
      );
      expect(elev.calls, [
        [_sLat, _sLon, _tLat, _tLon],
      ]);
      final r = _ready(cubit);
      // Uphill shot: target is 500 ft above the origin over ~1216 yd.
      expect(r.solution.shotAngleDeg, closeTo(7.8, 0.2));
      expect(r.elevationAvailable, isTrue);
      await cubit.close();
    });

    test('range matches the origin → target distance, not GPS', () async {
      final cubit = _cubit(_FakeElevation((0, 0)), _FakeWeather());
      await cubit.compute(
        profile: _rifle,
        shooterLat: _sLat,
        shooterLon: _sLon,
        targetLat: _tLat,
        targetLon: _tLon,
        customOrigin: true,
        skipWeatherApi: true,
      );
      expect(_ready(cubit).solution.rangeYards, closeTo(1216, 4));
      await cubit.close();
    });

    test('flags the solution as custom-origin (and GPS by default)', () async {
      final cubit = _cubit(_FakeElevation((0, 0)), _FakeWeather());
      await cubit.compute(
        profile: _rifle,
        shooterLat: _sLat,
        shooterLon: _sLon,
        targetLat: _tLat,
        targetLon: _tLon,
        lineId: 'line-1',
        customOrigin: true,
        skipWeatherApi: true,
      );
      expect(_ready(cubit).customOrigin, isTrue);
      expect(_ready(cubit).lineId, 'line-1');

      await cubit.compute(
        profile: _rifle,
        shooterLat: _sLat,
        shooterLon: _sLon,
        targetLat: _tLat,
        targetLon: _tLon,
        skipWeatherApi: true,
      );
      expect(_ready(cubit).customOrigin, isFalse);
      await cubit.close();
    });

    test('density altitude follows the origin elevation', () async {
      Future<double> daAt(double originFt) async {
        final cubit = _cubit(
          _FakeElevation((originFt, originFt)),
          _FakeWeather(),
        );
        await cubit.compute(
          profile: _rifle,
          shooterLat: _sLat,
          shooterLon: _sLon,
          targetLat: _tLat,
          targetLon: _tLon,
          customOrigin: true,
          skipWeatherApi: true,
        );
        final da = _ready(cubit).solution.densityAltitudeFt;
        await cubit.close();
        return da;
      }

      final low = await daAt(0);
      final high = await daAt(6000);
      expect(high, greaterThan(low + 4000));
    });

    test('pro tier fetches weather where a custom shooter stands', () async {
      final weather = _FakeWeather();
      final cubit = _cubit(_FakeElevation((0, 0)), weather);
      await cubit.compute(
        profile: _rifle,
        shooterLat: _sLat,
        shooterLon: _sLon,
        targetLat: _tLat,
        targetLon: _tLon,
        customOrigin: true,
      );
      expect(weather.calls, [(_sLat, _sLon)]);
      await cubit.close();
    });

    test('default (GPS) flow still fetches weather at the target', () async {
      final weather = _FakeWeather();
      final cubit = _cubit(_FakeElevation((0, 0)), weather);
      await cubit.compute(
        profile: _rifle,
        shooterLat: _sLat,
        shooterLon: _sLon,
        targetLat: _tLat,
        targetLon: _tLon,
      );
      expect(weather.calls, [(_tLat, _tLon)]);
      await cubit.close();
    });

    test('offline elevation falls back to a level shot and says so', () async {
      final cubit = _cubit(_FakeElevation(null), _FakeWeather());
      await cubit.compute(
        profile: _rifle,
        shooterLat: _sLat,
        shooterLon: _sLon,
        targetLat: _tLat,
        targetLon: _tLon,
        customOrigin: true,
        skipWeatherApi: true,
      );
      final r = _ready(cubit);
      expect(r.elevationAvailable, isFalse);
      expect(r.solution.shotAngleDeg, 0);
      expect(r.solution.rangeYards, closeTo(1216, 4));
      await cubit.close();
    });

    test('wind is resolved against the origin → target bearing', () async {
      Future<ShotSolution> shoot(double tLat, double tLon) async {
        final cubit = _cubit(_FakeElevation((0, 0)), _FakeWeather());
        await cubit.compute(
          profile: _rifle,
          shooterLat: _sLat,
          shooterLon: _sLon,
          targetLat: tLat,
          targetLon: tLon,
          customOrigin: true,
          windSpeedMph: 10,
          windDirectionDeg: 0, // from the north
          skipWeatherApi: true,
        );
        final s = _ready(cubit).solution;
        await cubit.close();
        return s;
      }

      final north = await shoot(_tLat, _sLon);
      expect(north.headwindMph, closeTo(10, 0.1));
      expect(north.crosswindMph.abs(), lessThan(0.1));

      final east = await shoot(_sLat, _sLon + 0.013);
      expect(east.crosswindMph, closeTo(10, 0.2)); // from the left
      expect(east.headwindMph.abs(), lessThan(0.2));
      expect(east.windDriftInches, isNot(0));

      final west = await shoot(_sLat, _sLon - 0.013);
      expect(west.crosswindMph, closeTo(-10, 0.2)); // from the right
    });

    test('origin on top of the target is rejected', () async {
      final cubit = _cubit(_FakeElevation((0, 0)), _FakeWeather());
      await cubit.compute(
        profile: _rifle,
        shooterLat: _sLat,
        shooterLon: _sLon,
        targetLat: _sLat,
        targetLon: _sLon,
        customOrigin: true,
        skipWeatherApi: true,
      );
      expect(cubit.state, isA<SolutionError>());
      await cubit.close();
    });

    test('show() re-displays a saved shot with its origin flag', () async {
      final cubit = _cubit(_FakeElevation((0, 0)), _FakeWeather());
      await cubit.compute(
        profile: _rifle,
        shooterLat: _sLat,
        shooterLon: _sLon,
        targetLat: _tLat,
        targetLon: _tLon,
        skipWeatherApi: true,
      );
      final solution = _ready(cubit).solution;
      cubit.clear();
      cubit.show(solution, lineId: 'abc', customOrigin: true);
      expect(_ready(cubit).customOrigin, isTrue);
      expect(_ready(cubit).lineId, 'abc');
      cubit.show(solution, lineId: 'abc');
      expect(_ready(cubit).customOrigin, isFalse);
      await cubit.close();
    });
  });

  group('ShotgunPatternCubit: custom shooter origin', () {
    ShotgunPatternCubit cubit() => ShotgunPatternCubit(
      engine: PatternEngine(),
      service: _FakeShotgunService(),
    );

    test('predict() carries the custom origin and endpoints', () async {
      final c = cubit();
      await c.predict(
        setup: _shotgun,
        distanceYards: 32,
        shooterLat: _sLat,
        shooterLon: _sLon,
        targetLat: _tLat,
        targetLon: _tLon,
        lineId: 'p1',
        customOrigin: true,
      );
      final s = c.state as PatternReady;
      expect(s.customOrigin, isTrue);
      expect(s.shooterLat, _sLat);
      expect(s.targetLat, _tLat);
      expect(s.lineId, 'p1');
      expect(s.result.distanceYards, 32);
      await c.close();
    });

    test(
      'pattern widens with a longer custom origin → target distance',
      () async {
        final c = cubit();
        await c.predict(setup: _shotgun, distanceYards: 20, customOrigin: true);
        final near = (c.state as PatternReady).result;
        await c.predict(setup: _shotgun, distanceYards: 45, customOrigin: true);
        final far = (c.state as PatternReady).result;
        expect(
          far.spreadDiameterInches,
          greaterThan(near.spreadDiameterInches),
        );
        await c.close();
      },
    );

    test('default predict() is not custom; show() keeps the flag', () async {
      final c = cubit();
      await c.predict(setup: _shotgun, distanceYards: 30);
      final result = (c.state as PatternReady).result;
      expect((c.state as PatternReady).customOrigin, isFalse);

      await c.show(
        result,
        setup: _shotgun,
        shooterLat: _sLat,
        shooterLon: _sLon,
        targetLat: _tLat,
        targetLon: _tLon,
        lineId: 'p2',
        customOrigin: true,
      );
      expect((c.state as PatternReady).customOrigin, isTrue);
      expect((c.state as PatternReady).lineId, 'p2');
      await c.close();
    });
  });

  group('SavedLine custom origin', () {
    SavedLine line({bool custom = false}) => SavedLine(
      id: 'l1',
      type: SavedLineType.shotgun,
      profileId: 'p',
      shooterLat: _sLat,
      shooterLon: _sLon,
      targetLat: _tLat,
      targetLon: _tLon,
      pattern: const PatternResult(
        distanceYards: 30,
        spreadDiameterInches: 28,
        r50Inches: 8,
        r75Inches: 12,
        pelletsIn10Circle: 60,
        pelletsIn20Circle: 150,
        poiOffsetXInches: 0,
        poiOffsetYInches: 0,
        isCalibrated: false,
        totalPellets: 281,
      ),
      customOrigin: custom,
    );

    test('round-trips through JSON', () {
      final back = SavedLine.fromJson(line(custom: true).toJson());
      expect(back.customOrigin, isTrue);
      expect(back.shooterLat, _sLat);
    });

    test('lines saved before this feature load as GPS shots', () {
      final json = line().toJson()..remove('customOrigin');
      expect(SavedLine.fromJson(json).customOrigin, isFalse);
    });
  });
}
