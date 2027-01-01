import 'dart:math' as math;

import 'sky/astronomy_engine.dart';
import 'sun_moon_calc.dart';

/// Kind of solunar period (John Alden Knight's solunar theory).
enum SolunarKind {
  /// Moon overhead (upper transit) or underfoot (lower transit), about 2 h.
  major,

  /// Moonrise or moonset, about 1 h.
  minor,
}

/// What causes a solunar period.
enum SolunarCause {
  moonOverhead('Moon overhead'),
  moonUnderfoot('Moon underfoot'),
  moonrise('Moonrise'),
  moonset('Moonset');

  final String label;
  const SolunarCause(this.label);

  SolunarKind get kind =>
      this == moonOverhead || this == moonUnderfoot
      ? SolunarKind.major
      : SolunarKind.minor;
}

/// One major or minor period. All times are UTC instants.
class SolunarPeriod {
  final SolunarCause cause;

  /// The moon event at the centre of the period.
  final DateTime center;
  final DateTime start;
  final DateTime end;

  /// True when the period overlaps sunrise or sunset (within an hour),
  /// which solunar tables mark as a prime time.
  final bool nearSunEvent;

  const SolunarPeriod({
    required this.cause,
    required this.center,
    required this.start,
    required this.end,
    required this.nearSunEvent,
  });

  SolunarKind get kind => cause.kind;

  bool contains(DateTime t) => !t.isBefore(start) && t.isBefore(end);
}

/// Moon events in a time window. All UTC.
class MoonEvents {
  final List<DateTime> rises;
  final List<DateTime> sets;

  /// Upper culmination: the moon crosses the local meridian, overhead.
  final List<DateTime> transits;

  /// Lower culmination: the moon crosses the meridian below the pole,
  /// underfoot.
  final List<DateTime> underfoot;

  const MoonEvents({
    required this.rises,
    required this.sets,
    required this.transits,
    required this.underfoot,
  });
}

/// Solunar times for one local calendar day at one place.
class SolunarDay {
  /// Local calendar date (year, month, day; time 00:00).
  final DateTime date;

  /// Start and end of the local day, as UTC instants.
  final DateTime dayStartUtc;
  final DateTime dayEndUtc;

  /// UTC offset used for the local day.
  final Duration utcOffset;

  /// Periods that overlap this local day, in time order.
  final List<SolunarPeriod> periods;

  final List<DateTime> moonrises;
  final List<DateTime> moonsets;
  final List<DateTime> moonTransits;
  final List<DateTime> moonUnderfoot;

  final SunTimes sun;

  /// Moon phase at local noon.
  final MoonPhaseInfo moon;

  /// 1 (poor) to 4 (excellent), from how close the moon is to new or full.
  final int stars;

  /// The location follows the phone's time zone rules, so each instant is
  /// shown with the offset in effect at that instant (daylight saving).
  final bool followsDeviceZone;

  const SolunarDay({
    required this.date,
    required this.dayStartUtc,
    required this.dayEndUtc,
    required this.utcOffset,
    required this.periods,
    required this.moonrises,
    required this.moonsets,
    required this.moonTransits,
    required this.moonUnderfoot,
    required this.sun,
    required this.moon,
    required this.stars,
    this.followsDeviceZone = false,
  });

  /// Converts a UTC instant to the location's wall clock.
  DateTime toLocal(DateTime utc) {
    final u = utc.toUtc();
    final t = followsDeviceZone ? u.toLocal() : u.add(utcOffset);
    return DateTime(t.year, t.month, t.day, t.hour, t.minute, t.second);
  }

  static const ratingLabels = ['', 'Poor', 'Fair', 'Good', 'Excellent'];

  String get ratingLabel => ratingLabels[stars.clamp(1, 4)];

  /// General legal hunting hours: 30 minutes before sunrise until 30
  /// minutes after sunset. Null when the sun doesn't rise or set.
  DateTime? get legalStart =>
      sun.sunrise?.subtract(const Duration(minutes: 30));
  DateTime? get legalEnd => sun.sunset?.add(const Duration(minutes: 30));

  /// The period active at [utc], if any.
  SolunarPeriod? activeAt(DateTime utc) {
    for (final p in periods) {
      if (p.contains(utc)) return p;
    }
    return null;
  }

  /// The next period starting after [utc], if any today.
  SolunarPeriod? nextAfter(DateTime utc) {
    for (final p in periods) {
      if (p.start.isAfter(utc)) return p;
    }
    return null;
  }
}

