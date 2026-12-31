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
  final HuntSpecies species;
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
    this.species = HuntSpecies.deer,
    required this.sunTimes,
    required this.moon,
  });

  HuntPeriodForecast forecastFor(HuntPeriod period) => switch (period) {
    HuntPeriod.morning => morning,
    HuntPeriod.midday => midday,
    HuntPeriod.evening => evening,
  };
}

/// Which animal the hunt forecast is scored for.
enum HuntSpecies {
  deer('Deer'),
  coyote('Coyote');

  final String label;
  const HuntSpecies(this.label);

  /// Coyote stands are scored for coyotes; tree stands, ladder stands,
  /// blinds and prepped trees are scored for deer.
  static HuntSpecies forStandType(String type) =>
      type == 'coyote_stand' ? HuntSpecies.coyote : HuntSpecies.deer;
}

/// Per-factor maximum points for one species (each set sums to 100).
class HuntWeights {
  final int daylight;
  final int season;
  final int temperature;
  final int wind;
  final int pressure;
  final int moon;
  const HuntWeights({
    required this.daylight,
    required this.season,
    required this.temperature,
    required this.wind,
    required this.pressure,
    required this.moon,
  });
  int get total => daylight + season + temperature + wind + pressure + moon;
}

/// Transparent, rule-of-thumb deer-movement / hunt forecast calculator.
///
/// Reuses [LocationWeather] (already fetched from Open-Meteo), [SunMoonCalc],
/// and [AstronomyEngine] with no extra network calls.
///
/// Research-based weights per period (each species sums to 100).
///
/// Deer (see docs/weather.md, "What the hunt forecast is based on"):
/// - Daylight / crepuscular window: 40 (strongest, most consistent finding;
///   Webb et al. 2010, Int. J. Ecology doi:10.1155/2010/459610)
/// - Season / rut:                  18 (buck movement rises in the rut;
///   Webb et al. 2010 found male daily movement ~20% higher in rut)
/// - Temperature & 24h change:      14 (weak/inconsistent; Penn State
///   Deer-Forest Study found no temperature effect during the rut)
/// - Wind & precipitation:          12 (weak; rain slightly reduced male
///   movement in one Penn State season)
/// - Barometric pressure & trend:    8 (no peer-reviewed GPS support found)
/// - Moon phase & rise/set:          8 (no effect in Webb et al. 2010;
///   mixed in Sullivan et al. 2016, SEAFWA J. 3)
///
/// Coyote:
/// - Time of day (crepuscular/nocturnal): 35
/// - Season (breeding, dispersal):        20
/// - Wind (sound carry and scent):        20
/// - Temperature / cold:                   8
/// - Precipitation & snow:                 9
/// - Moon / light level:                   8
class HuntForecastService {
  HuntForecastService._();

  static const HuntWeights deerWeights = HuntWeights(
    daylight: 40,
    season: 18,
    temperature: 14,
    wind: 12,
    pressure: 8,
    moon: 8,
  );

  static const HuntWeights coyoteWeights = HuntWeights(
    daylight: 35,
    season: 20,
    temperature: 8,
    wind: 20,
    pressure: 0,
    moon: 8,
  );
  // Coyote precipitation & snow weight (split out of the wind factor).
  static const int coyotePrecipWeight = 9;

  static HuntWeights weightsFor(HuntSpecies species) =>
      species == HuntSpecies.coyote ? coyoteWeights : deerWeights;

  static const String coyoteDisclaimer =
      'Rule-of-thumb coyote index built from time of day, season, wind, '
      'temperature, precipitation/snow and moonlight. Coyote activity studies '
      'mostly describe movement, not calling success, and weather effects on '
      'calling are largely hunter experience — not a scientific prediction.';

  static const String disclaimer =
      'Rule-of-thumb index. Time of day and the rut have the strongest support in '
      'GPS deer studies; temperature, wind, rain, pressure and moon effects are '
      'weak or mixed, so they carry little weight. Local food, hunting pressure '
      'and rut timing matter most — not a scientific prediction.';

