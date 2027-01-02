import 'dart:convert';
import 'dart:math' as math;

import '../models/location_weather.dart';
import '../models/poi.dart';
import 'hunt_forecast_service.dart';

/// How well a wind direction suits a hunting stand or blind.
enum StandWindStatus {
  good('Good Wind'),
  marginal('Marginal'),
  bad('Wrong Wind'),
  unconfigured('Set Good Winds');

  final String label;
  const StandWindStatus(this.label);
}

/// Evaluation of one stand/blind against a specific wind vector.
class StandWindRating {
  final Poi stand;
  final StandWindStatus status;
  final double windDirectionDeg;
  final double windSpeedMph;
  final double? closestGoodAngleDeg;
  final String reason;

  const StandWindRating({
    required this.stand,
    required this.status,
    required this.windDirectionDeg,
    required this.windSpeedMph,
    this.closestGoodAngleDeg,
    required this.reason,
  });

  /// Downwind bearing (degrees clockwise from North) where scent drifts.
  double get downwindDeg => (windDirectionDeg + 180) % 360;
}

/// Multi-hour lookahead summary for a stand using [LocationWeather.hourly].
class StandForecastSummary {
  final Poi stand;
  final StandWindRating currentRating;
  final int goodHoursInWindow;
  final int windowHours;
  final DateTime? nextGoodHour;
  final HuntForecastDay? huntForecast;

  const StandForecastSummary({
    required this.stand,
    required this.currentRating,
    required this.goodHoursInWindow,
    required this.windowHours,
    this.nextGoodHour,
    this.huntForecast,
  });
}

/// Scent cone geometry & stand wind suitability math.
class StandWindService {
  StandWindService._();

  /// Standard 8-point compass directions (wind FROM) in clockwise order.
  static const List<String> compassDirections = [
    'N',
    'NE',
    'E',
    'SE',
    'S',
    'SW',
    'W',
    'NW',
  ];

  /// Degrees clockwise from North for each 8-point compass direction.
  static const Map<String, double> directionDegrees = {
    'N': 0,
    'NE': 45,
    'E': 90,
    'SE': 135,
    'S': 180,
    'SW': 225,
    'W': 270,
    'NW': 315,
  };

  /// Waypoint type IDs treated as hunting stands / blinds.
  static const Set<String> standTypeIds = {
    'tree_stand',
    'stand',
    'blind',
    'prepped_tree',
    'coyote_stand',
  };

  static bool isStandType(String typeId) => standTypeIds.contains(typeId);

  static bool isStand(Poi poi) => isStandType(poi.typeId);

  /// Filters and normalizes good wind directions to the canonical 8-point set.
  static List<String> normalizeGoodWinds(Iterable<String> raw) {
    final seen = <String>{};
    for (final item in raw) {
      final upper = item.trim().toUpperCase();
      if (directionDegrees.containsKey(upper)) seen.add(upper);
    }
    return [
      for (final dir in compassDirections)
        if (seen.contains(dir)) dir,
    ];
  }

  /// Compass label ('N', 'NE', ...) for any meteorological bearing in degrees.
  static String compassForDeg(double deg) {
    final normalized = ((deg % 360) + 360) % 360;
    final idx = ((normalized + 22.5) ~/ 45) % 8;
    return compassDirections[idx];
  }

  /// Smallest angular distance in degrees (0..180) between two bearings.
  static double angularDistanceDeg(double a, double b) {
    final diff = ((a - b) % 360 + 540) % 360 - 180;
    return diff.abs();
  }

  /// Half-angle spread (degrees) of the downwind scent cone based on wind speed.
  /// Calm air swirls widely; stronger wind narrows the plume.
  static double coneHalfSpreadDeg(double windSpeedMph) {
    final s = windSpeedMph.clamp(0.0, 30.0);
    if (s <= 2.0) return 45.0;
    if (s <= 8.0) return 45.0 - ((s - 2.0) / 6.0) * 17.0; // 45 -> 28
    if (s <= 15.0) return 28.0 - ((s - 8.0) / 7.0) * 8.0; // 28 -> 20
    return (20.0 - ((s - 15.0) / 15.0) * 6.0).clamp(14.0, 20.0); // 20 -> 14
  }

