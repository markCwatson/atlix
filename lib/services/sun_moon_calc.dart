import 'dart:math' as math;

/// Whether the sun stays above or below the sunrise/sunset horizon all day.
enum PolarCondition { polarDay, polarNight }

/// Sun event times for one day at one place. All times are UTC; call
/// `toLocal()` to display. A time is null when the sun never reaches that
/// altitude that day (polar day / polar night / high-latitude summer).
class SunTimes {
  final DateTime solarNoon;
  final DateTime? sunrise;
  final DateTime? sunset;

  /// Civil twilight: sun 6° below the horizon ("first light" / "last light").
  final DateTime? civilDawn;
  final DateTime? civilDusk;

  /// Morning golden hour runs from sunrise until the sun is 6° up.
  final DateTime? goldenHourMorningEnd;

  /// Evening golden hour runs from the sun at 6° until sunset.
  final DateTime? goldenHourEveningStart;

  /// Set when the sun never rises or never sets on this day.
  final PolarCondition? polar;

  const SunTimes({
    required this.solarNoon,
    this.sunrise,
    this.sunset,
    this.civilDawn,
    this.civilDusk,
    this.goldenHourMorningEnd,
    this.goldenHourEveningStart,
    this.polar,
  });

  DateTime? get goldenHourMorningStart => sunrise;
  DateTime? get goldenHourEveningEnd => sunset;

  /// Daylight length, or null when there is no sunrise/sunset that day.
  Duration? get dayLength =>
      sunrise != null && sunset != null ? sunset!.difference(sunrise!) : null;
}

/// Moon phase names, in cycle order starting at new moon.
enum MoonPhase {
  newMoon('New Moon'),
  waxingCrescent('Waxing Crescent'),
  firstQuarter('First Quarter'),
  waxingGibbous('Waxing Gibbous'),
  fullMoon('Full Moon'),
  waningGibbous('Waning Gibbous'),
  lastQuarter('Last Quarter'),
  waningCrescent('Waning Crescent');

  final String label;
  const MoonPhase(this.label);

  /// Phase name for a cycle fraction (0 = new, 0.25 = first quarter,
  /// 0.5 = full, 0.75 = last quarter). Each name covers 1/8 of the cycle,
  /// centred on its exact phase.
  static MoonPhase fromCycle(double cycle) {
    final c = cycle - cycle.floorToDouble(); // wrap into [0, 1)
    return MoonPhase.values[((c * 8) + 0.5).floor() % 8];
  }
}

class MoonInfo {
  /// Position in the synodic cycle, 0–1 (0 = new, 0.5 = full).
  final double cycle;

  /// Illuminated fraction of the disc, 0–1.
  final double illumination;

  const MoonInfo({required this.cycle, required this.illumination});

  MoonPhase get phase => MoonPhase.fromCycle(cycle);

  /// Whole-number percent lit, 0–100.
  int get illuminationPercent => (illumination * 100).round().clamp(0, 100);

  bool get isWaxing => cycle > 0 && cycle < 0.5;
}

/// Offline sun and moon calculations (pure Dart, no network).
///
/// Based on the Astronomy Answers formulas popularised by SunCalc
/// (V. Agafonkin, BSD-2). Accuracy is about a minute for sun times at
/// mid-latitudes and about 1% for moon illumination — plenty for planning.
class SunMoonCalc {
  const SunMoonCalc._();

  static const _rad = math.pi / 180;
  static const _dayMs = 86400000;
  static const _j1970 = 2440588.0;
  static const _j2000 = 2451545.0;
  static const _j0 = 0.0009;
  static const _obliquity = _rad * 23.4397;

  /// Altitudes (degrees) that define each event.
  static const sunriseAltitude = -0.833; // refraction + solar disc radius
  static const civilTwilightAltitude = -6.0;
  static const goldenHourAltitude = 6.0;