/// Offline solunar calculations built on the Star Finder astronomy engine
/// (Meeus lunar theory with topocentric parallax).
class SolunarService {
  const SolunarService._();

  /// Altitude of the moon's centre at moonrise/moonset: refraction 34' plus
  /// the mean semi-diameter 15', with topocentric parallax already applied.
  static const moonRiseSetAltitude = -0.825;

  static const majorHalfLength = Duration(hours: 1);
  static const minorHalfLength = Duration(minutes: 30);

  /// How close to sunrise or sunset a period must come to be starred.
  static const sunOverlapMargin = Duration(hours: 1);

  static double _moonAltitude(DateTime t, double lat, double lon) =>
      AstronomyEngine.bodyPosition(
        body: CelestialBody.moon,
        utc: t,
        latDeg: lat,
        lonDeg: lon,
        applyRefraction: false,
      ).horizontal.trueAltitudeDeg;

  /// Topocentric hour angle of the moon, degrees in (-180, 180].
  /// 0 at upper transit, ±180 at lower transit.
  static double _moonHourAngle(DateTime t, double lon) {
    final p = AstronomyEngine.bodyPosition(
      body: CelestialBody.moon,
      utc: t,
      latDeg: 0,
      lonDeg: lon,
      applyRefraction: false,
    );
    final lst = AstronomyEngine.normDeg(AstronomyEngine.gastDeg(t) + lon);
    var ha = lst - p.equatorial.raDeg;
    ha = (ha + 180) % 360;
    if (ha < 0) ha += 360;
    return ha - 180;
  }

  static DateTime _ms(int ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);