  /// Downwind reach (metres) of the drawn scent cone based on wind speed.
  static double coneReachMeters(double windSpeedMph) {
    final s = windSpeedMph.clamp(0.0, 30.0);
    if (s <= 2.0) return 120.0;
    if (s <= 15.0) return 120.0 + ((s - 2.0) / 13.0) * 180.0; // 120 -> 300
    return (300.0 + ((s - 15.0) / 15.0) * 60.0).clamp(300.0, 360.0);
  }

  /// Rates how suitable [windDirectionDeg] (wind FROM) and [windSpeedMph] are
  /// for [stand].
  static StandWindRating rateStand({
    required Poi stand,
    required double windDirectionDeg,
    required double windSpeedMph,
  }) {
    final good = normalizeGoodWinds(stand.goodWinds);
    final fromLabel = compassForDeg(windDirectionDeg);
    final toLabel = compassForDeg((windDirectionDeg + 180) % 360);

    if (good.isEmpty) {
      return StandWindRating(
        stand: stand,
        status: StandWindStatus.unconfigured,
        windDirectionDeg: windDirectionDeg,
        windSpeedMph: windSpeedMph,
        reason: 'Scent drifting $toLabel ($fromLabel wind) · set good winds',
      );
    }

    double bestDiff = 180.0;
    for (final dir in good) {
      final d = angularDistanceDeg(windDirectionDeg, directionDegrees[dir]!);
      if (d < bestDiff) bestDiff = d;
    }

    if (bestDiff <= 25.0) {
      if (windSpeedMph < 2.0) {
        return StandWindRating(
          stand: stand,
          status: StandWindStatus.marginal,
          windDirectionDeg: windDirectionDeg,
          windSpeedMph: windSpeedMph,
          closestGoodAngleDeg: bestDiff,
          reason: 'Calm air (<2 mph) — scent may swirl despite $fromLabel wind',
        );
      }
      return StandWindRating(
        stand: stand,
        status: StandWindStatus.good,
        windDirectionDeg: windDirectionDeg,
        windSpeedMph: windSpeedMph,
        closestGoodAngleDeg: bestDiff,
        reason: '$fromLabel wind matches good winds · scent drifting $toLabel',
      );
    }

    if (bestDiff <= 52.0) {
      return StandWindRating(
        stand: stand,
        status: StandWindStatus.marginal,
        windDirectionDeg: windDirectionDeg,
        windSpeedMph: windSpeedMph,
        closestGoodAngleDeg: bestDiff,
        reason: '$fromLabel crosswind near edge of good winds (${good.join(', ')})',
      );
    }

    return StandWindRating(
      stand: stand,
      status: StandWindStatus.bad,
      windDirectionDeg: windDirectionDeg,
      windSpeedMph: windSpeedMph,
      closestGoodAngleDeg: bestDiff,
      reason: '$fromLabel wind blows scent $toLabel (wants ${good.join(', ')})',
    );
  }

