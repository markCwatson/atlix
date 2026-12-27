import 'package:flutter/material.dart';

import '../ballistics/conversions.dart';

/// Millimetres → inches.
double mmToInches(double mm) => mm / 25.4;

/// Centimetres → inches (Open-Meteo reports snowfall in cm).
double cmToInches(double cm) => cm / 2.54;

/// Barometric pressure tendency over the last few hours.
enum PressureTrend {
  rising('Rising', Icons.trending_up),
  steady('Steady', Icons.trending_flat),
  falling('Falling', Icons.trending_down);

  final String label;
  final IconData icon;
  const PressureTrend(this.label, this.icon);

  /// Change (inHg) needed to count as rising/falling (~0.7 hPa).
  static const double thresholdInHg = 0.02;

  static PressureTrend fromChange(double deltaInHg) {
    if (deltaInHg >= thresholdInHg) return PressureTrend.rising;
    if (deltaInHg <= -thresholdInHg) return PressureTrend.falling;
    return PressureTrend.steady;
  }
}

/// WMO weather code → concise label + Material icon.
class WeatherCondition {
  final String label;
  final IconData icon;
  const WeatherCondition(this.label, this.icon);

  static WeatherCondition fromWmo(int code, {bool isDay = true}) {
    switch (code) {
      case 0:
        return WeatherCondition(
          'Clear',
          isDay ? Icons.wb_sunny : Icons.nightlight_round,
        );
      case 1:
      case 2:
        return WeatherCondition(
          'Partly Cloudy',
          isDay ? Icons.wb_cloudy : Icons.nights_stay,
        );
      case 3:
        return const WeatherCondition('Overcast', Icons.cloud);
      case 45:
      case 48:
        return const WeatherCondition('Fog', Icons.foggy);
      case 51:
      case 53:
      case 55:
        return const WeatherCondition('Drizzle', Icons.grain);
      case 56:
      case 57:
      case 66:
      case 67:
        return const WeatherCondition('Freezing Rain', Icons.ac_unit);
      case 61:
      case 63:
      case 65:
        return const WeatherCondition('Rain', Icons.water_drop);
      case 71:
      case 73:
      case 75:
      case 77:
        return const WeatherCondition('Snow', Icons.ac_unit);
      case 80:
      case 81:
      case 82:
        return const WeatherCondition('Showers', Icons.umbrella);
      case 85:
      case 86:
        return const WeatherCondition('Snow Showers', Icons.cloudy_snowing);
      case 95:
      case 96:
      case 99:
        return const WeatherCondition('Thunderstorm', Icons.thunderstorm);
      default:
        return const WeatherCondition('Cloudy', Icons.cloud_outlined);
    }
  }
}

/// Conditions right now at a location (imperial units).
class CurrentWeather {
  /// Wall-clock time at the location (no zone; see [LocationWeather]).
  final DateTime time;
  final double temperatureF;
  final double feelsLikeF;
  final int weatherCode;
  final bool isDay;
  final double precipitationIn;
  final double pressureInHg;
  final double windSpeedMph;

  /// Meteorological "from" direction, 0 = N.
  final double windDirectionDeg;

  const CurrentWeather({
    required this.time,
    required this.temperatureF,
    required this.feelsLikeF,
    required this.weatherCode,
    required this.isDay,
    required this.precipitationIn,
    required this.pressureInHg,
    required this.windSpeedMph,
    required this.windDirectionDeg,
  });

  Map<String, dynamic> toJson() => {
    'time': time.toIso8601String(),
    'temperatureF': temperatureF,
    'feelsLikeF': feelsLikeF,
    'weatherCode': weatherCode,
    'isDay': isDay,
    'precipitationIn': precipitationIn,
    'pressureInHg': pressureInHg,
    'windSpeedMph': windSpeedMph,
    'windDirectionDeg': windDirectionDeg,
  };

  /// Reads [toJson] output. Null when required fields are missing.
  static CurrentWeather? fromJson(Object? json) {
    if (json is! Map) return null;
    final time = DateTime.tryParse('${json['time']}');
    final temp = _num(json['temperatureF']);
    if (time == null || temp == null) return null;
    return CurrentWeather(
      time: time,
      temperatureF: temp,
      feelsLikeF: _num(json['feelsLikeF']) ?? temp,
      weatherCode: _num(json['weatherCode'])?.round() ?? 0,
      isDay: json['isDay'] != false,
      precipitationIn: _num(json['precipitationIn']) ?? 0,
      pressureInHg: _num(json['pressureInHg']) ?? 29.92,
      windSpeedMph: _num(json['windSpeedMph']) ?? 0,
      windDirectionDeg: _num(json['windDirectionDeg']) ?? 0,
    );
  }

