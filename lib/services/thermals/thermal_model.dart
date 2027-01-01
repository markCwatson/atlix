import 'dart:math' as math;

import 'package:hive_flutter/hive_flutter.dart';

import '../../models/location_weather.dart';
import '../sky/astronomy_engine.dart';
import '../sun_moon_calc.dart';

/// How the thermals layer is shown on the map.
enum ThermalDisplayMode {
  off('Off'),
  animated('Flow'),
  arrows('Arrows');

  final String label;
  const ThermalDisplayMode(this.label);

  static ThermalDisplayMode fromName(String? name) {
    for (final m in values) {
      if (m.name == name) return m;
    }
    return ThermalDisplayMode.off;
  }
}

/// Thermal state at a terrain cell or map crosshair.
enum ThermalKind {
  falling('Falling'),
  rising('Rising'),
  switching('Switching');

  final String label;
  const ThermalKind(this.label);
}

/// Local terrain slope and orientation derived from elevation samples.
class SlopeAspect {
  /// Steepness in degrees (0 = flat, 90 = vertical cliff).
  final double slopeDeg;

  /// Compass bearing pointing UPHILL (0 = N, 90 = E, 180 = S, 270 = W).
  final double upslopeBearingDeg;

  /// Compass bearing the slope FACES (downhill direction, upslope + 180°).
  final double aspectDeg;

  /// Mean elevation in metres.
  final double elevationM;

  const SlopeAspect({
    required this.slopeDeg,
    required this.upslopeBearingDeg,
    required this.aspectDeg,
    required this.elevationM,
  });

  /// True when the ground is too flat to drive meaningful slope thermals.
  bool get isNearlyFlat => slopeDeg < 1.8;
}

/// Forecast weather values at a single point in time, in metric units.
class ThermalWeatherSlice {
  final DateTime timeUtc;

  /// Ground wind speed at 10 m, in km/h.
  final double windSpeedKmh;

  /// Direction the wind blows FROM, degrees clockwise from true north.
  final double windFromDeg;

  /// Cloud cover percentage, 0..100.
  final double cloudCoverPercent;

  /// Air temperature in °C, if known.
  final double? temperatureC;

  /// Wind gusts in km/h, if known.
  final double? windGustKmh;

  const ThermalWeatherSlice({
    required this.timeUtc,
    required this.windSpeedKmh,
    required this.windFromDeg,
    required this.cloudCoverPercent,
    this.temperatureC,
    this.windGustKmh,
  });

  /// Wind speed in m/s.
  double get windSpeedMs => windSpeedKmh / 3.6;

  /// Direction the wind blows TOWARDS, degrees clockwise from true north.
  double get windTowardsDeg => normalizeBearing(windFromDeg + 180.0);