  /// Evaluates all stand/blind waypoints and sorts best-first.
  static List<StandForecastSummary> rankStands({
    required Iterable<Poi> allPois,
    required double windDirectionDeg,
    required double windSpeedMph,
    LocationWeather? weather,
    DateTime? atTime,
    int lookaheadHours = 12,
  }) {
    final stands = [for (final p in allPois) if (isStand(p)) p];
    if (stands.isEmpty) return const [];

    final refTime = atTime ?? DateTime.now();
    final upcoming = weather == null
        ? const <HourlyWeather>[]
        : weather.hourly
              .where((h) => !h.time.isBefore(refTime.subtract(const Duration(minutes: 30))))
              .take(lookaheadHours)
              .toList();

    // Compute one day forecast for the area if weather is available.
    // Hunt forecast per species: coyote stands use the coyote score, other
    // stands and blinds use the deer score.
    final dayForecasts = <HuntSpecies, HuntForecastDay?>{};
    HuntForecastDay? forecastForStand(Poi stand) {
      if (weather == null || weather.dayKeys.isEmpty) return null;
      final species = HuntSpecies.forStandType(stand.typeId);
      if (!dayForecasts.containsKey(species)) {
        final targetKey = LocationWeather.dateKeyOf(refTime);
        final key = weather.dayKeys.contains(targetKey)
            ? targetKey
            : weather.dayKeys.first;
        dayForecasts[species] = HuntForecastService.forDay(
          weather: weather,
          dateKey: key,
          latitude: weather.latitude,
          longitude: weather.longitude,
          species: species,
        );
      }
      return dayForecasts[species];
    }

    final summaries = <StandForecastSummary>[];
    for (final stand in stands) {
      final rating = rateStand(
        stand: stand,
        windDirectionDeg: windDirectionDeg,
        windSpeedMph: windSpeedMph,
      );
      int goodCount = 0;
      DateTime? nextGood;
      for (final h in upcoming) {
        final hrRating = rateStand(
          stand: stand,
          windDirectionDeg: h.windDirectionDeg,
          windSpeedMph: h.windSpeedMph,
        );
        if (hrRating.status == StandWindStatus.good) {
          goodCount++;
          nextGood ??= h.time;
        }
      }
      summaries.add(
        StandForecastSummary(
          stand: stand,
          currentRating: rating,
          goodHoursInWindow: goodCount,
          windowHours: upcoming.length,
          nextGoodHour: nextGood,
          huntForecast: forecastForStand(stand),
        ),
      );
    }

    int rank(StandWindStatus s) => switch (s) {
      StandWindStatus.good => 0,
      StandWindStatus.marginal => 1,
      StandWindStatus.unconfigured => 2,
      StandWindStatus.bad => 3,
    };

    summaries.sort((a, b) {
      final r = rank(a.currentRating.status).compareTo(rank(b.currentRating.status));
      if (r != 0) return r;
      final g = b.goodHoursInWindow.compareTo(a.goodHoursInWindow);
      if (g != 0) return g;
      return a.stand.displayName.toLowerCase().compareTo(
        b.stand.displayName.toLowerCase(),
      );
    });
    return summaries;
  }

  /// Builds a GeoJSON FeatureCollection of downwind scent-cone polygons for
  /// all stands in [ratings].
  ///
  /// When [scentBearingOverride] is provided (for example from the active
  /// thermals flow field), any non-null bearing it returns for a stand's
  /// coordinates replaces the pure-wind downwind bearing so the cone reflects
  /// blended wind + thermal scent drift.
  /// Nested concentric plume bands for a scent cone, ordered outermost to
  /// innermost. Stacking overlapping bands avoids anti-aliasing seams while
  /// making scent darkest and most concentrated along the downwind centre line
  /// and softly dispersed toward the edges and far tip.
  static const List<
      ({double spreadFrac, double reachFrac, double opacity, double shade})>
  scentConeBands = [
    (spreadFrac: 1.00, reachFrac: 1.00, opacity: 0.07, shade: 0.00),
    (spreadFrac: 0.86, reachFrac: 0.96, opacity: 0.07, shade: 0.14),
    (spreadFrac: 0.72, reachFrac: 0.91, opacity: 0.08, shade: 0.29),
    (spreadFrac: 0.58, reachFrac: 0.85, opacity: 0.09, shade: 0.43),
    (spreadFrac: 0.44, reachFrac: 0.78, opacity: 0.10, shade: 0.57),
    (spreadFrac: 0.31, reachFrac: 0.70, opacity: 0.11, shade: 0.71),
    (spreadFrac: 0.19, reachFrac: 0.61, opacity: 0.12, shade: 0.86),
    (spreadFrac: 0.09, reachFrac: 0.50, opacity: 0.14, shade: 1.00),
  ];