  /// Computes a [HuntForecastDay] for [dateKey] ('YYYY-MM-DD') from [weather].
  /// Returns null when [weather] has no hourly entries for [dateKey].
  static HuntForecastDay? forDay({
    required LocationWeather weather,
    required String dateKey,
    required double latitude,
    required double longitude,
    HuntSpecies species = HuntSpecies.deer,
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
      species: species,
      dayDate: dayDate,
      latitude: latitude,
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
      species: species,
      dayDate: dayDate,
      latitude: latitude,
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
      species: species,
      dayDate: dayDate,
      latitude: latitude,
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
      species: species,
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
    required HuntSpecies species,
    required DateTime dayDate,
    required double latitude,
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


    final w = weightsFor(species);
    final List<HuntFactor> factors;
    if (species == HuntSpecies.coyote) {
      factors = [
        _coyoteTimeOfDay(period, w.daylight),
        _seasonFactor(species, dayDate, latitude, w.season),
        _coyoteWind(avgWind, w.wind),
        _coyotePrecip(active, coyotePrecipWeight),
        _coyoteTemperature(avgTemp, w.temperature),
        _coyoteMoon(moon, w.moon),
      ];
    } else {
      factors = [
        _rescale(
          _scoreDaylight(
            period: period,
            sun: sun,
            utcOffsetSeconds: utcOffsetSeconds,
          ),
          w.daylight,
        ),
        _seasonFactor(species, dayDate, latitude, w.season),
        _rescale(tempFactor, w.temperature),
        _rescale(windFactor, w.wind),
        _rescale(pressureFactor, w.pressure),
        _rescale(moonFactor, w.moon, note: _deerMoonNote),
      ];
    }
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


  static const String _deerMoonNote =
      ' Moon effects on deer are weak or mixed in GPS studies, so this factor carries little weight.';

  /// Rescales a factor computed on its original scale to [newMax] points.
  static HuntFactor _rescale(HuntFactor f, int newMax, {String note = ''}) {
    final frac = f.maxPoints <= 0 ? 0.0 : (f.points / f.maxPoints).clamp(0.0, 1.0);
    return HuntFactor(
      id: f.id,
      name: f.name,
      points: (frac * newMax).round().clamp(0, newMax),
      maxPoints: newMax,
      reading: f.reading,
      explanation: f.explanation + note,
    );
  }

  static HuntFactor _mk(
    String id,
    String name,
    double frac,
    int max,
    String reading,
    String explanation,
  ) => HuntFactor(
    id: id,
    name: name,
    points: (frac.clamp(0.0, 1.0) * max).round(),
    maxPoints: max,
    reading: reading,
    explanation: explanation,
  );

  static HuntFactor _coyoteTimeOfDay(HuntPeriod period, int max) =>
      switch (period) {
        HuntPeriod.morning => _mk(
          'daylight',
          'Time of Day',
          1.0,
          max,
          'Dawn window',
          'Coyotes are mainly crepuscular and nocturnal; the hours around '
              'sunrise are a prime calling window.',
        ),
        HuntPeriod.evening => _mk(
          'daylight',
          'Time of Day',
          0.9,
          max,
          'Dusk window',
          'Activity rises again toward dusk and through the night.',
        ),
        HuntPeriod.midday => _mk(
          'daylight',
          'Time of Day',
          0.4,
          max,
          'Midday lull',
          'Coyotes are usually least active in the middle of the day, though '
              'some daytime movement occurs where they are not heavily hunted.',
        ),
      };

  /// Season factor. Fractions are coarse month bands, not precise dates.
  static HuntFactor _seasonFactor(
    HuntSpecies species,
    DateTime day,
    double latitude,
    int max,
  ) {
    // Southern hemisphere seasons are offset by six months.
    final m = latitude < 0 ? (day.month + 5) % 12 + 1 : day.month;
    if (species == HuntSpecies.coyote) {
      final (frac, label, why) = switch (m) {
        1 || 2 => (
          1.0,
          'Breeding season',
          'Coyotes are territorial and vocal while breeding (Jan–Feb), which '
              'can make them more responsive to howls and challenge calls.',
        ),
        3 => (
          0.8,
          'Late breeding',
          'Breeding winds down in March; pairs den and become more secretive.',
        ),
        10 || 11 || 12 => (
          0.85,
          'Dispersal / young coyotes',
          'Many young coyotes disperse in fall and winter and are naive to '
              'calling, a good time for distress calls.',
        ),
        4 || 5 || 6 => (
          0.5,
          'Pup rearing',
          'Adults are tied to dens and pups and can be wary of calls.',
        ),
        _ => (
          0.65,
          'Summer',
          'Pups are growing and family groups respond to some calls; evidence '
              'on seasonal calling response is limited.',
        ),
      };
      return _mk('season', 'Season', frac, max, label, why);
    }
    // Deer: rut timing shifts later toward the south (approximate).
    final south = latitude >= 0 && latitude < 33;
    final mid = latitude >= 33 && latitude < 37;
    final peak = south ? const [12, 1] : (mid ? const [11, 12] : const [11]);
    final shoulder = south
        ? const [11, 2]
        : (mid ? const [10, 1] : const [10, 12]);
    double frac;
    String label;
    String why;
    if (peak.contains(m)) {
      frac = 1.0;
      label = 'Peak rut window';
      why =
          'Bucks travel more during the rut (about 20% more daily movement in '
          'one GPS study), including more daylight movement.';
    } else if (shoulder.contains(m)) {
      frac = 0.7;
      label = 'Near the rut';
      why = 'Pre-rut and post-rut weeks bring increased buck movement.';
    } else if (m == 9) {
      frac = 0.5;
      label = 'Early season';
      why = 'Deer follow summer feeding patterns before the rut.';
    } else {
      frac = 0.4;
      label = 'Outside the rut';
      why =
          'Outside the rut, deer movement is steadier and driven mostly by '
          'food and daylight.';
    }
    return _mk(
      'season',
      'Season & Rut',
      frac,
      max,
      label,
      '$why Rut timing is approximate and varies by region.',
    );
  }

  static HuntFactor _coyoteWind(double mph, int max) {
    final (frac, why) = mph < 3
        ? (1.0, 'Calm air lets calls carry and keeps scent drift predictable.')
        : mph <= 8
        ? (0.85, 'Light wind: calls still carry well.')
        : mph <= 15
        ? (0.5, 'Moderate wind cuts how far calls carry and masks sound.')
        : (0.2, 'Strong wind makes calls hard to hear and coyotes harder to spot.');
    return _mk(
      'wind',
      'Wind (sound & scent)',
      frac,
      max,
      '${mph.round()} mph',
      '$why Based mostly on calling practice; few studies measure it.',
    );
  }

  static HuntFactor _coyotePrecip(List<HourlyWeather> active, int max) {
    final precip = active.fold<double>(0, (a, h) => math.max(a, h.precipitationIn));
    final snow = active.fold<double>(0, (a, h) => math.max(a, h.snowfallIn));
    double frac;
    String reading;
    String why;
    if (precip >= 0.15) {
      frac = 0.3;
      reading = 'Heavy precipitation';
      why = 'Heavy rain or snow cuts visibility and sound carry.';
    } else if (precip > 0.01) {
      frac = 0.65;
      reading = 'Light precipitation';
      why = 'Light precipitation is huntable but dampens sound.';
    } else if (snow > 0) {
      frac = 0.8;
      reading = 'Snowfall';
      why = 'Falling snow can dampen sound; snow cover itself is not in the forecast data.';
    } else {
      frac = 0.85;
      reading = 'Dry';
      why = 'Dry conditions keep sound carry normal.';
    }
    return _mk('precip', 'Precipitation & Snow', frac, max, reading, why);
  }

  static HuntFactor _coyoteTemperature(double tempF, int max) {
    final (frac, why) = tempF <= 35 && tempF >= -10
        ? (1.0, 'Cold, calm conditions are a favourite of many callers.')
        : tempF < -10
        ? (0.7, 'Extreme cold can slow activity.')
        : tempF <= 55
        ? (0.8, 'Cool temperatures are comfortable for calling.')
        : (0.5, 'Warm weather tends to reduce daytime coyote activity.');
    return _mk(
      'temperature',
      'Temperature',
      frac,
      max,
      '${tempF.round()}°F',
      '$why Evidence that temperature changes coyote activity is weak.',
    );
  }

  static HuntFactor _coyoteMoon(MoonDaySummary moon, int max) {
    // Melville et al. 2020 found moonlight intensity seemed to influence
    // coyote movement; direction is not well established, so brighter
    // nights get a small bonus only.
    final frac = 0.6 + 0.4 * moon.illumination.clamp(0.0, 1.0);
    return _mk(
      'moon',
      'Moonlight',
      frac,
      max,
      '${moon.phase.label} (${moon.illuminationPercent}%)',
      'One GPS study found moonlight intensity seemed to influence coyotes; '
          'the effect is small and uncertain.',
    );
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
