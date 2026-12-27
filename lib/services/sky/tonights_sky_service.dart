import '../../models/location_weather.dart';
import 'astronomy_engine.dart';
import 'iss_tle_service.dart';
import 'meteor_showers.dart';
import 'sgp4.dart';

/// A planet visible tonight with its peak altitude, best viewing time, and direction.
class VisiblePlanetTonight {
  final CelestialBody body;
  final DateTime bestTimeUtc;
  final double maxAltitudeDeg;
  final double azimuthDeg;
  final double magnitude;

  const VisiblePlanetTonight({
    required this.body,
    required this.bestTimeUtc,
    required this.maxAltitudeDeg,
    required this.azimuthDeg,
    required this.magnitude,
  });

  String get directionLabel => AstronomyEngine.cardinal8(azimuthDeg);
}

/// Complete "Tonight's Sky" summary for one location and date.
class TonightsSkySummary {
  final double lat;
  final double lon;
  final DateTime localDate;
  final NightTwilightTimes twilights;
  final MoonPhaseInfo moonPhase;
  final RiseTransitSet moonRiseSet;

  /// Average overnight cloud cover percent (0–100), or null if unavailable.
  final int? overnightCloudCoverPercent;

  /// Planets (Mercury–Saturn) rising above 5° during tonight's dark hours.
  final List<VisiblePlanetTonight> visiblePlanets;

  /// Major annual meteor showers peaking within ±7 days of [localDate].
  final List<ActiveMeteorShower> activeMeteorShowers;

  /// Upcoming visible ISS passes over the next 3 nights (empty if TLE unavailable).
  final List<IssPass> issPasses;

  /// Epoch of the TLE used for ISS passes (null if no TLE loaded).
  final DateTime? issTleEpochUtc;

  const TonightsSkySummary({
    required this.lat,
    required this.lon,
    required this.localDate,
    required this.twilights,
    required this.moonPhase,
    required this.moonRiseSet,
    this.overnightCloudCoverPercent,
    required this.visiblePlanets,
    required this.activeMeteorShowers,
    required this.issPasses,
    this.issTleEpochUtc,
  });
}

/// Builds a [TonightsSkySummary] from local astronomical calculations,
/// optional weather data (for overnight cloud cover), and optional ISS TLE.
class TonightsSkyService {
  const TonightsSkyService._();

  static TonightsSkySummary compute({
    required double lat,
    required double lon,
    required DateTime localDate,
    LocationWeather? weather,
    Tle? issTle,
    DateTime? nowUtc,
  }) {
    final dayStartLocal = DateTime(localDate.year, localDate.month, localDate.day);
    final dayStartUtc = dayStartLocal.toUtc();

    final twilights = AstronomyEngine.twilightTimesForLocalDay(
      localDayStartUtc: dayStartUtc,
      latDeg: lat,
      lonDeg: lon,
    );

    // Reference instant for tonight's moon phase: midpoint of darkness (or local midnight)
    final tonightRefUtc = (twilights.astroDusk != null && twilights.astroDawn != null)
        ? DateTime.fromMillisecondsSinceEpoch(
            (twilights.astroDusk!.millisecondsSinceEpoch +
                    twilights.astroDawn!.millisecondsSinceEpoch) ~/
                2,
            isUtc: true,
          )
        : dayStartUtc.add(const Duration(hours: 22));

    final moonPhase = AstronomyEngine.moonPhase(tonightRefUtc);
    final moonRiseSet = AstronomyEngine.riseTransitSet(
      body: CelestialBody.moon,
      windowStartUtc: dayStartUtc,
      latDeg: lat,
      lonDeg: lon,
    );

    // Determine tonight's observing window (civil dusk -> next morning civil dawn,
    // fallback sunset -> +10h if high latitude twilight never reaches -6°)
    final nightStart = twilights.civilDusk ??
        twilights.sunset ??
        dayStartUtc.add(const Duration(hours: 20));
    final nightEnd = _nextDawnAfter(nightStart, lat, lon);

    // Overnight cloud cover from LocationWeather hourly slots (if present)
    final cloudPct = _computeOvernightCloudCover(weather, nightStart, nightEnd);

    // Visible planets (Mercury–Saturn) during tonight's dark window
    final visiblePlanets = _computeVisiblePlanets(lat, lon, nightStart, nightEnd);

    // Meteor showers within ±7 days
    final showers = MeteorShowerCatalog.activeNear(dayStartLocal, windowDays: 7);

    // Upcoming visible ISS passes over next 3 nights
    final issStart = (nowUtc ?? DateTime.now().toUtc()).isAfter(dayStartUtc)
        ? (nowUtc ?? DateTime.now().toUtc())
        : dayStartUtc;
    final issPasses = issTle != null
        ? IssTleService.predictVisiblePasses(
            tle: issTle,
            latDeg: lat,
            lonDeg: lon,
            startUtc: issStart,
            days: 3,
          )
        : const <IssPass>[];

    return TonightsSkySummary(
      lat: lat,
      lon: lon,
      localDate: dayStartLocal,
      twilights: twilights,
      moonPhase: moonPhase,
      moonRiseSet: moonRiseSet,
      overnightCloudCoverPercent: cloudPct,
      visiblePlanets: visiblePlanets,
      activeMeteorShowers: showers,
      issPasses: issPasses,
      issTleEpochUtc: issTle?.epochUtc,
    );
  }