  /// Extracts the closest forecast slot from [weather] for [targetUtc].
  /// Falls back to calm, partly-cloudy defaults when [weather] is null.
  static ThermalWeatherSlice fromLocationWeather(
    LocationWeather? weather,
    DateTime targetUtc, {
    double? fallbackWindSpeedMph,
    double? fallbackWindFromDeg,
  }) {
    if (weather == null) {
      return ThermalWeatherSlice(
        timeUtc: targetUtc,
        windSpeedKmh: (fallbackWindSpeedMph ?? 0) * 1.60934,
        windFromDeg: fallbackWindFromDeg ?? 0,
        cloudCoverPercent: 30,
      );
    }

    // LocationWeather times are wall-clock at the location; convert targetUtc
    // to that same wall-clock representation for matching.
    final targetWall = targetUtc.add(
      Duration(seconds: weather.utcOffsetSeconds),
    );
    final nowWall = DateTime.now().toUtc().add(
      Duration(seconds: weather.utcOffsetSeconds),
    );

    if (targetWall.difference(nowWall).abs().inMinutes <= 35) {
      final c = weather.current;
      return ThermalWeatherSlice(
        timeUtc: targetUtc,
        windSpeedKmh: c.windSpeedMph * 1.60934,
        windFromDeg: c.windDirectionDeg,
        cloudCoverPercent: _cloudFromWmo(c.weatherCode).toDouble(),
        temperatureC: (c.temperatureF - 32.0) * 5.0 / 9.0,
      );
    }

    HourlyWeather? best;
    int bestDiffMs = 1 << 60;
    for (final h in weather.hourly) {
      // Hourly times are wall-clock values stored as local DateTimes.
      // Compare their calendar fields, independent of the device time zone.
      final hourWall = DateTime.utc(
        h.time.year,
        h.time.month,
        h.time.day,
        h.time.hour,
        h.time.minute,
        h.time.second,
      );
      final diff =
          (hourWall.millisecondsSinceEpoch - targetWall.millisecondsSinceEpoch)
              .abs();
      if (diff < bestDiffMs) {
        bestDiffMs = diff;
        best = h;
      }
    }

    if (best != null && bestDiffMs <= const Duration(hours: 3).inMilliseconds) {
      return ThermalWeatherSlice(
        timeUtc: targetUtc,
        windSpeedKmh: best.windSpeedMph * 1.60934,
        windFromDeg: best.windDirectionDeg,
        cloudCoverPercent:
            (best.cloudCoverPercent ?? _cloudFromWmo(best.weatherCode))
                .toDouble(),
        temperatureC: (best.temperatureF - 32.0) * 5.0 / 9.0,
      );
    }

    final c = weather.current;
    return ThermalWeatherSlice(
      timeUtc: targetUtc,
      windSpeedKmh: c.windSpeedMph * 1.60934,
      windFromDeg: c.windDirectionDeg,
      cloudCoverPercent: _cloudFromWmo(c.weatherCode).toDouble(),
      temperatureC: (c.temperatureF - 32.0) * 5.0 / 9.0,
    );
  }

  static int _cloudFromWmo(int code) {
    if (code == 0) return 5;
    if (code == 1) return 25;
    if (code == 2) return 55;
    if (code == 3) return 90;
    if (code >= 45) return 85;
    return 40;
  }
}

/// Complete thermal + wind evaluation for a single terrain cell or crosshair.
class ThermalSample {
  final ThermalKind kind;

  /// Thermal flow speed in m/s (0 on flat ground or strong wind suppression).
  final double thermalSpeedMs;

  /// Bearing thermal air moves TOWARDS (upslope when rising, downslope when falling).
  final double thermalBearingDeg;

  /// Ground wind speed in m/s (topographically adjusted when in a grid).
  final double windSpeedMs;

  /// Bearing ground wind blows TOWARDS.
  final double windTowardsDeg;

  /// Combined scent transport speed in m/s (wind + thermal vector sum).
  final double blendedSpeedMs;

  /// Combined scent transport bearing TOWARDS (degrees clockwise from north).
  final double blendedBearingDeg;

  /// True when forecast ground wind is strong enough (~8–10 km/h+) to override
  /// local thermal currents.
  final bool windDominates;

  /// Effective solar heating factor on this slope (0..1, cloud-attenuated).
  final double solarHeat;

  /// Sun altitude in degrees at the evaluated time.
  final double sunAltitudeDeg;

  /// Sun azimuth in degrees at the evaluated time.
  final double sunAzimuthDeg;

  /// Terrain slope & aspect at this point.
  final SlopeAspect slope;

  /// Topographic Position Index in metres: >0 ridge/crest, <0 hollow/valley/draw.
  final double tpi;

  /// Cool-air pooling intensity in low flat hollows (0..1).
  final double pooling;

  const ThermalSample({
    required this.kind,
    required this.thermalSpeedMs,
    required this.thermalBearingDeg,
    required this.windSpeedMs,
    required this.windTowardsDeg,
    required this.blendedSpeedMs,
    required this.blendedBearingDeg,
    required this.windDominates,
    required this.solarHeat,
    required this.sunAltitudeDeg,
    required this.sunAzimuthDeg,
    required this.slope,
    required this.tpi,
    required this.pooling,
  });