  WeatherCondition get condition =>
      WeatherCondition.fromWmo(weatherCode, isDay: isDay);
}

/// One hourly forecast slot (imperial units).
class HourlyWeather {
  /// Wall-clock time at the location.
  final DateTime time;

  /// Local calendar date, `YYYY-MM-DD`.
  final String dateKey;
  final double temperatureF;
  final int weatherCode;
  final bool isDay;
  final double precipitationIn;
  final double rainIn;
  final double snowfallIn;
  final int? precipitationProbability;
  final double windSpeedMph;
  final double windDirectionDeg;
  final double? pressureInHg;
  final int? cloudCoverPercent;

  const HourlyWeather({
    required this.time,
    required this.dateKey,
    required this.temperatureF,
    required this.weatherCode,
    required this.isDay,
    required this.precipitationIn,
    required this.rainIn,
    required this.snowfallIn,
    required this.windSpeedMph,
    required this.windDirectionDeg,
    this.precipitationProbability,
    this.pressureInHg,
    this.cloudCoverPercent,
  });

  Map<String, dynamic> toJson() => {
    'time': time.toIso8601String(),
    'dateKey': dateKey,
    'temperatureF': temperatureF,
    'weatherCode': weatherCode,
    'isDay': isDay,
    'precipitationIn': precipitationIn,
    'rainIn': rainIn,
    'snowfallIn': snowfallIn,
    if (precipitationProbability != null)
      'precipitationProbability': precipitationProbability,
    'windSpeedMph': windSpeedMph,
    'windDirectionDeg': windDirectionDeg,
    if (pressureInHg != null) 'pressureInHg': pressureInHg,
    if (cloudCoverPercent != null) 'cloudCoverPercent': cloudCoverPercent,
  };

  /// Reads [toJson] output. Null when required fields are missing.
  static HourlyWeather? fromJson(Object? json) {
    if (json is! Map) return null;
    final time = DateTime.tryParse('${json['time']}');
    final temp = _num(json['temperatureF']);
    if (time == null || temp == null) return null;
    return HourlyWeather(
      time: time,
      dateKey: json['dateKey'] is String
          ? json['dateKey'] as String
          : LocationWeather.dateKeyOf(time),
      temperatureF: temp,
      weatherCode: _num(json['weatherCode'])?.round() ?? 0,
      isDay: json['isDay'] != false,
      precipitationIn: _num(json['precipitationIn']) ?? 0,
      rainIn: _num(json['rainIn']) ?? 0,
      snowfallIn: _num(json['snowfallIn']) ?? 0,
      precipitationProbability: _num(json['precipitationProbability'])?.round(),
      windSpeedMph: _num(json['windSpeedMph']) ?? 0,
      windDirectionDeg: _num(json['windDirectionDeg']) ?? 0,
      pressureInHg: _num(json['pressureInHg']),
      cloudCoverPercent: _num(json['cloudCoverPercent'])?.round(),
    );
  }

  WeatherCondition get condition =>
      WeatherCondition.fromWmo(weatherCode, isDay: isDay);

  /// True when snow dominates this hour's precipitation.
  bool get isSnow => snowfallIn > 0 && snowfallIn * 0.1 >= rainIn;
}

/// One day's summary (imperial units).
class DailyWeather {
  final String dateKey;
  final double highF;
  final double lowF;
  final int weatherCode;
  final double precipitationIn;

  const DailyWeather({
    required this.dateKey,
    required this.highF,
    required this.lowF,
    required this.weatherCode,
    required this.precipitationIn,
  });
}

extension DailyWeatherJson on DailyWeather {
  Map<String, dynamic> toJson() => {
    'dateKey': dateKey,
    'highF': highF,
    'lowF': lowF,
    'weatherCode': weatherCode,
    'precipitationIn': precipitationIn,
  };
}

DailyWeather? _dailyFromJson(Object? json) {
  if (json is! Map) return null;
  final key = json['dateKey'];
  final hi = _num(json['highF']);
  final lo = _num(json['lowF']);
  if (key is! String || hi == null || lo == null) return null;
  return DailyWeather(
    dateKey: key,
    highF: hi,
    lowF: lo,
    weatherCode: _num(json['weatherCode'])?.round() ?? 0,
    precipitationIn: _num(json['precipitationIn']) ?? 0,
  );
}

double? _num(Object? v) => v is num ? v.toDouble() : null;

