import 'dart:math' as math;

import '../models/location_weather.dart';
import 'sky/astronomy_engine.dart';
import 'sun_moon_calc.dart';

/// Qualitative rating bucket for a 0-100 hunt movement score.
enum HuntRating {
  poor('Poor'),
  fair('Fair'),
  good('Good'),
  great('Great'),
  prime('Prime');

  final String label;
  const HuntRating(this.label);

  static HuntRating fromScore(int score) {
    if (score >= 85) return HuntRating.prime;
    if (score >= 72) return HuntRating.great;
    if (score >= 58) return HuntRating.good;
    if (score >= 42) return HuntRating.fair;
    return HuntRating.poor;
  }
}

/// Time-of-day hunting window.
enum HuntPeriod {
  morning('Morning'),
  midday('Midday'),
  evening('Evening');

  final String label;
  const HuntPeriod(this.label);
}

/// One transparent component of the hunt forecast score.
class HuntFactor {
  final String id;
  final String name;
  final int points;
  final int maxPoints;
  final String reading;
  final String explanation;

  const HuntFactor({
    required this.id,
    required this.name,
    required this.points,
    required this.maxPoints,
    required this.reading,
    required this.explanation,
  });

  double get fraction =>
      maxPoints <= 0 ? 0 : (points / maxPoints).clamp(0.0, 1.0);
}

/// Moon summary for a single forecast day.
class MoonDaySummary {
  final MoonPhase phase;
  final double illumination;
  final DateTime? moonrise;
  final DateTime? moonset;
  final DateTime? moonTransit;

  const MoonDaySummary({
    required this.phase,
    required this.illumination,
    this.moonrise,
    this.moonset,
    this.moonTransit,
  });

  int get illuminationPercent => (illumination * 100).round().clamp(0, 100);
}

/// Score and factor breakdown for one part of the day (Morning / Midday / Evening).
class HuntPeriodForecast {
  final HuntPeriod period;
  final int score;
  final HuntRating rating;
  final String windowLabel;
  final List<HuntFactor> factors;
  final double? avgTempF;
  final double? avgWindMph;
  final double? avgPressureInHg;

  const HuntPeriodForecast({
    required this.period,
    required this.score,
    required this.rating,
    required this.windowLabel,
    required this.factors,
    this.avgTempF,
    this.avgWindMph,
    this.avgPressureInHg,
  });
}

/// Full deer-movement / hunt forecast for one calendar day.
class HuntForecastDay {
  final String dateKey;
  final int overallScore;
  final HuntRating rating;
  final HuntPeriodForecast morning;
  final HuntPeriodForecast midday;
  final HuntPeriodForecast evening;
  final HuntPeriod bestPeriod;
  final SunTimes sunTimes;
  final MoonDaySummary moon;

  const HuntForecastDay({
    required this.dateKey,
    required this.overallScore,
    required this.rating,
    required this.morning,
    required this.midday,
    required this.evening,
    required this.bestPeriod,
    required this.sunTimes,
    required this.moon,
  });

  HuntPeriodForecast forecastFor(HuntPeriod period) => switch (period) {
    HuntPeriod.morning => morning,
    HuntPeriod.midday => midday,
    HuntPeriod.evening => evening,
  };
}

/// Transparent, rule-of-thumb deer-movement / hunt forecast calculator.
///
/// Reuses [LocationWeather] (already fetched from Open-Meteo), [SunMoonCalc],
/// and [AstronomyEngine] with no extra network calls.
///
/// Scoring weights per period (sum = 100):
/// - Barometric pressure & trend: 28 pts
/// - Temperature drop / front:    24 pts
/// - Wind speed & precipitation:  20 pts
/// - Moon phase & rise/set:       16 pts
/// - Daylight / twilight window:  12 pts
class HuntForecastService {
  HuntForecastService._();