  /// Sun times for the calendar day [date] (year/month/day only) at
  /// [lat]/[lng]. The day is the local solar day at that longitude, so the
  /// result doesn't depend on the device's time zone.
  static SunTimes sunTimes(DateTime date, double lat, double lng) {
    final lw = _rad * -lng;
    final phi = _rad * lat.clamp(-90.0, 90.0);

    // Local solar noon (approx.) of the requested calendar day, as an instant.
    final noonGuess = DateTime.utc(
      date.year,
      date.month,
      date.day,
      12,
    ).subtract(Duration(milliseconds: (lng / 15 * 3600000).round()));
    final d = _toDays(noonGuess);
    final n = (d - _j0 - lw / (2 * math.pi)).roundToDouble();
    final ds = _approxTransit(0, lw, n);
    final m = _solarMeanAnomaly(ds);
    final l = _eclipticLongitude(m);
    final dec = _declination(l, 0);
    final jNoon = _solarTransitJ(ds, m, l);

    ({DateTime? rise, DateTime? set}) at(double altitudeDeg) {
      final w = _hourAngle(_rad * altitudeDeg, phi, dec);
      if (w == null) return (rise: null, set: null);
      final jSet = _solarTransitJ(_approxTransit(w, lw, n), m, l);
      final jRise = jNoon - (jSet - jNoon);
      return (rise: _fromJulian(jRise), set: _fromJulian(jSet));
    }

    final horizon = at(sunriseAltitude);
    final civil = at(civilTwilightAltitude);
    final golden = at(goldenHourAltitude);

    PolarCondition? polar;
    if (horizon.rise == null) {
      final noonAltitude = math.asin(
        (math.sin(phi) * math.sin(dec) + math.cos(phi) * math.cos(dec)).clamp(
          -1.0,
          1.0,
        ),
      );
      polar = noonAltitude > _rad * sunriseAltitude
          ? PolarCondition.polarDay
          : PolarCondition.polarNight;
    }

    return SunTimes(
      solarNoon: _fromJulian(jNoon),
      sunrise: horizon.rise,
      sunset: horizon.set,
      civilDawn: civil.rise,
      civilDusk: civil.set,
      // Golden hour needs both a sunrise and the sun climbing past 6°.
      goldenHourMorningEnd: horizon.rise != null ? golden.rise : null,
      goldenHourEveningStart: horizon.set != null ? golden.set : null,
      polar: polar,
    );
  }

  /// Moon phase and illumination at the instant [time].
  static MoonInfo moon(DateTime time) {
    final d = _toDays(time.toUtc());
    final sm = _solarMeanAnomaly(d);
    final sl = _eclipticLongitude(sm);
    final sDec = _declination(sl, 0);
    final sRa = _rightAscension(sl, 0);

    final ml = _rad * (218.316 + 13.176396 * d);
    final mm = _rad * (134.963 + 13.064993 * d);
    final mf = _rad * (93.272 + 13.229350 * d);
    final lon = ml + _rad * 6.289 * math.sin(mm);
    final lat = _rad * 5.128 * math.sin(mf);
    final mDist = 385001 - 20905 * math.cos(mm); // km
    final mDec = _declination(lon, lat);
    final mRa = _rightAscension(lon, lat);

    const sDist = 149598000.0; // km
    final phi = math.acos(
      (math.sin(sDec) * math.sin(mDec) +
              math.cos(sDec) * math.cos(mDec) * math.cos(sRa - mRa))
          .clamp(-1.0, 1.0),
    );
    final inc = math.atan2(
      sDist * math.sin(phi),
      mDist - sDist * math.cos(phi),
    );
    final angle = math.atan2(
      math.cos(sDec) * math.sin(sRa - mRa),
      math.sin(sDec) * math.cos(mDec) -
          math.cos(sDec) * math.sin(mDec) * math.cos(sRa - mRa),
    );
    final illumination = (1 + math.cos(inc)) / 2;
    var cycle = 0.5 + 0.5 * inc * (angle < 0 ? -1 : 1) / math.pi;
    cycle = cycle - cycle.floorToDouble();
    return MoonInfo(cycle: cycle, illumination: illumination);
  }

  // ── Helpers ─────────────────────────────────────────────────────────

  static double _toDays(DateTime t) =>
      t.millisecondsSinceEpoch / _dayMs - 0.5 + _j1970 - _j2000;

  static DateTime _fromJulian(double j) => DateTime.fromMillisecondsSinceEpoch(
    ((j + 0.5 - _j1970) * _dayMs).round(),
    isUtc: true,
  );

  static double _solarMeanAnomaly(double d) =>
      _rad * (357.5291 + 0.98560028 * d);

  static double _eclipticLongitude(double m) {
    final c =
        _rad *
        (1.9148 * math.sin(m) +
            0.02 * math.sin(2 * m) +
            0.0003 * math.sin(3 * m));
    const perihelion = _rad * 102.9372;
    return m + c + perihelion + math.pi;
  }

  static double _declination(double l, double b) => math.asin(
    math.sin(b) * math.cos(_obliquity) +
        math.cos(b) * math.sin(_obliquity) * math.sin(l),
  );

  static double _rightAscension(double l, double b) => math.atan2(
    math.sin(l) * math.cos(_obliquity) - math.tan(b) * math.sin(_obliquity),
    math.cos(l),
  );

  static double _approxTransit(double ht, double lw, double n) =>
      _j0 + (ht + lw) / (2 * math.pi) + n;

  static double _solarTransitJ(double ds, double m, double l) =>
      _j2000 + ds + 0.0053 * math.sin(m) - 0.0069 * math.sin(2 * l);

  /// Hour angle for altitude [h], or null when the sun never reaches it.
  static double? _hourAngle(double h, double phi, double dec) {
    final denom = math.cos(phi) * math.cos(dec);
    if (denom.abs() < 1e-12) return null; // at a pole
    final x = (math.sin(h) - math.sin(phi) * math.sin(dec)) / denom;
    if (x.isNaN || x < -1 || x > 1) return null;
    return math.acos(x);
  }
}