/// Current conditions + hourly/daily forecast for one spot, parsed from an
/// Open-Meteo `/v1/forecast` response requested with `timezone=auto` and
/// metric units (°C, km/h, mm, cm, hPa).
///
/// All times are the location's wall clock (Open-Meteo returns them without
/// a zone); [utcOffsetSeconds] maps them back to UTC when needed.
class LocationWeather {
  final double latitude;
  final double longitude;
  final int utcOffsetSeconds;
  final CurrentWeather current;
  final List<HourlyWeather> hourly;
  final List<DailyWeather> daily;
  final PressureTrend pressureTrend;

  const LocationWeather({
    required this.latitude,
    required this.longitude,
    required this.utcOffsetSeconds,
    required this.current,
    required this.hourly,
    required this.daily,
    required this.pressureTrend,
  });

  /// Serializes the whole snapshot (saved weather profiles, backups).
  Map<String, dynamic> toJson() => {
    'latitude': latitude,
    'longitude': longitude,
    'utcOffsetSeconds': utcOffsetSeconds,
    'current': current.toJson(),
    'hourly': [for (final h in hourly) h.toJson()],
    'daily': [for (final d in daily) d.toJson()],
    'pressureTrend': pressureTrend.name,
  };

  /// Reads [toJson] output. Null when the snapshot can't be read.
  static LocationWeather? fromJson(Object? json) {
    if (json is! Map) return null;
    final current = CurrentWeather.fromJson(json['current']);
    if (current == null) return null;
    final hourly = <HourlyWeather>[];
    final hr = json['hourly'];
    if (hr is List) {
      for (final h in hr) {
        final parsed = HourlyWeather.fromJson(h);
        if (parsed != null) hourly.add(parsed);
      }
    }
    final daily = <DailyWeather>[];
    final dl = json['daily'];
    if (dl is List) {
      for (final d in dl) {
        final parsed = _dailyFromJson(d);
        if (parsed != null) daily.add(parsed);
      }
    }
    PressureTrend? trend;
    for (final t in PressureTrend.values) {
      if (t.name == json['pressureTrend']) trend = t;
    }
    return LocationWeather(
      latitude: _num(json['latitude']) ?? 0,
      longitude: _num(json['longitude']) ?? 0,
      utcOffsetSeconds: _num(json['utcOffsetSeconds'])?.round() ?? 0,
      current: current,
      hourly: hourly,
      daily: daily,
      pressureTrend: trend ?? pressureTrendOf(hourly, current.time),
    );
  }

  /// Local calendar date of [current], `YYYY-MM-DD`.
  String get todayKey => dateKeyOf(current.time);

  /// Distinct local dates in forecast order (Today first).
  List<String> get dayKeys {
    final keys = <String>[];
    for (final h in hourly) {
      if (keys.isEmpty || keys.last != h.dateKey) {
        if (!keys.contains(h.dateKey)) keys.add(h.dateKey);
      }
    }
    // Drop days before today (shouldn't happen, but be safe).
    final today = todayKey;
    return keys.where((k) => k.compareTo(today) >= 0).toList();
  }

  /// Hourly points grouped by local calendar date.
  Map<String, List<HourlyWeather>> get hourlyByDay {
    final map = <String, List<HourlyWeather>>{};
    for (final h in hourly) {
      (map[h.dateKey] ??= []).add(h);
    }
    return map;
  }

  /// Hours for [dateKey]. For today, starts at the current hour.
  List<HourlyWeather> hoursFor(String dateKey) {
    final hours = hourlyByDay[dateKey] ?? const <HourlyWeather>[];
    if (dateKey != todayKey) return hours;
    final hourStart = DateTime(
      current.time.year,
      current.time.month,
      current.time.day,
      current.time.hour,
    );
    return hours.where((h) => !h.time.isBefore(hourStart)).toList();
  }

  DailyWeather? dailyFor(String dateKey) {
    for (final d in daily) {
      if (d.dateKey == dateKey) return d;
    }
    return null;
  }

  DailyWeather? get today => dailyFor(todayKey);

  static String dateKeyOf(DateTime t) =>
      '${t.year.toString().padLeft(4, '0')}-'
      '${t.month.toString().padLeft(2, '0')}-'
      '${t.day.toString().padLeft(2, '0')}';

  /// Parses an Open-Meteo wall-clock string ("2026-12-11T14:00") without
  /// applying any device time zone.
  static DateTime? _parseWall(Object? s) {
    if (s is! String) return null;
    final t = DateTime.tryParse('${s.length == 10 ? '${s}T00:00' : s}Z');
    if (t == null) return null;
    return DateTime(t.year, t.month, t.day, t.hour, t.minute);
  }