  static const String disclaimer =
      'Rule-of-thumb index built from barometric pressure, temperature shifts, '
      'wind, moon phase/rise/set, and daylight. Weather and moon patterns can '
      'influence movement, but local food, hunting pressure, and rut timing '
      'matter most — not a scientific prediction.';

  /// Computes a [HuntForecastDay] for [dateKey] ('YYYY-MM-DD') from [weather].
  /// Returns null when [weather] has no hourly entries for [dateKey].
  static HuntForecastDay? forDay({
    required LocationWeather weather,
    required String dateKey,
    required double latitude,
    required double longitude,
  }) {
    final dayHours = weather.hoursFor(dateKey);
    if (dayHours.isEmpty) return null;

    final dayDate = _parseDateKey(dateKey) ?? dayHours.first.time;
    final offset = Duration(seconds: weather.utcOffsetSeconds);
    // Sun/moon calculations take an instant; use the location's local noon
    // (wall clock noon minus its UTC offset), not the device's noon.
    final localNoonUtc = DateTime.utc(
      dayDate.year,
      dayDate.month,
      dayDate.day,
      12,
    ).subtract(offset);
    final sun = SunMoonCalc.sunTimes(localNoonUtc, latitude, longitude);
    final moonInfo = SunMoonCalc.moon(localNoonUtc);

    final dayStartUtc = DateTime.utc(
      dayDate.year,
      dayDate.month,
      dayDate.day,
    ).subtract(offset);
    final moonRts = AstronomyEngine.riseTransitSet(
      body: CelestialBody.moon,
      windowStartUtc: dayStartUtc,
      latDeg: latitude,
      lonDeg: longitude,
    );
    DateTime? toWallClock(DateTime? utc) {
      if (utc == null) return null;
      final shifted = utc.toUtc().add(offset);
      return DateTime(
        shifted.year,
        shifted.month,
        shifted.day,
        shifted.hour,
        shifted.minute,
        shifted.second,
      );
    }
    final moonSummary = MoonDaySummary(
      phase: moonInfo.phase,
      illumination: moonInfo.illumination,
      moonrise: toWallClock(moonRts.rise),
      moonset: toWallClock(moonRts.set),
      moonTransit: toWallClock(moonRts.transit),
    );

    final byHour = <int, HourlyWeather>{
      for (final h in weather.hourly) _hourKey(h.time): h,
    };

    // Sun times are UTC instants; convert to the location's wall clock so
    // the windows line up with the forecast hours (also wall clock).
    final sunriseHr = toWallClock(sun.sunrise)?.hour ?? 6;
    final sunsetHr = toWallClock(sun.sunset)?.hour ?? 18;

    final morningStart = (sunriseHr - 1).clamp(4, 9);
    final morningEnd = (sunriseHr + 3).clamp(morningStart + 2, 11);
    final eveningStart = (sunsetHr - 3).clamp(13, 18);
    final eveningEnd = (sunsetHr + 1).clamp(eveningStart + 2, 22);
    final middayStart = morningEnd + 1;
    final middayEnd = math.max(middayStart, eveningStart - 1);

    final morning = _scorePeriod(
      period: HuntPeriod.morning,
      dayHours: dayHours,
      allByHour: byHour,
      startHour: morningStart,
      endHour: morningEnd,
      sun: sun,
      moon: moonSummary,
      fallbackPressureInHg: weather.current.pressureInHg,
      fallbackPressureTrend: weather.pressureTrend,
      utcOffsetSeconds: weather.utcOffsetSeconds,
    );

    final midday = _scorePeriod(
      period: HuntPeriod.midday,
      dayHours: dayHours,
      allByHour: byHour,
      startHour: middayStart,
      endHour: middayEnd,
      sun: sun,
      moon: moonSummary,
      fallbackPressureInHg: weather.current.pressureInHg,
      fallbackPressureTrend: weather.pressureTrend,
      utcOffsetSeconds: weather.utcOffsetSeconds,
    );

    final evening = _scorePeriod(
      period: HuntPeriod.evening,
      dayHours: dayHours,
      allByHour: byHour,
      startHour: eveningStart,
      endHour: eveningEnd,
      sun: sun,
      moon: moonSummary,
      fallbackPressureInHg: weather.current.pressureInHg,
      fallbackPressureTrend: weather.pressureTrend,
      utcOffsetSeconds: weather.utcOffsetSeconds,
    );

    final periods = [morning, midday, evening];
    periods.sort((a, b) => b.score.compareTo(a.score));
    final best = periods.first.period;

    // Daily overall score weights the two prime hunting windows most heavily
    // (50% best prime window, 35% second prime window, 15% midday).
    final primeHigh = math.max(morning.score, evening.score);
    final primeLow = math.min(morning.score, evening.score);
    final overall = (primeHigh * 0.50 + primeLow * 0.35 + midday.score * 0.15)
        .round()
        .clamp(0, 100);

    return HuntForecastDay(
      dateKey: dateKey,
      overallScore: overall,
      rating: HuntRating.fromScore(overall),
      morning: morning,
      midday: midday,
      evening: evening,
      bestPeriod: best,
      sunTimes: sun,
      moon: moonSummary,
    );
  }

