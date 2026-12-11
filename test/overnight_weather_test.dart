import 'dart:convert';

import 'package:atlix/services/overnight_weather_service.dart';
import 'package:atlix/services/sun_moon_calc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> hourly(DateTime start, List<List<num?>> rows) => {
  'hourly': {
    'time': [
      for (var i = 0; i < rows.length; i++)
        start.add(Duration(hours: i)).toIso8601String().substring(0, 16),
    ],
    'temperature_2m': [for (final r in rows) r[0]],
    'wind_speed_10m': [for (final r in rows) r[1]],
    'wind_direction_10m': [for (final r in rows) r[2]],
    'wind_gusts_10m': [for (final r in rows) r[3]],
    'precipitation': [for (final r in rows) r[4]],
    'precipitation_probability': [for (final r in rows) r[5]],
  },
};

void main() {
  final t0 = DateTime.utc(2026, 12, 11, 20);
  final json = hourly(t0, [
    // temp °C, wind km/h, dir, gust, precip mm, prob %
    [5, 10, 180, 20, 0, 10], // 20:00 (outside window)
    [2, 16, 270, 30, 0.5, 40],
    [-3, 24, 315, 40, 1.0, 60],
    [-1, 8, 0, null, null, null],
    [-10, 50, 90, 80, 9, 100], // 00:00 (outside window)
  ]);

  test('summarises only hours inside the window', () {
    final w = OvernightWeather.fromOpenMeteoHourly(
      json,
      DateTime.utc(2026, 12, 11, 21),
      DateTime.utc(2026, 12, 11, 23),
    )!;
    expect(w.lowF, closeTo(26.6, 0.01)); // -3 °C
    expect(w.maxWindMph, closeTo(24 * 0.621371, 1e-6));
    expect(w.windDirectionDeg, 315);
    expect(w.maxGustMph, closeTo(40 * 0.621371, 1e-6));
    expect(w.precipInches, closeTo(1.5 / 25.4, 1e-9));
    expect(w.maxPrecipProbability, 60);
  });

  test('missing or malformed data returns null', () {
    expect(
      OvernightWeather.fromOpenMeteoHourly(
        json,
        DateTime.utc(2027),
        DateTime.utc(2027, 1, 2),
      ),
      isNull,
    );
    expect(OvernightWeather.fromOpenMeteoHourly({}, t0, t0), isNull);
    expect(
      OvernightWeather.fromOpenMeteoHourly(
        {
          'hourly': {'time': []},
        },
        t0,
        t0,
      ),
      isNull,
    );
  });

  group('window', () {
    test('afternoon: tonight runs sunset → next sunrise', () {
      // Halifax, 2026-12-11 16:00 UTC (noon local).
      final now = DateTime.utc(2026, 12, 11, 16);
      final w = OvernightWeather.windowFor(now, 44.65, -63.57);
      final today = SunMoonCalc.sunTimes(DateTime(2026, 12, 11), 44.65, -63.57);
      final tomorrow = SunMoonCalc.sunTimes(
        DateTime(2026, 12, 12),
        44.65,
        -63.57,
      );
      expect(w.start, today.sunset);
      expect(w.end, tomorrow.sunrise);
    });

    test('before dawn: the rest of the current night', () {
      final now = DateTime.utc(2026, 12, 11, 8); // 4 am local
      final w = OvernightWeather.windowFor(now, 44.65, -63.57);
      final today = SunMoonCalc.sunTimes(DateTime(2026, 12, 11), 44.65, -63.57);
      expect(w.start, now);
      expect(w.end, today.sunrise);
    });

    test('polar night falls back to a ~14 h evening window', () {
      final now = DateTime.utc(2026, 12, 21, 10);
      final w = OvernightWeather.windowFor(now, 78.22, 15.65); // Svalbard
      expect(w.end.isAfter(w.start), isTrue);
      expect(w.end.difference(w.start).inHours, inInclusiveRange(10, 15));
    });
  });

  group('service', () {
    test('parses a 200 response', () async {
      final now = DateTime.utc(2026, 12, 11, 16);
      final w = OvernightWeather.windowFor(now, 44.65, -63.57);
      final body = hourly(
        DateTime.utc(2026, 12, 11),
        List.generate(48, (i) => [i < 24 ? 0 : -5, 10, 200, 15, 0.1, 20]),
      );
      final client = MockClient((req) async {
        expect(req.url.host, 'api.open-meteo.com');
        expect(req.url.queryParameters['timezone'], 'UTC');
        return http.Response(jsonEncode(body), 200);
      });
      final r = await OvernightWeatherService(
        client: client,
      ).fetch(44.65, -63.57, now: now);
      expect(r, isNotNull);
      expect(r!.windowStart, w.start);
      expect(r.lowF, closeTo(23, 0.01));
    });

    test('offline / errors return null', () async {
      final failing = MockClient(
        (_) async => throw http.ClientException('offline'),
      );
      expect(
        await OvernightWeatherService(client: failing).fetch(1, 2),
        isNull,
      );
      final err = MockClient((_) async => http.Response('nope', 500));
      expect(await OvernightWeatherService(client: err).fetch(1, 2), isNull);
      final garbage = MockClient((_) async => http.Response('{not json', 200));
      expect(
        await OvernightWeatherService(client: garbage).fetch(1, 2),
        isNull,
      );
    });
  });
}