  /// Returns null when the payload is missing required fields.
  static LocationWeather? fromOpenMeteo(Map<String, dynamic> json) {
    final cur = json['current'];
    final hr = json['hourly'];
    if (cur is! Map<String, dynamic> || hr is! Map<String, dynamic>) {
      return null;
    }

    double? d(Object? v) => v is num ? v.toDouble() : null;
    double? at(Object? list, int i) =>
        list is List && i < list.length ? d(list[i]) : null;

    final curTime = _parseWall(cur['time']);
    final curTemp = d(cur['temperature_2m']);
    if (curTime == null || curTemp == null) return null;

    final current = CurrentWeather(
      time: curTime,
      temperatureF: celsiusToFahrenheit(curTemp),
      feelsLikeF: celsiusToFahrenheit(
        d(cur['apparent_temperature']) ?? curTemp,
      ),
      weatherCode: d(cur['weather_code'])?.round() ?? 0,
      isDay: (d(cur['is_day']) ?? 1) >= 1,
      precipitationIn: mmToInches(d(cur['precipitation']) ?? 0),
      pressureInHg: hpaToInHg(d(cur['surface_pressure']) ?? 1013.25),
      windSpeedMph: kmhToMph(d(cur['wind_speed_10m']) ?? 0),
      windDirectionDeg: d(cur['wind_direction_10m']) ?? 0,
    );

    final times = hr['time'];
    final hourly = <HourlyWeather>[];
    if (times is List) {
      for (var i = 0; i < times.length; i++) {
        final t = _parseWall(times[i]);
        final temp = at(hr['temperature_2m'], i);
        if (t == null || temp == null) continue;
        final pressure = at(hr['surface_pressure'], i);
        hourly.add(
          HourlyWeather(
            time: t,
            dateKey: dateKeyOf(t),
            temperatureF: celsiusToFahrenheit(temp),
            weatherCode: at(hr['weather_code'], i)?.round() ?? 0,
            isDay: (at(hr['is_day'], i) ?? 1) >= 1,
            precipitationIn: mmToInches(at(hr['precipitation'], i) ?? 0),
            rainIn: mmToInches(at(hr['rain'], i) ?? 0),
            snowfallIn: cmToInches(at(hr['snowfall'], i) ?? 0),
            precipitationProbability: at(
              hr['precipitation_probability'],
              i,
            )?.round(),
            windSpeedMph: kmhToMph(at(hr['wind_speed_10m'], i) ?? 0),
            windDirectionDeg: at(hr['wind_direction_10m'], i) ?? 0,
            pressureInHg: pressure == null ? null : hpaToInHg(pressure),
            cloudCoverPercent: at(hr['cloud_cover'], i)?.round(),
          ),
        );
      }
    }

    final daily = <DailyWeather>[];
    final dl = json['daily'];
    if (dl is Map<String, dynamic> && dl['time'] is List) {
      final dt = dl['time'] as List;
      for (var i = 0; i < dt.length; i++) {
        final day = _parseWall(dt[i]);
        final hi = at(dl['temperature_2m_max'], i);
        final lo = at(dl['temperature_2m_min'], i);
        if (day == null || hi == null || lo == null) continue;
        daily.add(
          DailyWeather(
            dateKey: dateKeyOf(day),
            highF: celsiusToFahrenheit(hi),
            lowF: celsiusToFahrenheit(lo),
            weatherCode: at(dl['weather_code'], i)?.round() ?? 0,
            precipitationIn: mmToInches(at(dl['precipitation_sum'], i) ?? 0),
          ),
        );
      }
    }

    return LocationWeather(
      latitude: d(json['latitude']) ?? 0,
      longitude: d(json['longitude']) ?? 0,
      utcOffsetSeconds: d(json['utc_offset_seconds'])?.round() ?? 0,
      current: current,
      hourly: hourly,
      daily: daily,
      pressureTrend: pressureTrendOf(hourly, curTime),
    );
  }

  /// Pressure tendency: the current hour vs 3 hours earlier. Early in the
  /// forecast (no history yet) it compares against 3 hours ahead instead.
  static PressureTrend pressureTrendOf(
    List<HourlyWeather> hourly,
    DateTime now, {
    int hours = 3,
  }) {
    final hourStart = DateTime(now.year, now.month, now.day, now.hour);
    final idx = hourly.indexWhere((h) => h.time == hourStart);
    if (idx < 0) return PressureTrend.steady;
    final cur = hourly[idx].pressureInHg;
    if (cur == null) return PressureTrend.steady;
    if (idx >= hours) {
      final past = hourly[idx - hours].pressureInHg;
      if (past == null) return PressureTrend.steady;
      return PressureTrend.fromChange(cur - past);
    }
    if (idx + hours < hourly.length) {
      final next = hourly[idx + hours].pressureInHg;
      if (next == null) return PressureTrend.steady;
      return PressureTrend.fromChange(next - cur);
    }
    return PressureTrend.steady;
  }
}