  /// Picks the most relevant period for [now] ('Morning', 'Midday', or 'Evening').
  static HuntPeriod activePeriodFor(DateTime now) {
    if (now.hour < 11) return HuntPeriod.morning;
    if (now.hour < 15) return HuntPeriod.midday;
    return HuntPeriod.evening;
  }

  static HuntPeriodForecast _scorePeriod({
    required HuntPeriod period,
    required List<HourlyWeather> dayHours,
    required Map<int, HourlyWeather> allByHour,
    required int startHour,
    required int endHour,
    required SunTimes sun,
    required MoonDaySummary moon,
    required double fallbackPressureInHg,
    required PressureTrend fallbackPressureTrend,
    required int utcOffsetSeconds,
  }) {
    final slice = [
      for (final h in dayHours)
        if (h.time.hour >= startHour && h.time.hour <= endHour) h,
    ];
    final active = slice.isNotEmpty ? slice : dayHours;

    final avgTemp = _mean([for (final h in active) h.temperatureF]);
    final avgWind = _mean([for (final h in active) h.windSpeedMph]);
    final maxPrecip = active.fold<double>(
      0,
      (acc, h) => math.max(acc, h.precipitationIn),
    );
    final pressures = [
      for (final h in active)
        if (h.pressureInHg != null) h.pressureInHg!,
    ];
    final avgPressure = pressures.isNotEmpty
        ? _mean(pressures)
        : fallbackPressureInHg;

    final pressureFactor = _scorePressure(
      active: active,
      allByHour: allByHour,
      avgPressure: avgPressure,
      fallbackTrend: fallbackPressureTrend,
    );

    final tempFactor = _scoreTemperature(
      active: active,
      allByHour: allByHour,
      avgTempF: avgTemp,
    );

    final windFactor = _scoreWind(avgWindMph: avgWind, maxPrecipIn: maxPrecip);

    final moonFactor = _scoreMoon(
      period: period,
      startHour: startHour,
      endHour: endHour,
      moon: moon,
    );

    final daylightFactor = _scoreDaylight(
      period: period,
      sun: sun,
      utcOffsetSeconds: utcOffsetSeconds,
    );

    final factors = [
      pressureFactor,
      tempFactor,
      windFactor,
      moonFactor,
      daylightFactor,
    ];
    final total = factors
        .fold<int>(0, (sum, f) => sum + f.points)
        .clamp(0, 100);

    return HuntPeriodForecast(
      period: period,
      score: total,
      rating: HuntRating.fromScore(total),
      windowLabel: '${_formatHour(startHour)}–${_formatHour(endHour)}',
      factors: factors,
      avgTempF: avgTemp,
      avgWindMph: avgWind,
      avgPressureInHg: avgPressure,
    );
  }