  /// Interpolated hex colour for a scent-cone gradient band: lighter/dispersed
  /// at [shade] == 0.0 (outer edge) and darker/concentrated at [shade] == 1.0
  /// (downwind centre line), tuned to stay legible over satellite imagery.
  static String scentConeBandColor(StandWindStatus status, double shade) {
    final t = shade.clamp(0.0, 1.0);
    final ((int, int, int) outer, (int, int, int) core) = switch (status) {
      StandWindStatus.good => ((0x66, 0xBB, 0x6A), (0x1B, 0x5E, 0x20)),
      StandWindStatus.marginal => ((0xFF, 0xD5, 0x4F), (0xE6, 0x51, 0x00)),
      StandWindStatus.bad => ((0xEF, 0x53, 0x50), (0x99, 0x1B, 0x1B)),
      StandWindStatus.unconfigured => ((0x4F, 0xC3, 0xF7), (0x01, 0x57, 0x9B)),
    };
    final r = (outer.$1 + (core.$1 - outer.$1) * t).round().clamp(0, 255);
    final g = (outer.$2 + (core.$2 - outer.$2) * t).round().clamp(0, 255);
    final b = (outer.$3 + (core.$3 - outer.$3) * t).round().clamp(0, 255);
    String hex(int v) => v.toRadixString(16).padLeft(2, '0').toUpperCase();
    return '#${hex(r)}${hex(g)}${hex(b)}';
  }

  static String scentConesGeoJson(
    List<StandWindRating> ratings, {
    double? Function(double lat, double lon)? scentBearingOverride,
  }) {
    final features = <Map<String, dynamic>>[];
    for (final r in ratings) {
      final halfSpread = coneHalfSpreadDeg(r.windSpeedMph);
      final reach = coneReachMeters(r.windSpeedMph);
      final downwind =
          scentBearingOverride?.call(r.stand.latitude, r.stand.longitude) ??
          r.downwindDeg;
      for (var i = 0; i < scentConeBands.length; i++) {
        final band = scentConeBands[i];
        final coords = _wedgeRing(
          lat: r.stand.latitude,
          lon: r.stand.longitude,
          centerBearingDeg: downwind,
          halfSpreadDeg: halfSpread * band.spreadFrac,
          radiusMeters: reach * band.reachFrac,
          arcSteps: (12 + 8 * band.spreadFrac).round(),
        );
        features.add({
          'type': 'Feature',
          'properties': {
            'id': r.stand.id,
            'status': r.status.name,
            'band': i,
            'opacity': band.opacity,
            'color': scentConeBandColor(r.status, band.shade),
            'outline': i == 0,
          },
          'geometry': {
            'type': 'Polygon',
            'coordinates': [coords],
          },
        });
      }
    }
    return jsonEncode({'type': 'FeatureCollection', 'features': features});
  }

  /// Builds a GeoJSON FeatureCollection of stand point markers tagged with
  /// their wind [StandWindStatus] for rendering a status halo under each pin.
  static String standStatusPointsGeoJson(List<StandWindRating> ratings) {
    final features = <Map<String, dynamic>>[
      for (final r in ratings)
        {
          'type': 'Feature',
          'properties': {
            'id': r.stand.id,
            'status': r.status.name,
          },
          'geometry': {
            'type': 'Point',
            'coordinates': [r.stand.longitude, r.stand.latitude],
          },
        },
    ];
    return jsonEncode({'type': 'FeatureCollection', 'features': features});
  }