  /// Ground wind speed in km/h.
  double get windSpeedKmh => windSpeedMs * 3.6;

  /// Terrain feature label from [tpi] and [slope].
  String get terrainFeature {
    if (slope.isNearlyFlat && tpi < -4.0) return 'Low basin';
    if (tpi > 6.0) return 'Ridge';
    if (tpi < -5.0) return 'Draw / valley';
    if (slope.isNearlyFlat) return 'Flat ground';
    return 'Slope';
  }
}

/// Estimated morning rise and afternoon fall transition times for a spot.
class ThermalSwitchTimes {
  /// Wall-clock local time when thermals begin rising, if they rise today.
  final DateTime? risingFromLocal;

  /// Wall-clock local time when thermals switch back to falling.
  final DateTime? fallingFromLocal;

  const ThermalSwitchTimes({
    this.risingFromLocal,
    this.fallingFromLocal,
  });
}

/// Forecast time-slider shortcut button definition.
class ThermalTimeShortcut {
  final String id;
  final String label;

  /// Offset from now in hours, clamped to [0, 24].
  final double offsetHours;

  const ThermalTimeShortcut({
    required this.id,
    required this.label,
    required this.offsetHours,
  });
}

/// Normalizes an angle in degrees into [0, 360).
double normalizeBearing(double deg) {
  final r = deg % 360.0;
  return r < 0 ? r + 360.0 : r;
}

/// 8-point compass cardinal label (N, NE, E, SE, S, SW, W, NW).
String cardinal8(double deg) {
  const dirs = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
  final idx = ((normalizeBearing(deg) + 22.5) / 45.0).floor() % 8;
  return dirs[idx];
}

/// Core thermal flow & slope-heating physics model.
class ThermalModel {
  ThermalModel._();

  static const double _degToRad = math.pi / 180.0;
  static const double _radToDeg = 180.0 / math.pi;

  /// Minimum zoom level where the thermals layer is shown at full opacity.
  static const double minFullZoom = 12.0;

  /// Zoom level below which the thermals layer fades completely out.
  static const double fadeOutZoom = 11.2;

  /// Maximum forecast slider horizon in hours.
  static const double maxForecastHours = 24.0;

  /// Solar heating threshold above which air warms and climbs upslope.
  static const double risingHeatThreshold = 0.28;

  /// Solar heating threshold below which air cools and drains downslope.
  static const double fallingHeatThreshold = 0.14;

  /// Ground wind speed (km/h) above which wind dominates over slope thermals.
  static const double windDominanceKmh = 9.0;

  /// Opacity multiplier for the current map [zoom] (0 below [fadeOutZoom],
  /// 1 at or above [minFullZoom]).
  static double zoomOpacity(double zoom) {
    if (zoom >= minFullZoom) return 1.0;
    if (zoom <= fadeOutZoom) return 0.0;
    return ((zoom - fadeOutZoom) / (minFullZoom - fadeOutZoom)).clamp(0.0, 1.0);
  }

  /// Computes slope steepness, upslope bearing, and aspect from 4 elevation
  /// samples [n], [s], [e], [w] (metres) spaced [sampleDistM] metres from center.
  static SlopeAspect slopeAspectFromSamples({
    required double n,
    required double s,
    required double e,
    required double w,
    required double sampleDistM,
    double? sampleDistYM,
    double? centerElevM,
  }) {
    final denom = 2.0 * math.max(sampleDistM, 1.0);
    final denomY = 2.0 * math.max(sampleDistYM ?? sampleDistM, 1.0);
    final gx = (e - w) / denom; // elevation rise per metre going East
    final gy = (n - s) / denomY; // elevation rise per metre going North
    final grad = _hypot(gx, gy);
    final slopeDeg = math.atan(grad) * _radToDeg;
    final upslope = grad < 1e-6
        ? 0.0
        : normalizeBearing(math.atan2(gx, gy) * _radToDeg);
    final aspect = normalizeBearing(upslope + 180.0);
    final elev = centerElevM ?? (n + s + e + w) * 0.25;
    return SlopeAspect(
      slopeDeg: slopeDeg,
      upslopeBearingDeg: upslope,
      aspectDeg: aspect,
      elevationM: elev,
    );
  }