  static HuntFactor _scorePressure({
    required List<HourlyWeather> active,
    required Map<int, HourlyWeather> allByHour,
    required double avgPressure,
    required PressureTrend fallbackTrend,
  }) {
    const maxPts = 28;
    final deltas = <double>[];
    for (final h in active) {
      final p = h.pressureInHg;
      if (p == null) continue;
      final prev =
          allByHour[_hourKey(h.time) - 6] ?? allByHour[_hourKey(h.time) - 3];
      if (prev?.pressureInHg != null) {
        deltas.add(p - prev!.pressureInHg!);
      }
    }

    final double? delta = deltas.isNotEmpty ? _mean(deltas) : null;
    int pts;
    String reading;
    String explanation;

    if (delta != null) {
      final sign = delta >= 0 ? '+' : '';
      final deltaStr = '$sign${delta.toStringAsFixed(2)} inHg';
      final pStr = '${avgPressure.toStringAsFixed(2)} inHg';
      if (delta >= 0.04) {
        pts = avgPressure >= 30.05 ? 28 : 25;
        reading = 'Rising ($deltaStr) · $pStr';
        explanation =
            'Post-front rising barometer often coincides with strong deer movement.';
      } else if (delta >= 0.02) {
        pts = avgPressure >= 30.05 ? 23 : 20;
        reading = 'Rising ($deltaStr) · $pStr';
        explanation = 'Gently rising pressure is generally favorable.';
      } else if (delta <= -0.05) {
        pts = 21;
        reading = 'Falling fast ($deltaStr) · $pStr';
        explanation =
            'Sharp pre-front drop can trigger active feeding ahead of weather.';
      } else if (delta <= -0.02) {
        pts = 16;
        reading = 'Falling ($deltaStr) · $pStr';
        explanation = 'Gradually falling pressure gives moderate activity.';
      } else {
        if (avgPressure >= 30.15) {
          pts = 22;
          reading = 'Steady high · $pStr';
          explanation = 'High, stable barometer supports reliable movement.';
        } else if (avgPressure >= 29.90) {
          pts = 15;
          reading = 'Steady · $pStr';
          explanation = 'Neutral, steady barometer — average influence.';
        } else {
          pts = 9;
          reading = 'Low & flat · $pStr';
          explanation = 'Low, flat pressure tends to dampen daytime movement.';
        }
      }
    } else {
      final pStr = '${avgPressure.toStringAsFixed(2)} inHg';
      pts = switch (fallbackTrend) {
        PressureTrend.rising => 22,
        PressureTrend.falling => 17,
        PressureTrend.steady => avgPressure >= 30.10 ? 20 : 14,
      };
      reading = '${fallbackTrend.label} · $pStr';
      explanation =
          'Using current barometer trend (6-hour history unavailable for this window).';
    }

    return HuntFactor(
      id: 'pressure',
      name: 'Barometric Pressure',
      points: pts.clamp(0, maxPts),
      maxPoints: maxPts,
      reading: reading,
      explanation: explanation,
    );
  }