  static DateTime _nextDawnAfter(DateTime nightStart, double lat, double lon) {
    final nextDay = AstronomyEngine.twilightTimesForLocalDay(
      localDayStartUtc: nightStart.add(const Duration(hours: 2)),
      latDeg: lat,
      lonDeg: lon,
    );
    if (nextDay.civilDawn != null && nextDay.civilDawn!.isAfter(nightStart)) {
      return nextDay.civilDawn!;
    }
    if (nextDay.sunrise != null && nextDay.sunrise!.isAfter(nightStart)) {
      return nextDay.sunrise!;
    }
    return nightStart.add(const Duration(hours: 10));
  }

  static int? _computeOvernightCloudCover(
    LocationWeather? weather,
    DateTime nightStartUtc,
    DateTime nightEndUtc,
  ) {
    if (weather == null || weather.hourly.isEmpty) return null;
    final startLocal = nightStartUtc.toLocal();
    final endLocal = nightEndUtc.toLocal();
    var sum = 0;
    var count = 0;
    for (final h in weather.hourly) {
      final cc = h.cloudCoverPercent;
      if (cc == null) continue;
      if (!h.time.isBefore(startLocal) && !h.time.isAfter(endLocal)) {
        sum += cc;
        count++;
      }
    }
    if (count == 0) return null;
    return (sum / count).round().clamp(0, 100);
  }

  static List<VisiblePlanetTonight> _computeVisiblePlanets(
    double lat,
    double lon,
    DateTime nightStartUtc,
    DateTime nightEndUtc,
  ) {
    const planets = [
      CelestialBody.mercury,
      CelestialBody.venus,
      CelestialBody.mars,
      CelestialBody.jupiter,
      CelestialBody.saturn,
    ];
    final out = <VisiblePlanetTonight>[];
    const step = Duration(minutes: 30);

    for (final planet in planets) {
      var bestAlt = -90.0;
      DateTime? bestTime;
      var bestAz = 0.0;
      var bestMag = 0.0;

      var t = nightStartUtc;
      while (!t.isAfter(nightEndUtc)) {
        final pos = AstronomyEngine.bodyPosition(
          body: planet,
          utc: t,
          latDeg: lat,
          lonDeg: lon,
        );
        if (pos.horizontal.altitudeDeg > bestAlt) {
          bestAlt = pos.horizontal.altitudeDeg;
          bestTime = t;
          bestAz = pos.horizontal.azimuthDeg;
          bestMag = pos.magnitude;
        }
        t = t.add(step);
      }

      if (bestTime != null && bestAlt >= 5.0) {
        out.add(VisiblePlanetTonight(
          body: planet,
          bestTimeUtc: bestTime,
          maxAltitudeDeg: bestAlt,
          azimuthDeg: bestAz,
          magnitude: bestMag,
        ));
      }
    }

    // Sort brightest first (lowest magnitude)
    out.sort((a, b) => a.magnitude.compareTo(b.magnitude));
    return out;
  }
}