  /// Evaluates thermal classification, flow vector, wind blending, and
  /// cool-air pooling for one terrain point at [utcTime].
  static ThermalSample evaluateCell({
    required SlopeAspect slope,
    required double tpi,
    required double lat,
    required double lon,
    required DateTime utcTime,
    required ThermalWeatherSlice weather,
    double? sunAltitudeDegOverride,
    double? sunAzimuthDegOverride,
  }) {
    double sunAlt;
    double sunAz;
    if (sunAltitudeDegOverride != null && sunAzimuthDegOverride != null) {
      sunAlt = sunAltitudeDegOverride;
      sunAz = sunAzimuthDegOverride;
    } else {
      final pos = AstronomyEngine.bodyPosition(
        body: CelestialBody.sun,
        utc: utcTime.toUtc(),
        latDeg: lat,
        lonDeg: lon,
      );
      sunAlt = pos.horizontal.altitudeDeg;
      sunAz = pos.horizontal.azimuthDeg;
    }

    final cloudFrac = (weather.cloudCoverPercent / 100.0).clamp(0.0, 1.0);
    final slopeRad = slope.slopeDeg * _degToRad;

    // Solar incidence on the tilted slope surface, attenuated by cloud cover.
    double heat = 0.0;
    if (sunAlt > 0.0) {
      final altRad = sunAlt * _degToRad;
      final cosInc = math.sin(altRad) * math.cos(slopeRad) +
          math.cos(altRad) *
              math.sin(slopeRad) *
              math.cos((sunAz - slope.aspectDeg) * _degToRad);
      heat = math.max(0.0, cosInc) * (1.0 - 0.72 * cloudFrac);
    }

    // Slope steepness factor: flat ground (< 1°) drives almost no slope flow.
    final slopeFactor = ((slope.slopeDeg - 1.0) / 11.0).clamp(0.0, 1.0);

    // Strong wind mixes out thermal boundary layers.
    final wsMs = math.max(0.0, weather.windSpeedMs);
    final windSuppression = (1.0 - (wsMs - 2.0) / 7.5).clamp(0.12, 1.0);

    ThermalKind kind;
    double thermalSpeedMs;
    double thermalBearingDeg;

    if (heat > risingHeatThreshold) {
      kind = ThermalKind.rising;
      final excess =
          (heat - risingHeatThreshold) / (1.0 - risingHeatThreshold);
      thermalSpeedMs = (0.45 + 2.1 * excess) * slopeFactor * windSuppression;
      thermalBearingDeg = slope.upslopeBearingDeg;
    } else if (heat < fallingHeatThreshold) {
      kind = ThermalKind.falling;
      // Clear skies at night/dawn radiate heat faster -> stronger katabatic drainage.
      final radCool = sunAlt <= 0.0
          ? (1.0 - 0.55 * cloudFrac)
          : ((fallingHeatThreshold - heat) / fallingHeatThreshold)
                  .clamp(0.25, 1.0) *
              (1.0 - 0.45 * cloudFrac);
      // Hollows / draws channel sinking cool air slightly faster.
      final drawBoost = tpi < -2.0 ? (1.0 + (-tpi / 25.0).clamp(0.0, 0.35)) : 1.0;
      thermalSpeedMs =
          (0.4 + 1.5 * radCool) * slopeFactor * windSuppression * drawBoost;
      thermalBearingDeg = slope.aspectDeg; // downhill
    } else {
      kind = ThermalKind.switching;
      thermalSpeedMs = 0.28 * slopeFactor * windSuppression;
      // Lean toward upslope or downslope depending on which side of midpoint.
      final mid = (risingHeatThreshold + fallingHeatThreshold) * 0.5;
      thermalBearingDeg =
          heat >= mid ? slope.upslopeBearingDeg : slope.aspectDeg;
    }

    // Topographically adjusted ground wind: stronger on exposed ridges, weaker
    // in sheltered valleys/hollows.
    final exposure = (1.0 + tpi / 28.0).clamp(0.4, 1.5);
    final adjWindMs = wsMs * exposure;
    final windTowards = weather.windTowardsDeg;

    // Blend wind + thermal vectors to get net scent transport.
    final windRad = windTowards * _degToRad;
    final thermRad = thermalBearingDeg * _degToRad;
    final wx = adjWindMs * math.sin(windRad);
    final wy = adjWindMs * math.cos(windRad);
    final tx = thermalSpeedMs * math.sin(thermRad);
    final ty = thermalSpeedMs * math.cos(thermRad);

    final bx = wx + tx;
    final by = wy + ty;
    final blendedSpeed = _hypot(bx, by);
    final blendedBearing = blendedSpeed < 1e-4
        ? (thermalSpeedMs > 0 ? thermalBearingDeg : windTowards)
        : normalizeBearing(math.atan2(bx, by) * _radToDeg);

    // Wind dominates above ~9 km/h (2.5 m/s) or when significantly stronger than
    // the local thermal on gentle/flat ground.
    final windDominates = weather.windSpeedKmh >= windDominanceKmh ||
        (adjWindMs >= 1.8 && adjWindMs > thermalSpeedMs * 1.6);

    // Cool air pools in low, gently-sloped hollows when thermals are falling
    // and wind isn't scouring the basin out.
    double pooling = 0.0;
    if (kind == ThermalKind.falling) {
      final cool = (sunAlt <= 0.0
              ? 1.0
              : ((risingHeatThreshold - heat) / risingHeatThreshold)
                  .clamp(0.3, 1.0)) *
          (1.0 - 0.6 * cloudFrac);
      final lowFactor = (-tpi / 8.0).clamp(0.0, 1.0);
      final flatFactor = (1.15 - slope.slopeDeg / 8.5).clamp(0.0, 1.0);
      pooling = (cool * windSuppression * lowFactor * flatFactor).clamp(0.0, 1.0);
    }

    return ThermalSample(
      kind: kind,
      thermalSpeedMs: thermalSpeedMs,
      thermalBearingDeg: thermalBearingDeg,
      windSpeedMs: adjWindMs,
      windTowardsDeg: windTowards,
      blendedSpeedMs: blendedSpeed,
      blendedBearingDeg: blendedBearing,
      windDominates: windDominates,
      solarHeat: heat,
      sunAltitudeDeg: sunAlt,
      sunAzimuthDeg: sunAz,
      slope: slope,
      tpi: tpi,
      pooling: pooling,
    );
  }