  static HuntFactor _scoreTemperature({
    required List<HourlyWeather> active,
    required Map<int, HourlyWeather> allByHour,
    required double avgTempF,
  }) {
    const maxPts = 24;
    final deltas = <double>[];
    for (final h in active) {
      final prevDay = allByHour[_hourKey(h.time) - 24];
      if (prevDay != null) {
        deltas.add(h.temperatureF - prevDay.temperatureF);
      }
    }

    final double? delta24 = deltas.isNotEmpty ? _mean(deltas) : null;
    int pts;
    String reading;
    String explanation;
    final tempStr = '${avgTempF.round()}°F';

    if (delta24 != null) {
      final dRounded = delta24.round();
      final sign = dRounded >= 0 ? '+' : '';
      if (delta24 <= -10) {
        pts = 24;
        reading = '$tempStr ($dRounded°F / 24h)';
        explanation =
            'Strong cold front drop (${delta24.abs().round()}°F cooler) often spikes movement.';
      } else if (delta24 <= -5) {
        pts = 19;
        reading = '$tempStr ($dRounded°F / 24h)';
        explanation = 'Noticeable cooling trend encourages deer onto their feet.';
      } else if (delta24 <= -2) {
        pts = 15;
        reading = '$tempStr ($dRounded°F / 24h)';
        explanation = 'Slight cool-down is mildly positive.';
      } else if (delta24 >= 8) {
        pts = 6;
        reading = '$tempStr ($sign$dRounded°F / 24h)';
        explanation = 'Sharp warm-up often slows daytime activity until dark.';
      } else {
        pts = _seasonalTempScore(avgTempF);
        reading = '$tempStr ($sign$dRounded°F / 24h)';
        explanation = avgTempF <= 48 && avgTempF >= 20
            ? 'Steady, crisp temperatures are comfortable for moving deer.'
            : avgTempF > 70
            ? 'Warm temperatures tend to limit daylight travel.'
            : 'Steady temperatures — neutral front effect.';
      }
    } else {
      pts = _seasonalTempScore(avgTempF);
      reading = '$tempStr (no prior-day baseline)';
      explanation = avgTempF <= 48 && avgTempF >= 20
          ? 'Crisp temperatures favor movement; no 24h delta yet.'
          : avgTempF > 70
          ? 'Warm temperatures tend to push movement into darkness.'
          : 'Moderate temperatures; no 24h front comparison available.';
    }

    return HuntFactor(
      id: 'temperature',
      name: 'Temperature & Fronts',
      points: pts.clamp(0, maxPts),
      maxPoints: maxPts,
      reading: reading,
      explanation: explanation,
    );
  }

  static int _seasonalTempScore(double tempF) {
    if (tempF >= 22 && tempF <= 46) return 15;
    if (tempF > 46 && tempF <= 60) return 12;
    if (tempF < 22 && tempF >= 10) return 11;
    if (tempF > 60 && tempF <= 72) return 8;
    return 5;
  }

  static HuntFactor _scoreWind({
    required double avgWindMph,
    required double maxPrecipIn,
  }) {
    const maxPts = 20;
    int pts;
    String explanation;

    if (avgWindMph >= 3 && avgWindMph <= 10) {
      pts = 20;
      explanation =
          'Light, steady breeze keeps scent predictable without making game nervous.';
    } else if (avgWindMph < 3) {
      pts = 14;
      explanation =
          'Very calm air — good for movement, but scent can swirl unpredictably.';
    } else if (avgWindMph <= 15) {
      pts = 15;
      explanation = 'Moderate wind is very huntable with good stand setup.';
    } else if (avgWindMph <= 22) {
      pts = 9;
      explanation = 'Gusty wind makes deer more cautious in open woods.';
    } else {
      pts = 4;
      explanation = 'High wind often keeps deer bedded in thick cover.';
    }

    String reading = '${avgWindMph.round()} mph';
    if (maxPrecipIn >= 0.15) {
      pts = math.max(0, pts - 4);
      reading = '$reading · Heavy precip';
      explanation =
          'Heavy rain or snow reduces visibility and often pauses travel.';
    } else if (maxPrecipIn > 0.01) {
      reading = '$reading · Light precip';
    }

    return HuntFactor(
      id: 'wind',
      name: 'Wind & Precipitation',
      points: pts.clamp(0, maxPts),
      maxPoints: maxPts,
      reading: reading,
      explanation: explanation,
    );
  }