  /// Bisects a sign change of [f] between [a] and [b].
  static DateTime _bisect(
    double Function(DateTime) f,
    DateTime a,
    DateTime b,
  ) {
    var lo = a.millisecondsSinceEpoch;
    var hi = b.millisecondsSinceEpoch;
    final fLo = f(_ms(lo));
    for (var i = 0; i < 40 && hi - lo > 250; i++) {
      final mid = (lo + hi) ~/ 2;
      final fMid = f(_ms(mid));
      if ((fLo >= 0) == (fMid >= 0)) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return _ms((lo + hi) ~/ 2);
  }

  /// Moonrise, moonset, upper and lower transits in [startUtc, endUtc).
  static MoonEvents moonEvents(
    DateTime startUtc,
    DateTime endUtc,
    double lat,
    double lon,
  ) {
    final rises = <DateTime>[];
    final sets = <DateTime>[];
    final transits = <DateTime>[];
    final under = <DateTime>[];
    const step = Duration(minutes: 10);

    var t0 = startUtc.toUtc();
    var alt0 = _moonAltitude(t0, lat, lon) - moonRiseSetAltitude;
    var ha0 = _moonHourAngle(t0, lon);
    while (t0.isBefore(endUtc)) {
      var t1 = t0.add(step);
      if (t1.isAfter(endUtc)) t1 = endUtc.toUtc();
      final alt1 = _moonAltitude(t1, lat, lon) - moonRiseSetAltitude;
      final ha1 = _moonHourAngle(t1, lon);

      if (alt0 < 0 && alt1 >= 0) {
        rises.add(
          _bisect((t) => _moonAltitude(t, lat, lon) - moonRiseSetAltitude, t0, t1),
        );
      } else if (alt0 >= 0 && alt1 < 0) {
        sets.add(
          _bisect((t) => _moonAltitude(t, lat, lon) - moonRiseSetAltitude, t0, t1),
        );
      }

      // Hour angle grows with time. Upper transit: crosses 0.
      if (ha0 < 0 && ha1 >= 0 && ha1 - ha0 < 180) {
        transits.add(_bisect((t) => _moonHourAngle(t, lon), t0, t1));
      }
      // Lower transit: wraps from +180 to -180.
      if (ha0 > 0 && ha1 < 0 && ha0 - ha1 > 180) {
        under.add(
          _bisect((t) {
            final h = _moonHourAngle(t, lon);
            return h >= 0 ? h - 180 : h + 180;
          }, t0, t1),
        );
      }

      t0 = t1;
      alt0 = alt1;
      ha0 = ha1;
    }
    return MoonEvents(
      rises: rises,
      sets: sets,
      transits: transits,
      underfoot: under,
    );
  }

  /// 1–4 star rating from the moon phase: 4 near new or full moon, 1 near
  /// the quarters. [elongationDeg] is the moon's elongation from the sun.
  static int starsForElongation(double elongationDeg) {
    final e = elongationDeg % 360;
    final d = [e, (e - 180).abs(), 360 - e].reduce(math.min);
    // d: 0 at new/full, 90 at the quarters.
    if (d <= 25) return 4;
    if (d <= 50) return 3;
    if (d <= 72) return 2;
    return 1;
  }

  /// Solunar data for the local calendar day [year]-[month]-[day] at
  /// [lat]/[lon]. [utcOffset] is the location's offset from UTC; when null
  /// the device's offset at local noon is used.
  static SolunarDay forDay({
    required int year,
    required int month,
    required int day,
    required double lat,
    required double lon,
    Duration? utcOffset,
  }) {
    // Without a known location offset, or when the location's current
    // offset equals the phone's, use the phone's time zone rules so each
    // day gets the offset in effect then (daylight saving changes within
    // the 7-day outlook, and 23 or 25 hour days).
    final followsDevice =
        utcOffset == null || utcOffset == DateTime.now().timeZoneOffset;
    final DateTime start;
    final DateTime end;
    final Duration offset;
    if (followsDevice) {
      start = DateTime(year, month, day).toUtc();
      end = DateTime(year, month, day + 1).toUtc();
      offset = DateTime(year, month, day, 12).timeZoneOffset;
    } else {
      offset = utcOffset;
      start = DateTime.utc(year, month, day).subtract(offset);
      end = start.add(const Duration(days: 1));
    }

    // Look a little past the day so periods that straddle midnight count.
    final ev = moonEvents(
      start.subtract(const Duration(hours: 3)),
      end.add(const Duration(hours: 3)),
      lat,
      lon,
    );

    // sunTimes uses the UTC calendar date of its argument, so pass noon UTC
    // of the local date. Local noon itself falls on the previous or next
    // UTC date for offsets beyond +12 or below -11 (e.g. New Zealand).
    final sun = SunMoonCalc.sunTimes(DateTime.utc(year, month, day, 12), lat, lon);
    final sunEvents = [sun.sunrise, sun.sunset].whereType<DateTime>().toList();

    final periods = <SolunarPeriod>[];
    void add(SolunarCause cause, List<DateTime> centers, Duration half) {
      for (final c in centers) {
        final a = c.subtract(half);
        final b = c.add(half);
        if (!b.isAfter(start) || !a.isBefore(end)) continue;
        final near = sunEvents.any(
          (s) =>
              a.isBefore(s.add(sunOverlapMargin)) &&
              b.isAfter(s.subtract(sunOverlapMargin)),
        );
        periods.add(
          SolunarPeriod(
            cause: cause,
            center: c,
            start: a,
            end: b,
            nearSunEvent: near,
          ),
        );
      }
    }

    add(SolunarCause.moonOverhead, ev.transits, majorHalfLength);
    add(SolunarCause.moonUnderfoot, ev.underfoot, majorHalfLength);
    add(SolunarCause.moonrise, ev.rises, minorHalfLength);
    add(SolunarCause.moonset, ev.sets, minorHalfLength);
    periods.sort((x, y) => x.start.compareTo(y.start));

    bool inDay(DateTime t) => !t.isBefore(start) && t.isBefore(end);
    final noon = start.add(const Duration(hours: 12));
    final moon = AstronomyEngine.moonPhase(noon);

    return SolunarDay(
      date: DateTime(year, month, day),
      dayStartUtc: start,
      dayEndUtc: end,
      utcOffset: offset,
      periods: periods,
      moonrises: ev.rises.where(inDay).toList(),
      moonsets: ev.sets.where(inDay).toList(),
      moonTransits: ev.transits.where(inDay).toList(),
      moonUnderfoot: ev.underfoot.where(inDay).toList(),
      sun: sun,
      moon: moon,
      stars: starsForElongation(moon.elongationDeg),
      followsDeviceZone: followsDevice,
    );
  }

  /// [count] days starting at the local day of [firstDay] (a local date).
  static List<SolunarDay> outlook({
    required DateTime firstDay,
    required double lat,
    required double lon,
    Duration? utcOffset,
    int count = 7,
  }) => [
    for (var i = 0; i < count; i++)
      forDay(
        year: firstDay.year,
        month: firstDay.month,
        day: firstDay.day + i,
        lat: lat,
        lon: lon,
        utcOffset: utcOffset,
      ),
  ];
}