  /// Estimates today's morning rising start and afternoon falling start at
  /// [lat], [lon] for the given [slope], stepping in 15-minute increments.
  static ThermalSwitchTimes estimateSwitchTimes({
    required SlopeAspect slope,
    required double lat,
    required double lon,
    required DateTime baseUtc,
    required int utcOffsetSeconds,
    LocationWeather? weather,
  }) {
    final localBase = baseUtc.toUtc().add(Duration(seconds: utcOffsetSeconds));
    final localMidnightUtc = DateTime.utc(
      localBase.year,
      localBase.month,
      localBase.day,
    ).subtract(Duration(seconds: utcOffsetSeconds));

    DateTime? risingFrom;
    DateTime? fallingFrom;
    bool seenRising = false;

    // Step 04:00 -> 22:00 local in 15-minute steps (72 steps, < 1 ms).
    for (int step = 16; step <= 88; step++) {
      final tUtc = localMidnightUtc.add(Duration(minutes: step * 15));
      final slice = ThermalWeatherSlice.fromLocationWeather(weather, tUtc);
      final sample = evaluateCell(
        slope: slope,
        tpi: 0,
        lat: lat,
        lon: lon,
        utcTime: tUtc,
        weather: slice,
      );
      final tLocal = tUtc.add(Duration(seconds: utcOffsetSeconds));
      if (!seenRising && sample.kind == ThermalKind.rising) {
        seenRising = true;
        risingFrom = tLocal;
      } else if (seenRising &&
          fallingFrom == null &&
          sample.kind == ThermalKind.falling) {
        fallingFrom = tLocal;
        break;
      }
    }

    return ThermalSwitchTimes(
      risingFromLocal: risingFrom,
      fallingFromLocal: fallingFrom,
    );
  }

