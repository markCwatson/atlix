import 'dart:convert';

import 'package:atlix/models/location_weather.dart';
import 'package:atlix/services/location_weather_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fixtures/open_meteo_location_weather.dart';

void main() {
  group('LocationWeather.fromOpenMeteo', () {
    final w = LocationWeather.fromOpenMeteo(openMeteoFixture())!;

    test('converts current conditions to imperial units', () {
      expect(w.current.temperatureF, closeTo(32, 0.01));
      expect(w.current.feelsLikeF, closeTo(25.7, 0.01));
      expect(w.current.windSpeedMph, closeTo(11, 0.05));
      expect(w.current.windDirectionDeg, 0);
      expect(w.current.pressureInHg, closeTo(29.41, 0.01));
      expect(w.current.precipitationIn, closeTo(0.5 / 25.4, 1e-9));
      expect(w.current.condition.label, 'Overcast');
      expect(w.utcOffsetSeconds, -14400);
    });

    test('parses daily high/low and precipitation', () {
      final today = w.today!;
      expect(today.dateKey, '2026-12-11');
      expect(today.highF, closeTo(32.9, 0.01));
      expect(today.lowF, closeTo(31.1, 0.01));
      expect(today.precipitationIn, closeTo(0.06, 0.0001));
      expect(w.daily, hasLength(7));
    });

    test('groups hourly points by local date', () {
      expect(w.hourly, hasLength(7 * 24));
      expect(w.dayKeys, [
        '2026-12-11',
        '2026-12-12',
        '2026-12-13',
        '2026-12-14',
        '2026-12-15',
        '2026-12-16',
        '2026-12-17',
      ]);
      expect(w.hourlyByDay['2026-12-12'], hasLength(24));
      // Today starts at the current hour (14:00 → 10 hours left).
      final today = w.hoursFor('2026-12-11');
      expect(today, hasLength(10));
      expect(today.first.time.hour, 14);
      expect(w.hoursFor('2026-12-12').first.time.hour, 0);
    });

    test('rain vs snow precipitation in inches', () {
      final rain = LocationWeather.fromOpenMeteo(
        openMeteoFixture(rainMm: 2.54),
      )!;
      expect(rain.hourly.first.rainIn, closeTo(0.1, 1e-9));
      expect(rain.hourly.first.isSnow, isFalse);
      final snow = LocationWeather.fromOpenMeteo(
        openMeteoFixture(snowCm: 2.54),
      )!;
      expect(snow.hourly.first.snowfallIn, closeTo(1.0, 1e-9));
      expect(snow.hourly.first.isSnow, isTrue);
    });

    test('returns null for malformed payloads', () {
      expect(LocationWeather.fromOpenMeteo({}), isNull);
      expect(
        LocationWeather.fromOpenMeteo({'current': {}, 'hourly': {}}),
        isNull,
      );
    });
  });

  group('pressure trend', () {
    // Hour index 14 is "now"; 11 is 3 hours earlier.
    PressureTrend trendFor(double past, double now) =>
        LocationWeather.fromOpenMeteo(
          openMeteoFixture(
            pressureHpa: (i) => i == 14 ? now : (i == 11 ? past : 1000),
          ),
        )!.pressureTrend;

    test('rising when up ≥ 0.02 inHg over 3 h', () {
      expect(trendFor(1000, 1001), PressureTrend.rising);
    });
    test('falling when down ≥ 0.02 inHg over 3 h', () {
      expect(trendFor(1001, 1000), PressureTrend.falling);
    });
    test('steady for small changes', () {
      expect(trendFor(1000, 1000.3), PressureTrend.steady);
    });
    test('early hours compare against 3 h ahead', () {
      final w = LocationWeather.fromOpenMeteo(
        openMeteoFixture(
          currentTime: '2026-12-11T01:00',
          pressureHpa: (i) => 1000.0 + i, // climbing 1 hPa/h
        ),
      )!;
      expect(w.pressureTrend, PressureTrend.rising);
    });
  });

  group('WMO code mapping', () {
    test('maps codes to concise labels and icons', () {
      expect(WeatherCondition.fromWmo(0).label, 'Clear');
      expect(WeatherCondition.fromWmo(0).icon, Icons.wb_sunny);
      expect(
        WeatherCondition.fromWmo(0, isDay: false).icon,
        Icons.nightlight_round,
      );
      expect(WeatherCondition.fromWmo(2).label, 'Partly Cloudy');
      expect(WeatherCondition.fromWmo(3).label, 'Overcast');
      expect(WeatherCondition.fromWmo(45).label, 'Fog');
      expect(WeatherCondition.fromWmo(53).label, 'Drizzle');
      expect(WeatherCondition.fromWmo(66).label, 'Freezing Rain');
      expect(WeatherCondition.fromWmo(63).label, 'Rain');
      expect(WeatherCondition.fromWmo(73).label, 'Snow');
      expect(WeatherCondition.fromWmo(81).label, 'Showers');
      expect(WeatherCondition.fromWmo(95).label, 'Thunderstorm');
    });
  });

  group('LocationWeatherService', () {
    late int calls;
    late DateTime now;
    late Uri lastUri;

    LocationWeatherService service({int status = 200, bool fail = false}) {
      calls = 0;
      return LocationWeatherService(
        clock: () => now,
        client: MockClient((req) async {
          calls++;
          lastUri = req.url;
          if (fail) throw http.ClientException('offline');
          return http.Response(jsonEncode(openMeteoFixture()), status);
        }),
      );
    }

    setUp(() => now = DateTime(2026, 12, 11, 14));

    test('requests current, hourly and daily in one call', () async {
      final s = service();
      expect(await s.fetch(45.36, -63.28), isNotNull);
      final q = lastUri.queryParameters;
      expect(lastUri.host, 'api.open-meteo.com');
      expect(q['forecast_days'], '10');
      expect(q['timezone'], 'auto');
      expect(q['current'], contains('apparent_temperature'));
      expect(q['current'], contains('is_day'));
      expect(q['hourly'], contains('snowfall'));
      expect(q['hourly'], contains('surface_pressure'));
      expect(q['daily'], contains('precipitation_sum'));
    });

    test('caches per ~2 km cell for 10 minutes', () async {
      final s = service();
      await s.fetch(45.360, -63.280);
      await s.fetch(45.365, -63.285); // same cell
      expect(calls, 1);
      expect(s.peek(45.361, -63.281), isNotNull);

      await s.fetch(45.50, -63.28); // different cell
      expect(calls, 2);

      now = now.add(const Duration(minutes: 9, seconds: 59));
      await s.fetch(45.36, -63.28);
      expect(calls, 2);

      now = now.add(const Duration(seconds: 1)); // 10 min → expired
      expect(s.peek(45.36, -63.28), isNull);
      await s.fetch(45.36, -63.28);
      expect(calls, 3);
    });

    test('dedupes concurrent requests for the same cell', () async {
      final s = service();
      await Future.wait([s.fetch(45.36, -63.28), s.fetch(45.36, -63.28)]);
      expect(calls, 1);
    });

    test('returns null when offline and does not cache failures', () async {
      final s = service(fail: true);
      expect(await s.fetch(45.36, -63.28), isNull);
      expect(await s.fetch(45.36, -63.28), isNull);
      expect(calls, 2);
    });

    test('returns null on HTTP errors', () async {
      final s = service(status: 500);
      expect(await s.fetch(45.36, -63.28), isNull);
    });

    test('cache key rounds to a 0.02° grid', () {
      expect(
        LocationWeatherService.cacheKey(45.361, -63.281),
        LocationWeatherService.cacheKey(45.369, -63.289),
      );
      expect(
        LocationWeatherService.cacheKey(45.36, -63.28),
        isNot(LocationWeatherService.cacheKey(45.40, -63.28)),
      );
    });
  });
}
