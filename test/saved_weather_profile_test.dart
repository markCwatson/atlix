import 'dart:convert';
import 'dart:io';

import 'package:atlix/models/location_weather.dart';
import 'package:atlix/models/weather_profile.dart';
import 'package:atlix/services/backup/backup_validation.dart';
import 'package:atlix/services/saved_weather_area.dart';
import 'package:atlix/services/weather_profile_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'fixtures/open_meteo_location_weather.dart';

final _legacy = <String, dynamic>{
  'id': 'legacy-1',
  'label': 'NW 12 mph — 10/4 6:00',
  'latitude': 45.0,
  'longitude': -63.0,
  'windSpeedMph': 12.5,
  'windDirectionDeg': 315.0,
  'targetTime': '2026-10-04T06:00:00.000',
  'fetchedAt': '2026-10-03T20:00:00.000',
};

LocationWeather _snapshot() =>
    LocationWeather.fromOpenMeteo(openMeteoFixture())!;

void main() {
  group('WeatherProfile v2', () {
    test('snapshot serializes and round-trips the full forecast', () {
      final w = _snapshot();
      final p = WeatherProfile.snapshot(
        id: 'v2-1',
        name: 'Cabin',
        latitude: 45.36,
        longitude: -63.28,
        weather: w,
        savedAt: DateTime.utc(2026, 12, 11, 18),
      );
      expect(p.version, 2);
      expect(p.hasSnapshot, isTrue);
      expect(p.radiusMeters, 10000.0);
      expect(p.savedAtUtc, DateTime.utc(2026, 12, 11, 18));
      expect(p.utcOffsetSeconds, w.utcOffsetSeconds);
      // Legacy wind fields stay populated from the snapshot.
      expect(p.windSpeedMph, closeTo(w.current.windSpeedMph, 1e-9));
      expect(p.windDirectionDeg, w.current.windDirectionDeg);

      final json = jsonDecode(jsonEncode(p.toJson())) as Map<String, dynamic>;
      expect(json['version'], 2);
      expect(json['name'], 'Cabin');
      expect(json['centerLat'], 45.36);
      expect(json['radiusMeters'], 10000.0);
      expect(json['savedAt'], '2026-12-11T18:00:00.000Z');
      // Legacy keys still present for older app versions.
      for (final k in _legacy.keys) {
        expect(json.containsKey(k), isTrue, reason: k);
      }

      final back = WeatherProfile.fromJson(json);
      expect(back.hasSnapshot, isTrue);
      expect(back.name, 'Cabin');
      expect(back.displayName, 'Cabin');
      final bw = back.weather!;
      expect(bw.current.temperatureF, w.current.temperatureF);
      expect(bw.current.feelsLikeF, w.current.feelsLikeF);
      expect(bw.hourly.length, w.hourly.length);
      expect(bw.hourly.length, greaterThanOrEqualTo(7 * 24));
      expect(bw.daily.length, w.daily.length);
      expect(bw.hourly[5].time, w.hourly[5].time);
      expect(bw.hourly[5].windSpeedMph, w.hourly[5].windSpeedMph);
      expect(
        bw.hourly[5].precipitationProbability,
        w.hourly[5].precipitationProbability,
      );
      expect(bw.pressureTrend, w.pressureTrend);
      expect(bw.utcOffsetSeconds, w.utcOffsetSeconds);
    });

    test('legacy wind-only records still read and re-save unchanged', () {
      final p = WeatherProfile.fromJson(_legacy);
      expect(p.version, 1);
      expect(p.hasSnapshot, isFalse);
      expect(p.name, isNull);
      expect(p.displayName, 'NW 12 mph — 10/4 6:00');
      expect(p.windSpeedMph, 12.5);
      expect(p.radiusMeters, 10000.0);
      expect(
        p.savedTimeUtc,
        DateTime.parse('2026-10-03T20:00:00.000').toUtc(),
      );
      expect(p.toJson(), _legacy);
    });

    test('v2 record with an unreadable snapshot falls back to wind-only', () {
      final json = {..._legacy, 'version': 2, 'weather': 'broken'};
      final p = WeatherProfile.fromJson(json);
      expect(p.hasSnapshot, isFalse);
      expect(p.windSpeedMph, 12.5);
    });

    test('rename and refresh keep id and area', () {
      final p = WeatherProfile.snapshot(
        id: 'v2-2',
        name: 'Old',
        latitude: 45.0,
        longitude: -63.0,
        weather: _snapshot(),
      );
      final r = p.copyWith(
        name: 'New',
        weather: _snapshot(),
        savedAtUtc: DateTime.utc(2026, 12, 12),
      );
      expect(r.id, 'v2-2');
      expect(r.name, 'New');
      expect(r.radiusMeters, p.radiusMeters);
      expect(r.savedAtUtc, DateTime.utc(2026, 12, 12));
      expect(r.hasSnapshot, isTrue);
    });

    test('backup validation accepts legacy and v2 records', () {
      final v2 = WeatherProfile.snapshot(
        id: 'v2-3',
        name: 'Ridge',
        latitude: 45.0,
        longitude: -63.0,
        weather: _snapshot(),
      ).toJson();
      decodeListRecord('weather_profiles', _legacy);
      decodeListRecord(
        'weather_profiles',
        jsonDecode(jsonEncode(v2)) as Map<String, dynamic>,
      );
    });
  });

  group('WeatherProfileService', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('atlix_wx_');
      Hive.init(dir.path);
    });
    tearDown(() async {
      await Hive.close();
      dir.deleteSync(recursive: true);
    });

    test('stores mixed legacy + v2 and updates in place', () async {
      final svc = WeatherProfileService();
      await svc.save(WeatherProfile.fromJson(_legacy));
      final v2 = WeatherProfile.snapshot(
        id: 'v2',
        name: 'Camp',
        latitude: 44.0,
        longitude: -64.0,
        weather: _snapshot(),
      );
      await svc.save(v2);
      var all = await svc.loadAll();
      expect(all.map((p) => p.id), ['v2', 'legacy-1']);
      expect(all.first.hasSnapshot, isTrue);
      expect(all.last.hasSnapshot, isFalse);

      await svc.update(v2.copyWith(name: 'Camp 2'));
      all = await svc.loadAll();
      expect(all.length, 2);
      expect(all.first.name, 'Camp 2');
    });
  });

  group('SavedWeatherArea', () {
    test('haversine distance and 10 km containment', () {
      // 1 degree of latitude ~ 111.2 km.
      expect(
        SavedWeatherArea.distanceMeters(45, -63, 46, -63),
        closeTo(111195, 200),
      );
      // ~9 km north is inside, ~11 km north is outside.
      final inside = SavedWeatherArea.destination(45, -63, 0, 9000);
      final outside = SavedWeatherArea.destination(45, -63, 0, 11000);
      expect(
        SavedWeatherArea.contains(
          centerLat: 45,
          centerLon: -63,
          radiusMeters: 10000,
          lat: inside.$1,
          lon: inside.$2,
        ),
        isTrue,
      );
      expect(
        SavedWeatherArea.contains(
          centerLat: 45,
          centerLon: -63,
          radiusMeters: 10000,
          lat: outside.$1,
          lon: outside.$2,
        ),
        isFalse,
      );
      // Far away (another continent) is outside.
      expect(
        SavedWeatherArea.contains(
          centerLat: 45,
          centerLon: -63,
          radiusMeters: 10000,
          lat: -33.8,
          lon: 151.2,
        ),
        isFalse,
      );
    });

    test('geodesic circle ring is closed and 10 km from the centre', () {
      final ring = SavedWeatherArea.circleRing(
        centerLat: 45.36,
        centerLon: -63.28,
        radiusMeters: 10000,
      );
      expect(ring.length, 97);
      expect(ring.first[0], closeTo(ring.last[0], 1e-9));
      expect(ring.first[1], closeTo(ring.last[1], 1e-9));
      for (final pt in ring) {
        expect(
          SavedWeatherArea.distanceMeters(45.36, -63.28, pt[1], pt[0]),
          closeTo(10000, 1),
        );
      }
      final gj =
          jsonDecode(
                SavedWeatherArea.geoJson(
                  centerLat: 45.36,
                  centerLon: -63.28,
                  radiusMeters: 10000,
                  label: 'Cabin · 10 km area',
                ),
              )
              as Map<String, dynamic>;
      final features = gj['features'] as List;
      expect(features.length, 3);
      expect(features[0]['geometry']['type'], 'Polygon');
      expect(features[1]['properties']['label'], 'Cabin · 10 km area');
    });

    test('ring across the antimeridian stays continuous', () {
      final ring = SavedWeatherArea.circleRing(
        centerLat: 10,
        centerLon: 179.98,
        radiusMeters: 10000,
      );
      for (var i = 1; i < ring.length; i++) {
        expect((ring[i][0] - ring[i - 1][0]).abs(), lessThan(1));
      }
    });

    test('wind opacity fades outside the circle', () {
      expect(SavedWeatherArea.windOpacity(0, 10000), 1);
      expect(SavedWeatherArea.windOpacity(10000, 10000), 1);
      expect(SavedWeatherArea.windOpacity(11250, 10000), closeTo(0.5, 1e-9));
      expect(SavedWeatherArea.windOpacity(12500, 10000), 0);
      expect(SavedWeatherArea.windOpacity(50000, 10000), 0);
    });

    test('fit zoom frames a 10 km circle', () {
      final z = SavedWeatherArea.fitZoom(centerLat: 45, radiusMeters: 10000);
      expect(z, inInclusiveRange(8.0, 11.5));
    });
  });
}
