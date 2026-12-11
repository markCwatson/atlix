import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../ballistics/conversions.dart';
import 'sun_moon_calc.dart';

/// Overnight summary for a pin: low temperature, wind and precipitation.
class OvernightWeather {
  final DateTime windowStart; // UTC
  final DateTime windowEnd; // UTC
  final double lowF;
  final double maxWindMph;
  final double? maxGustMph;

  /// Meteorological "from" direction at the windiest hour, 0 = N.
  final double windDirectionDeg;
  final double precipInches;
  final int? maxPrecipProbability;

  const OvernightWeather({
    required this.windowStart,
    required this.windowEnd,
    required this.lowF,
    required this.maxWindMph,
    required this.windDirectionDeg,
    required this.precipInches,
    this.maxGustMph,
    this.maxPrecipProbability,
  });

  /// Summarises an Open-Meteo hourly response (`timezone=UTC`, metric units)
  /// over [start, end]. Returns null when no hour falls in the window.
  static OvernightWeather? fromOpenMeteoHourly(
    Map<String, dynamic> json,
    DateTime start,
    DateTime end,
  ) {
    final hourly = json['hourly'];
    if (hourly is! Map<String, dynamic>) return null;
    final times = (hourly['time'] as List?)?.cast<String>();
    final temps = hourly['temperature_2m'] as List?;
    final winds = hourly['wind_speed_10m'] as List?;
    final dirs = hourly['wind_direction_10m'] as List?;
    final gusts = hourly['wind_gusts_10m'] as List?;
    final precip = hourly['precipitation'] as List?;
    final prob = hourly['precipitation_probability'] as List?;
    if (times == null || temps == null || winds == null || dirs == null) {
      return null;
    }

    double? num0(List? l, int i) => (l != null && i < l.length && l[i] is num)
        ? (l[i] as num).toDouble()
        : null;

    double? lowC;
    double? maxWind;
    double windDir = 0;
    double? maxGust;
    var precipMm = 0.0;
    int? maxProb;
    final s = start.toUtc();
    final e = end.toUtc();
    for (var i = 0; i < times.length; i++) {
      // Open-Meteo UTC times have no zone suffix ("2026-12-11T23:00").
      final t = DateTime.tryParse('${times[i]}Z');
      if (t == null || t.isBefore(s) || t.isAfter(e)) continue;
      final temp = num0(temps, i);
      final wind = num0(winds, i);
      if (temp == null || wind == null) continue;
      if (lowC == null || temp < lowC) lowC = temp;
      if (maxWind == null || wind > maxWind) {
        maxWind = wind;
        windDir = num0(dirs, i) ?? 0;
      }
      final g = num0(gusts, i);
      if (g != null && (maxGust == null || g > maxGust)) maxGust = g;
      precipMm += num0(precip, i) ?? 0;
      final pr = num0(prob, i);
      if (pr != null && (maxProb == null || pr > maxProb)) maxProb = pr.round();
    }
    if (lowC == null || maxWind == null) return null;
    return OvernightWeather(
      windowStart: s,
      windowEnd: e,
      lowF: celsiusToFahrenheit(lowC),
      maxWindMph: kmhToMph(maxWind),
      windDirectionDeg: windDir,
      maxGustMph: maxGust == null ? null : kmhToMph(maxGust),
      precipInches: precipMm / 25.4,
      maxPrecipProbability: maxProb,
    );
  }

  /// "Tonight" at a place: from sunset to the next sunrise. Before today's
  /// sunrise it is the rest of the current night. Polar day/night fall back
  /// to 6 pm–8 am local solar time.
  static ({DateTime start, DateTime end}) windowFor(
    DateTime now,
    double lat,
    double lng,
  ) {
    final nowUtc = now.toUtc();
    // Calendar day at the place, by solar time.
    final solar = nowUtc.add(
      Duration(milliseconds: (lng / 15 * 3600000).round()),
    );
    final today = SunMoonCalc.sunTimes(solar, lat, lng);
    final tomorrow = SunMoonCalc.sunTimes(
      solar.add(const Duration(days: 1)),
      lat,
      lng,
    );
    final noon = today.solarNoon;
    final rise = today.sunrise;
    if (rise != null && nowUtc.isBefore(rise)) {
      return (start: nowUtc, end: rise);
    }
    final start = today.sunset ?? noon.add(const Duration(hours: 6));
    final end =
        tomorrow.sunrise ?? noon.add(const Duration(hours: 20)); // 8 am solar
    return (start: start.isAfter(nowUtc) ? start : nowUtc, end: end);
  }
}

/// Fetches the overnight forecast from Open-Meteo — the same free, keyless
/// endpoint and unit conversions [WeatherService] uses. Returns null when
/// offline or on any error so the UI can fall back gracefully.
class OvernightWeatherService {
  static const baseUrl = 'https://api.open-meteo.com/v1/forecast';
  final http.Client? _client;

  const OvernightWeatherService({http.Client? client}) : _client = client;

  Future<OvernightWeather?> fetch(
    double lat,
    double lng, {
    DateTime? now,
  }) async {
    try {
      final w = OvernightWeather.windowFor(now ?? DateTime.now(), lat, lng);
      final uri = Uri.parse(
        '$baseUrl?latitude=$lat&longitude=$lng'
        '&hourly=temperature_2m,wind_speed_10m,wind_direction_10m,'
        'wind_gusts_10m,precipitation,precipitation_probability'
        '&forecast_days=3&timezone=UTC',
      );
      final client = _client;
      final response = await (client != null ? client.get(uri) : http.get(uri))
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) return null;
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      return OvernightWeather.fromOpenMeteoHourly(json, w.start, w.end);
    } catch (e) {
      debugPrint('[OvernightWeather] fetch failed: $e');
      return null;
    }
  }
}