  /// Computes forecast-time slider shortcuts (Now, First Light, Midday, Last
  /// Light) within the next 24 hours from [nowUtc].
  static List<ThermalTimeShortcut> computeTimeShortcuts({
    required DateTime nowUtc,
    required double lat,
    required double lon,
  }) {
    final utc = nowUtc.toUtc();
    // The UTC date can differ from the local solar date at this longitude.
    final days = [
      for (int day = -1; day <= 2; day++)
        SunMoonCalc.sunTimes(utc.add(Duration(days: day)), lat, lon),
    ];

    double? nextOffsetHours(DateTime? Function(SunTimes) pick) {
      for (final day in days) {
        final candidate = pick(day);
        if (candidate == null) continue;
        final hrs = candidate.difference(utc).inMinutes / 60.0;
        if (hrs >= -0.25 && hrs <= maxForecastHours) {
          return hrs.clamp(0.0, maxForecastHours);
        }
      }
      return null;
    }

    final out = <ThermalTimeShortcut>[
      const ThermalTimeShortcut(id: 'now', label: 'Now', offsetHours: 0.0),
    ];

    final firstLight = nextOffsetHours((d) => d.civilDawn ?? d.sunrise);
    if (firstLight != null) {
      out.add(
        ThermalTimeShortcut(
          id: 'first_light',
          label: 'First light',
          offsetHours: _roundHalfHour(firstLight),
        ),
      );
    }

    final midday = nextOffsetHours((d) => d.solarNoon);
    if (midday != null) {
      out.add(
        ThermalTimeShortcut(
          id: 'midday',
          label: 'Midday',
          offsetHours: _roundHalfHour(midday),
        ),
      );
    }

    final lastLight = nextOffsetHours((d) => d.civilDusk ?? d.sunset);
    if (lastLight != null) {
      out.add(
        ThermalTimeShortcut(
          id: 'last_light',
          label: 'Last light',
          offsetHours: _roundHalfHour(lastLight),
        ),
      );
    }

    return out;
  }

  static double _roundHalfHour(double hours) =>
      ((hours * 2.0).round() / 2.0).clamp(0.0, maxForecastHours);
}

/// Hive persistence for the Thermals layer preference.
class ThermalLayerPrefs {
  ThermalLayerPrefs._();

  static const String _settingsBox = 'settings';
  static const String _modeKey = 'thermals_display_mode';

  static Future<ThermalDisplayMode> loadMode() async {
    try {
      final box = Hive.isBoxOpen(_settingsBox)
          ? Hive.box(_settingsBox)
          : await Hive.openBox(_settingsBox);
      return ThermalDisplayMode.fromName(box.get(_modeKey) as String?);
    } catch (_) {
      return ThermalDisplayMode.off;
    }
  }

  static Future<void> saveMode(ThermalDisplayMode mode) async {
    try {
      final box = Hive.isBoxOpen(_settingsBox)
          ? Hive.box(_settingsBox)
          : await Hive.openBox(_settingsBox);
      await box.put(_modeKey, mode.name);
    } catch (_) {
      // Storage unavailable.
    }
  }
}

double _hypot(double x, double y) => math.sqrt(x * x + y * y);