  static HuntFactor _scoreMoon({
    required HuntPeriod period,
    required int startHour,
    required int endHour,
    required MoonDaySummary moon,
  }) {
    const maxPts = 16;
    final illum = moon.illumination;
    int basePts;
    if (illum <= 0.20) {
      basePts = 10;
    } else if (illum <= 0.45) {
      basePts = 8;
    } else if (illum <= 0.75) {
      basePts = 6;
    } else {
      basePts = 4;
    }

    final events = <(String, DateTime?)>[
      ('moonrise', moon.moonrise),
      ('moonset', moon.moonset),
      ('overhead', moon.moonTransit),
    ];
    final aligned = <String>[];
    for (final (label, time) in events) {
      if (time == null) continue;
      final h = time.hour + time.minute / 60.0;
      if (h >= startHour - 1.0 && h <= endHour + 1.0) {
        aligned.add(label);
      }
    }
    final bonus = aligned.isEmpty ? 0 : (aligned.length >= 2 ? 6 : 4);
    final pts = (basePts + bonus).clamp(0, maxPts);

    final reading = '${moon.phase.label} (${moon.illuminationPercent}%)';
    final explanation = aligned.isNotEmpty
        ? 'Moon ${aligned.join(' & ')} overlaps the ${period.label.toLowerCase()} window.'
        : illum <= 0.25
        ? 'Dark moon nights often push more feeding into daylight hours.'
        : illum >= 0.80
        ? 'Bright moon nights can shift some feeding after dark.'
        : 'Moderate moon illumination with no major transit overlap in this window.';

    return HuntFactor(
      id: 'moon',
      name: 'Moon Phase & Transit',
      points: pts,
      maxPoints: maxPts,
      reading: reading,
      explanation: explanation,
    );
  }

  static HuntFactor _scoreDaylight({
    required HuntPeriod period,
    required SunTimes sun,
    required int utcOffsetSeconds,
  }) {
    DateTime wall(DateTime utc) =>
        utc.toUtc().add(Duration(seconds: utcOffsetSeconds));
    const maxPts = 12;
    return switch (period) {
      HuntPeriod.morning => HuntFactor(
        id: 'daylight',
        name: 'Daylight Window',
        points: 11,
        maxPoints: maxPts,
        reading: sun.sunrise != null
            ? 'Sunrise ${_formatTime(wall(sun.sunrise!))}'
            : 'Dawn window',
        explanation:
            'First light around sunrise is a primary natural deer movement window.',
      ),
      HuntPeriod.evening => HuntFactor(
        id: 'daylight',
        name: 'Daylight Window',
        points: 12,
        maxPoints: maxPts,
        reading: sun.sunset != null
            ? 'Sunset ${_formatTime(wall(sun.sunset!))}'
            : 'Dusk window',
        explanation:
            'Last light leading into sunset is consistently the peak feeding window.',
      ),
      HuntPeriod.midday => const HuntFactor(
        id: 'daylight',
        name: 'Daylight Window',
        points: 5,
        maxPoints: maxPts,
        reading: 'Midday lull',
        explanation:
            'Deer typically bed during midday unless fronts, cold, or rut activity push them.',
      ),
    };
  }

  static int _hourKey(DateTime t) =>
      DateTime.utc(t.year, t.month, t.day, t.hour).millisecondsSinceEpoch ~/
      3600000;

  static DateTime? _parseDateKey(String dateKey) {
    final parts = dateKey.split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    return DateTime(y, m, d);
  }

  static double _mean(List<double> values) =>
      values.isEmpty ? 0 : values.reduce((a, b) => a + b) / values.length;

  static String _formatHour(int hour) {
    final h = hour % 24;
    if (h == 0) return '12 AM';
    if (h < 12) return '$h AM';
    if (h == 12) return '12 PM';
    return '${h - 12} PM';
  }

  static String _formatTime(DateTime t) {
    final h12 = t.hour == 0 ? 12 : (t.hour > 12 ? t.hour - 12 : t.hour);
    final mm = t.minute.toString().padLeft(2, '0');
    final suffix = t.hour < 12 ? 'AM' : 'PM';
    return '$h12:$mm $suffix';
  }
}