  /// Builds a GeoJSON FeatureCollection of good-wind ticks: one point
  /// feature per picked good-wind direction, located at its stand.
  ///
  /// Each feature carries `bearing`, the direction the wind comes FROM in
  /// degrees clockwise from north, and `current`, true when that direction is
  /// the 8-point compass sector of [windDirectionDeg]. The map draws each
  /// tick on the upwind side of the stand marker, pointing in toward it.
  ///
  /// Only stand/blind types are included, and only stands with at least one
  /// good wind. Pass [windDirectionDeg] as null when no wind is known, and no
  /// tick is marked current.
  static String goodWindTicksGeoJson(
    Iterable<Poi> stands, {
    double? windDirectionDeg,
  }) {
    final currentLabel = windDirectionDeg == null
        ? null
        : compassForDeg(windDirectionDeg);
    final features = <Map<String, dynamic>>[];
    for (final stand in stands) {
      if (!isStand(stand)) continue;
      for (final dir in normalizeGoodWinds(stand.goodWinds)) {
        features.add({
          'type': 'Feature',
          'properties': {
            'id': stand.id,
            'dir': dir,
            'bearing': directionDegrees[dir]!,
            'current': dir == currentLabel,
          },
          'geometry': {
            'type': 'Point',
            'coordinates': [stand.longitude, stand.latitude],
          },
        });
      }
    }
    return jsonEncode({'type': 'FeatureCollection', 'features': features});
  }

  static List<List<double>> _wedgeRing({
    required double lat,
    required double lon,
    required double centerBearingDeg,
    required double halfSpreadDeg,
    required double radiusMeters,
    int arcSteps = 16,
  }) {
    final ring = <List<double>>[
      [lon, lat],
    ];
    final startDeg = centerBearingDeg - halfSpreadDeg;
    final step = (halfSpreadDeg * 2) / arcSteps;
    for (var i = 0; i <= arcSteps; i++) {
      final b = (startDeg + step * i) % 360;
      final pt = _destination(lat, lon, b, radiusMeters);
      ring.add([pt.$2, pt.$1]);
    }
    ring.add([lon, lat]);
    return ring;
  }

  /// Spherical Earth destination point (lat, lon) from (lat, lon) along
  /// [bearingDeg] clockwise from North for [distanceMeters].
  static (double, double) _destination(
    double latDeg,
    double lonDeg,
    double bearingDeg,
    double distanceMeters,
  ) {
    const earthRadiusM = 6371000.0;
    final d = distanceMeters / earthRadiusM;
    final brng = bearingDeg * math.pi / 180.0;
    final lat1 = latDeg * math.pi / 180.0;
    final lon1 = lonDeg * math.pi / 180.0;

    final sinLat1 = math.sin(lat1);
    final cosLat1 = math.cos(lat1);
    final sinD = math.sin(d);
    final cosD = math.cos(d);

    final lat2 = math.asin(sinLat1 * cosD + cosLat1 * sinD * math.cos(brng));
    final lon2 = lon1 +
        math.atan2(
          math.sin(brng) * sinD * cosLat1,
          cosD - sinLat1 * math.sin(lat2),
        );
    return (lat2 * 180.0 / math.pi, lon2 * 180.0 / math.pi);
  }
}

/// Runs stand overlay refreshes and removals one at a time, in order.
class StandWindLayerQueue {
  Future<void> _tail = Future<void>.value();
  Future<void>? _queuedRefresh;

  Future<void> _add(Future<void> Function() action) {
    final run = _tail.then((_) => action());
    _tail = run.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return run;
  }

  /// Queues a refresh, or joins one that is queued but has not started yet.
  /// The refresh reads the latest waypoints and wind when it starts.
  Future<void> refresh(Future<void> Function() action) {
    final existing = _queuedRefresh;
    if (existing != null) return existing;
    return _queuedRefresh = _add(() {
      _queuedRefresh = null;
      return action();
    });
  }

  /// Removes the overlay after any refresh already running or queued.
  Future<void> clear(Future<void> Function() action) {
    // A later refresh must not join one queued before this removal.
    _queuedRefresh = null;
    return _add(action);
  }
}
