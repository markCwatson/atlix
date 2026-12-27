import 'dart:math' as math;

/// Celestial body identifiers for Solar System ephemeris calculations.
enum CelestialBody {
  sun('Sun'),
  moon('Moon'),
  mercury('Mercury'),
  venus('Venus'),
  mars('Mars'),
  jupiter('Jupiter'),
  saturn('Saturn');

  final String label;
  const CelestialBody(this.label);

  bool get isPlanet =>
      this != CelestialBody.sun && this != CelestialBody.moon;
}

/// Equatorial coordinates in degrees (Right Ascension 0–360°, Declination -90–+90°).
class EquatorialCoords {
  final double raDeg;
  final double decDeg;
  final double distanceAu;

  const EquatorialCoords({
    required this.raDeg,
    required this.decDeg,
    required this.distanceAu,
  });
}

/// Topocentric horizontal coordinates in degrees.
class HorizontalCoords {
  /// Azimuth clockwise from true North (0° = N, 90° = E, 180° = S, 270° = W).
  final double azimuthDeg;

  /// Apparent altitude above the horizon (includes atmospheric refraction).
  final double altitudeDeg;

  /// Geometric (airless) altitude above the horizon.
  final double trueAltitudeDeg;

  const HorizontalCoords({
    required this.azimuthDeg,
    required this.altitudeDeg,
    required this.trueAltitudeDeg,
  });
}

/// Full sky position for a celestial body at one instant and observer location.
class BodyPosition {
  final CelestialBody body;
  final EquatorialCoords equatorial;
  final HorizontalCoords horizontal;
  final double magnitude;

  const BodyPosition({
    required this.body,
    required this.equatorial,
    required this.horizontal,
    required this.magnitude,
  });
}

/// High-precision Moon phase and illumination info.
class MoonPhaseInfo {
  final double illuminatedFraction;
  int get illuminationPercent => (illuminatedFraction * 100).round().clamp(0, 100);
  final double phaseAngleDeg;
  final double elongationDeg;
  bool get isWaxing => elongationDeg > 0 && elongationDeg < 180;

  String get phaseName {
    final e = elongationDeg;
    if (e < 6.0 || e >= 354.0) return 'New Moon';
    if (e < 84.0) return 'Waxing Crescent';
    if (e < 96.0) return 'First Quarter';
    if (e < 174.0) return 'Waxing Gibbous';
    if (e < 186.0) return 'Full Moon';
    if (e < 264.0) return 'Waning Gibbous';
    if (e < 276.0) return 'Last Quarter';
    return 'Waning Crescent';
  }

  final double brightLimbAngleDeg;

  const MoonPhaseInfo({
    required this.illuminatedFraction,
    required this.phaseAngleDeg,
    required this.elongationDeg,
    required this.brightLimbAngleDeg,
  });
}

/// Rise, transit, and set times (all UTC) for any celestial object on a day.
class RiseTransitSet {
  final DateTime? rise;
  final double? riseAzimuthDeg;
  final DateTime? transit;
  final double? transitAltitudeDeg;
  final DateTime? set;
  final double? setAzimuthDeg;
  final bool alwaysUp;
  final bool alwaysDown;

  const RiseTransitSet({
    this.rise,
    this.riseAzimuthDeg,
    this.transit,
    this.transitAltitudeDeg,
    this.set,
    this.setAzimuthDeg,
    this.alwaysUp = false,
    this.alwaysDown = false,
  });
}

/// Complete twilight and sun event times for a local calendar day (all UTC).
class NightTwilightTimes {
  final DateTime? sunrise;
  final DateTime? sunset;
  final DateTime? civilDawn;
  final DateTime? civilDusk;
  final DateTime? nauticalDawn;
  final DateTime? nauticalDusk;
  final DateTime? astroDusk;
  final DateTime? astroDawn;

  const NightTwilightTimes({
    this.sunrise,
    this.sunset,
    this.civilDawn,
    this.civilDusk,
    this.nauticalDawn,
    this.nauticalDusk,
    this.astroDusk,
    this.astroDawn,
  });

  Duration? get trueDarknessDuration {
    if (astroDusk == null || astroDawn == null) return null;
    if (astroDawn!.isAfter(astroDusk!)) {
      return astroDawn!.difference(astroDusk!);
    }
    return null;
  }
}

/// High-precision astronomical engine (Meeus 2nd ed. + Standish JPL + ELP-2000/82).
class AstronomyEngine {
  const AstronomyEngine._();

  static const double deg2rad = math.pi / 180.0;
  static const double rad2deg = 180.0 / math.pi;
  static const double _auKm = 149597870.7;
  static const double _earthEqRadiusKm = 6378.137;
  static const double _earthFlattening = 1.0 / 298.257223563;
  static const double _lightTimeDaysPerAu = 0.0057755183;

  static double normDeg(double deg) {
    final r = deg % 360.0;
    return r < 0 ? r + 360.0 : r;
  }

  static double angleDiffDeg(double a, double b) {
    var d = (a - b) % 360.0;
    if (d > 180.0) d -= 360.0;
    if (d <= -180.0) d += 360.0;
    return d;
  }

  static double angularSeparationDeg(
    double az1Deg,
    double alt1Deg,
    double az2Deg,
    double alt2Deg,
  ) {
    final a1 = alt1Deg * deg2rad;
    final a2 = alt2Deg * deg2rad;
    final daz = (az1Deg - az2Deg) * deg2rad;
    final cosD = (math.sin(a1) * math.sin(a2) +
            math.cos(a1) * math.cos(a2) * math.cos(daz))
        .clamp(-1.0, 1.0);
    return math.acos(cosD) * rad2deg;
  }

  static String cardinalDirection(double azDeg) {
    const dirs = ['N', 'NNE', 'NE', 'ENE', 'E', 'ESE', 'SE', 'SSE',
                  'S', 'SSW', 'SW', 'WSW', 'W', 'WNW', 'NW', 'NNW'];
    final idx = ((normDeg(azDeg) + 11.25) / 22.5).floor() % 16;
    return dirs[idx];
  }

  static String cardinal8(double azDeg) {
    const dirs = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
    final idx = ((normDeg(azDeg) + 22.5) / 45.0).floor() % 8;
    return dirs[idx];
  }

  static double julianDateUtc(DateTime dt) {
    return dt.toUtc().millisecondsSinceEpoch / 86400000.0 + 2440587.5;
  }

  static double deltaTSeconds(double year) {
    if (year >= 2005 && year <= 2050) {
      final t = year - 2000.0;
      return 62.92 + 0.32217 * t + 0.005589 * t * t;
    }
    return 69.2;
  }

  static double julianDateTT(DateTime dt) {
    final u = dt.toUtc();
    final jdUtc = julianDateUtc(u);
    final yr = u.year + (u.month - 0.5) / 12.0;
    return jdUtc + deltaTSeconds(yr) / 86400.0;
  }

  static double julianCenturiesTT(DateTime dt) =>
      (julianDateTT(dt) - 2451545.0) / 36525.0;

  static ({double dPsiDeg, double dEpsDeg, double meanEpsDeg, double trueEpsDeg})
      nutationAndObliquity(double T) {
    final d = normDeg(297.85036 + 445267.111480 * T - 0.0019142 * T * T) * deg2rad;
    final m = normDeg(357.52772 + 35999.050340 * T - 0.0001603 * T * T) * deg2rad;
    final mp = normDeg(134.96298 + 477198.867398 * T + 0.0086972 * T * T) * deg2rad;
    final f = normDeg(93.27191 + 483202.017538 * T - 0.0036825 * T * T) * deg2rad;
    final om = normDeg(125.04452 - 1934.136261 * T + 0.0020708 * T * T) * deg2rad;

    const terms = <List<double>>[
      [0, 0, 0, 0, 1, -171996, -174.2, 92025, 8.9],
      [-2, 0, 0, 2, 2, -13187, -1.6, 5736, -3.1],
      [0, 0, 0, 2, 2, -2274, -0.2, 977, -0.5],
      [0, 0, 0, 0, 2, 2062, 0.2, -895, 0.5],
      [0, 1, 0, 0, 0, 1426, -3.4, 54, -0.1],
      [0, 0, 1, 0, 0, 712, 0.1, -7, 0.0],
      [-2, 1, 0, 2, 2, -517, 1.2, 224, -0.6],
      [0, 0, 0, 2, 1, -386, -0.4, 200, 0.0],
      [0, 0, 1, 2, 2, -301, 0.0, 129, -0.1],
      [-2, -1, 0, 2, 2, 217, -0.5, -95, 0.3],
      [-2, 0, 1, 0, 0, -158, 0.0, 0, 0.0],
      [-2, 0, 0, 2, 1, 129, 0.1, -70, 0.0],
      [0, 0, -1, 2, 2, 123, 0.0, -53, 0.0],
      [2, 0, 0, 0, 0, 63, 0.0, 0, 0.0],
      [0, 0, 1, 0, 1, 63, 0.1, -33, 0.0],
      [2, 0, -1, 2, 2, -59, 0.0, 26, 0.0],
      [0, 0, -1, 0, 1, -58, -0.1, 32, 0.0],
      [0, 0, 1, 2, 1, -51, 0.0, 27, 0.0],
      [-2, 0, 2, 0, 0, 48, 0.0, 0, 0.0],
      [0, 0, -2, 2, 1, 46, 0.0, -24, 0.0],
    ];

    var dPsi = 0.0;
    var dEps = 0.0;
    for (final row in terms) {
      final arg = row[0] * d + row[1] * m + row[2] * mp + row[3] * f + row[4] * om;
      dPsi += (row[5] + row[6] * T) * math.sin(arg);
      dEps += (row[7] + row[8] * T) * math.cos(arg);
    }
    final dPsiDeg = dPsi * 0.0001 / 3600.0;
    final dEpsDeg = dEps * 0.0001 / 3600.0;
    final meanEpsDeg =
        23.4392911111 -
        (46.8150 * T + 0.00059 * T * T - 0.001813 * T * T * T) / 3600.0;
    return (
      dPsiDeg: dPsiDeg,
      dEpsDeg: dEpsDeg,
      meanEpsDeg: meanEpsDeg,
      trueEpsDeg: meanEpsDeg + dEpsDeg,
    );
  }

  static double gastDeg(DateTime dt) {
    final jdUtc = julianDateUtc(dt);
    final tUt = (jdUtc - 2451545.0) / 36525.0;
    final gmst = normDeg(
      280.46061837 +
          360.98564736629 * (jdUtc - 2451545.0) +
          0.000387933 * tUt * tUt -
          tUt * tUt * tUt / 38710000.0,
    );
    final nut = nutationAndObliquity(julianCenturiesTT(dt));
    final eqEquinox = nut.dPsiDeg * math.cos(nut.trueEpsDeg * deg2rad);
    return normDeg(gmst + eqEquinox);
  }

  static double atmosphericRefractionDeg(double trueAltDeg) {
    if (trueAltDeg < -1.0) return 0.0;
    final rArcmin =
        1.02 / math.tan((trueAltDeg + 10.3 / (trueAltDeg + 5.11)) * deg2rad);
    final rDeg = rArcmin / 60.0;
    return rDeg > 0 ? rDeg : 0.0;
  }

  static HorizontalCoords equatorialToHorizontal({
    required double raDeg,
    required double decDeg,
    required DateTime utc,
    required double latDeg,
    required double lonDeg,
    bool applyRefraction = true,
  }) {
    final lst = normDeg(gastDeg(utc) + lonDeg);
    final haRad = angleDiffDeg(lst, raDeg) * deg2rad;
    final latRad = latDeg * deg2rad;
    final decRad = decDeg * deg2rad;

    final sinAlt =
        math.sin(latRad) * math.sin(decRad) +
        math.cos(latRad) * math.cos(decRad) * math.cos(haRad);
    final trueAltDeg = math.asin(sinAlt.clamp(-1.0, 1.0)) * rad2deg;

    final y = -math.sin(haRad) * math.cos(decRad);
    final x =
        math.sin(decRad) * math.cos(latRad) -
        math.cos(decRad) * math.sin(latRad) * math.cos(haRad);
    final azDeg = normDeg(math.atan2(y, x) * rad2deg);

    final appAltDeg = applyRefraction
        ? trueAltDeg + atmosphericRefractionDeg(trueAltDeg)
        : trueAltDeg;

    return HorizontalCoords(
      azimuthDeg: azDeg,
      altitudeDeg: appAltDeg,
      trueAltitudeDeg: trueAltDeg,
    );
  }

  static EquatorialCoords precessJ2000ToApparent({
    required double raJ2000Deg,
    required double decJ2000Deg,
    required DateTime utc,
    double pmRaArcsecYr = 0.0,
    double pmDecArcsecYr = 0.0,
  }) {
    final T = julianCenturiesTT(utc);
    final years = T * 100.0;

    final dec0 = decJ2000Deg + (pmDecArcsecYr * years) / 3600.0;
    final cosDec = math.cos(decJ2000Deg * deg2rad);
    final ra0 = raJ2000Deg +
        (cosDec.abs() > 1e-6 ? (pmRaArcsecYr * years) / (3600.0 * cosDec) : 0.0);

    final zeta = (2306.2181 * T + 0.30188 * T * T + 0.017998 * T * T * T) / 3600.0 * deg2rad;
    final z = (2306.2181 * T + 1.09468 * T * T + 0.018203 * T * T * T) / 3600.0 * deg2rad;
    final theta = (2004.3109 * T - 0.42665 * T * T - 0.041833 * T * T * T) / 3600.0 * deg2rad;

    final a0 = ra0 * deg2rad;
    final d0 = dec0 * deg2rad;
    final a = math.cos(d0) * math.sin(a0 + zeta);
    final b =
        math.cos(theta) * math.cos(d0) * math.cos(a0 + zeta) -
        math.sin(theta) * math.sin(d0);
    final c =
        math.sin(theta) * math.cos(d0) * math.cos(a0 + zeta) +
        math.cos(theta) * math.sin(d0);

    var raDeg = normDeg((math.atan2(a, b) + z) * rad2deg);
    var decDeg = math.asin(c.clamp(-1.0, 1.0)) * rad2deg;

    final nut = nutationAndObliquity(T);
    final eps = nut.trueEpsDeg * deg2rad;
    final raRad = raDeg * deg2rad;
    final decRad = decDeg * deg2rad;
    final dRa =
        (math.cos(eps) + math.sin(eps) * math.sin(raRad) * math.tan(decRad)) *
            nut.dPsiDeg -
        (math.cos(raRad) * math.tan(decRad)) * nut.dEpsDeg;
    final dDec =
        (math.sin(eps) * math.cos(raRad)) * nut.dPsiDeg +
        math.sin(raRad) * nut.dEpsDeg;

    final sunLon = _sunApparentLongitudeDeg(T) * deg2rad;
    const kappaDeg = 20.49552 / 3600.0;
    final cosD = math.cos(decRad);
    if (cosD.abs() > 1e-6) {
      final abRa = -kappaDeg *
          (math.cos(raRad) * math.cos(sunLon) * math.cos(eps) +
              math.sin(raRad) * math.sin(sunLon)) /
          cosD;
      final abDec = -kappaDeg *
          (math.cos(sunLon) *
                  math.cos(eps) *
                  (math.tan(eps) * cosD - math.sin(raRad) * math.sin(decRad)) +
              math.cos(raRad) * math.sin(decRad) * math.sin(sunLon));
      raDeg = normDeg(raDeg + dRa + abRa);
      decDeg = (decDeg + dDec + abDec).clamp(-90.0, 90.0);
    } else {
      raDeg = normDeg(raDeg + dRa);
      decDeg = (decDeg + dDec).clamp(-90.0, 90.0);
    }

    return EquatorialCoords(raDeg: raDeg, decDeg: decDeg, distanceAu: 1e6);
  }

  static HorizontalCoords starPosition({
    required double raJ2000Deg,
    required double decJ2000Deg,
    required DateTime utc,
    required double latDeg,
    required double lonDeg,
    double pmRaArcsecYr = 0.0,
    double pmDecArcsecYr = 0.0,
    bool applyRefraction = true,
  }) {
    final eq = precessJ2000ToApparent(
      raJ2000Deg: raJ2000Deg,
      decJ2000Deg: decJ2000Deg,
      utc: utc,
      pmRaArcsecYr: pmRaArcsecYr,
      pmDecArcsecYr: pmDecArcsecYr,
    );
    return equatorialToHorizontal(
      raDeg: eq.raDeg,
      decDeg: eq.decDeg,
      utc: utc,
      latDeg: latDeg,
      lonDeg: lonDeg,
      applyRefraction: applyRefraction,
    );
  }

  static double _sunApparentLongitudeDeg(double T) {
    final l0 = normDeg(280.46646 + 36000.76983 * T + 0.0003032 * T * T);
    final m = normDeg(357.52911 + 35999.05029 * T - 0.0001537 * T * T) * deg2rad;
    final c =
        (1.914602 - 0.004817 * T - 0.000014 * T * T) * math.sin(m) +
        (0.019993 - 0.000101 * T) * math.sin(2 * m) +
        0.000289 * math.sin(3 * m);
    final sunTrueLon = l0 + c;
    final om = (125.04 - 1934.136 * T) * deg2rad;
    return normDeg(sunTrueLon - 0.00569 - 0.00478 * math.sin(om));
  }

  static EquatorialCoords sunEquatorial(DateTime utc) {
    final T = julianCenturiesTT(utc);
    final l0 = normDeg(280.46646 + 36000.76983 * T + 0.0003032 * T * T);
    final mDeg = normDeg(357.52911 + 35999.05029 * T - 0.0001537 * T * T);
    final m = mDeg * deg2rad;
    final e = 0.016708634 - 0.000042037 * T - 0.0000001267 * T * T;
    final c =
        (1.914602 - 0.004817 * T - 0.000014 * T * T) * math.sin(m) +
        (0.019993 - 0.000101 * T) * math.sin(2 * m) +
        0.000289 * math.sin(3 * m);
    final trueLon = l0 + c;
    final trueAnom = (mDeg + c) * deg2rad;
    final rAu = (1.000001018 * (1 - e * e)) / (1 + e * math.cos(trueAnom));

    final om = (125.04 - 1934.136 * T) * deg2rad;
    final appLon = (trueLon - 0.00569 - 0.00478 * math.sin(om)) * deg2rad;
    final nut = nutationAndObliquity(T);
    final eps = (nut.meanEpsDeg + 0.00256 * math.cos(om)) * deg2rad;

    final raDeg = normDeg(
      math.atan2(math.cos(eps) * math.sin(appLon), math.cos(appLon)) * rad2deg,
    );
    final decDeg = math.asin((math.sin(eps) * math.sin(appLon)).clamp(-1.0, 1.0)) * rad2deg;
    return EquatorialCoords(raDeg: raDeg, decDeg: decDeg, distanceAu: rAu);
  }

  static const List<List<int>> _moonLonDistTerms = [
    [0, 0, 1, 0, 6288774, -20905355],
    [2, 0, -1, 0, 1274027, -3699111],
    [2, 0, 0, 0, 658314, -2955968],
    [0, 0, 2, 0, 213618, -569925],
    [0, 1, 0, 0, -185116, 48888],
    [0, 0, 0, 2, -114332, -3149],
    [2, 0, -2, 0, 58793, 246158],
    [2, -1, -1, 0, 57066, -152138],
    [2, 0, 1, 0, 53322, -170733],
    [2, -1, 0, 0, 45758, -204586],
    [0, 1, -1, 0, -40923, -129620],
    [1, 0, 0, 0, -34720, 108743],
    [0, 1, 1, 0, -30383, 104755],
    [2, 0, 0, -2, 15327, 10321],
    [0, 0, 1, 2, -12528, 0],
    [0, 0, 1, -2, 10980, 79661],
    [4, 0, -1, 0, 10675, -34782],
    [0, 0, 3, 0, 10034, -23210],
    [4, 0, -2, 0, 8548, -21636],
    [2, 1, -1, 0, -7888, 24208],
    [2, 1, 0, 0, -6766, 30824],
    [1, 0, -1, 0, -5163, -8379],
    [1, 1, 0, 0, 4987, -16675],
    [2, -1, 1, 0, 4036, -12831],
    [2, 0, 2, 0, 3994, -10445],
    [4, 0, 0, 0, 3861, -11650],
    [2, 0, -3, 0, 3665, 14403],
    [0, 1, -2, 0, -2689, -7003],
    [2, 0, -1, 2, -2602, 0],
    [2, -1, -2, 0, 2390, 10056],
    [1, 0, 1, 0, -2348, 6322],
    [2, -2, 0, 0, 2236, -9884],
    [0, 1, 2, 0, -2120, 5751],
    [0, 2, 0, 0, -2069, 0],
    [2, -2, -1, 0, 2048, -4950],
    [2, 0, 1, -2, -1773, 4130],
    [2, 0, 0, 2, -1595, 0],
    [4, -1, -1, 0, 1215, -3958],
    [0, 0, 2, 2, -1110, 0],
    [3, 0, -1, 0, -892, 3258],
    [2, 1, 1, 0, -810, 2616],
    [4, -1, -2, 0, 759, -1897],
    [0, 2, -1, 0, -713, -2117],
    [2, 2, -1, 0, -700, 2354],
    [2, 1, -2, 0, 691, 0],
    [2, -1, 0, -2, 596, 0],
    [4, 0, 1, 0, 549, -1423],
    [0, 0, 4, 0, 537, -1117],
    [4, -1, 0, 0, 520, -1571],
    [1, 0, -2, 0, -487, -1739],
    [2, 1, 0, -2, -399, 0],
    [0, 0, 2, -2, -381, -4421],
    [1, 1, 1, 0, 351, 0],
    [3, 0, -2, 0, -340, 0],
    [4, 0, -3, 0, 330, 0],
    [2, -1, 2, 0, 327, 0],
    [0, 2, 1, 0, -323, 1165],
    [1, 1, -1, 0, 299, 0],
    [2, 0, 3, 0, 294, 0],
    [2, 0, -1, -2, 0, 8752],
  ];

  static const List<List<int>> _moonLatTerms = [
    [0, 0, 0, 1, 5128122],
    [0, 0, 1, 1, 280602],
    [0, 0, 1, -1, 277693],
    [2, 0, 0, -1, 173237],
    [2, 0, -1, 1, 55413],
    [2, 0, -1, -1, 46271],
    [2, 0, 0, 1, 32573],
    [0, 0, 2, 1, 17198],
    [2, 0, 1, -1, 9266],
    [0, 0, 2, -1, 8822],
    [2, -1, 0, -1, 8216],
    [2, 0, -2, -1, 4324],
    [2, 0, 1, 1, 4200],
    [2, 1, 0, -1, -3359],
    [2, -1, -1, 1, 2463],
    [2, -1, 0, 1, 2211],
    [2, -1, -1, -1, 2065],
    [0, 1, -1, -1, -1870],
    [4, 0, -1, -1, 1828],
    [0, 1, 0, 1, -1794],
    [0, 0, 0, 3, -1749],
    [0, 1, -1, 1, -1565],
    [1, 0, 0, 1, -1491],
    [0, 1, 1, 1, -1475],
    [0, 1, 1, -1, -1410],
    [0, 1, 0, -1, -1344],
    [1, 0, 0, -1, -1335],
    [0, 0, 3, 1, 1107],
    [4, 0, 0, -1, 1021],
    [4, 0, -1, 1, 833],
    [0, 0, 1, -3, 777],
    [4, 0, -2, 1, 671],
    [2, 0, 0, -3, 607],
    [2, 0, 2, -1, 596],
    [2, -1, 1, -1, 491],
    [2, 0, -2, 1, -451],
    [0, 0, 3, -1, 439],
    [2, 0, 2, 1, 422],
    [2, 0, -3, -1, 421],
    [2, 1, -1, 1, -366],
    [2, 1, 0, 1, -351],
    [4, 0, 0, 1, 331],
    [2, -1, 1, 1, 315],
    [2, -2, 0, -1, 302],
    [0, 0, 1, 3, -283],
    [2, 1, 1, -1, -229],
    [1, 1, 0, -1, 223],
    [1, 1, 0, 1, 223],
    [0, 1, -2, -1, -220],
    [2, 1, -1, -1, -220],
    [1, 0, 1, 1, -185],
    [2, -1, -2, -1, 181],
    [0, 1, 2, 1, -177],
    [4, 0, -2, -1, 176],
    [4, -1, -1, -1, 166],
    [1, 0, 1, -1, -164],
    [4, 0, 1, -1, 132],
    [1, 0, -1, -1, -119],
    [4, -1, 0, -1, 115],
    [2, -2, 0, 1, 107],
  ];

  static ({EquatorialCoords eq, double eclLonDeg, double distKm}) _moonGeocentric(
    DateTime utc,
  ) {
    final T = julianCenturiesTT(utc);
    final t2 = T * T;
    final t3 = t2 * T;
    final t4 = t3 * T;

    final lp = normDeg(
      218.3164477 +
          481267.88123421 * T -
          0.0015786 * t2 +
          t3 / 538841.0 -
          t4 / 65194000.0,
    );
    final d = normDeg(
      297.8501921 +
          445267.1114034 * T -
          0.0018819 * t2 +
          t3 / 545868.0 -
          t4 / 113065000.0,
    ) * deg2rad;
    final m = normDeg(
      357.5291092 + 35999.0502909 * T - 0.0001536 * t2 + t3 / 24490000.0,
    ) * deg2rad;
    final mp = normDeg(
      134.9633964 +
          477198.8675055 * T +
          0.0087414 * t2 +
          t3 / 69699.0 -
          t4 / 14712000.0,
    ) * deg2rad;
    final f = normDeg(
      93.2720950 +
          483202.0175233 * T -
          0.0036539 * t2 -
          t3 / 3526000.0 +
          t4 / 863310000.0,
    ) * deg2rad;

    final a1 = normDeg(119.75 + 131.849 * T) * deg2rad;
    final a2 = normDeg(53.09 + 479264.290 * T) * deg2rad;
    final a3 = normDeg(313.45 + 481266.484 * T) * deg2rad;
    final e = 1.0 - 0.002516 * T - 0.0000074 * t2;
    final e2 = e * e;

    var sumL = 0.0;
    var sumR = 0.0;
    for (final row in _moonLonDistTerms) {
      final arg = row[0] * d + row[1] * m + row[2] * mp + row[3] * f;
      final absM = row[1].abs();
      final eFactor = absM == 1 ? e : (absM == 2 ? e2 : 1.0);
      if (row[4] != 0) sumL += row[4] * eFactor * math.sin(arg);
      if (row[5] != 0) sumR += row[5] * eFactor * math.cos(arg);
    }
    sumL += 3958.0 * math.sin(a1) +
        1962.0 * math.sin(lp * deg2rad - f) +
        318.0 * math.sin(a2);

    var sumB = 0.0;
    for (final row in _moonLatTerms) {
      final arg = row[0] * d + row[1] * m + row[2] * mp + row[3] * f;
      final absM = row[1].abs();
      final eFactor = absM == 1 ? e : (absM == 2 ? e2 : 1.0);
      sumB += row[4] * eFactor * math.sin(arg);
    }
    sumB += -2235.0 * math.sin(lp * deg2rad) +
        382.0 * math.sin(a3) +
        175.0 * math.sin(a1 - f) +
        175.0 * math.sin(a1 + f) +
        127.0 * math.sin(lp * deg2rad - mp) -
        115.0 * math.sin(lp * deg2rad + mp);

    final nut = nutationAndObliquity(T);
    final lambdaDeg = normDeg(lp + sumL / 1000000.0 + nut.dPsiDeg);
    final betaDeg = sumB / 1000000.0;
    final distKm = 385000.56 + sumR / 1000.0;

    final lam = lambdaDeg * deg2rad;
    final bet = betaDeg * deg2rad;
    final eps = nut.trueEpsDeg * deg2rad;

    final raDeg = normDeg(
      math.atan2(
            math.sin(lam) * math.cos(eps) - math.tan(bet) * math.sin(eps),
            math.cos(lam),
          ) *
          rad2deg,
    );
    final decDeg =
        math.asin(
          (math.sin(bet) * math.cos(eps) +
                  math.cos(bet) * math.sin(eps) * math.sin(lam))
              .clamp(-1.0, 1.0),
        ) *
        rad2deg;

    return (
      eq: EquatorialCoords(
        raDeg: raDeg,
        decDeg: decDeg,
        distanceAu: distKm / _auKm,
      ),
      eclLonDeg: lambdaDeg,
      distKm: distKm,
    );
  }

  static EquatorialCoords applyTopocentricParallax({
    required EquatorialCoords geocentric,
    required DateTime utc,
    required double latDeg,
    required double lonDeg,
    double elevationMeters = 0.0,
  }) {
    final latRad = latDeg * deg2rad;
    const bOverA = 1.0 - _earthFlattening;
    final u = math.atan(bOverA * math.tan(latRad));
    final hOverA = elevationMeters / (_earthEqRadiusKm * 1000.0);
    final rhoSinPhi = bOverA * math.sin(u) + hOverA * math.sin(latRad);
    final rhoCosPhi = math.cos(u) + hOverA * math.cos(latRad);

    final sinPi = (_earthEqRadiusKm / (geocentric.distanceAu * _auKm)).clamp(0.0, 0.99);
    final lst = normDeg(gastDeg(utc) + lonDeg);
    final haRad = angleDiffDeg(lst, geocentric.raDeg) * deg2rad;
    final decRad = geocentric.decDeg * deg2rad;

    final dAlphaRad = math.atan2(
      -rhoCosPhi * sinPi * math.sin(haRad),
      math.cos(decRad) - rhoCosPhi * sinPi * math.cos(haRad),
    );
    final topoRaDeg = normDeg(geocentric.raDeg + dAlphaRad * rad2deg);
    final topoDecDeg = math.atan2(
          (math.sin(decRad) - rhoSinPhi * sinPi) * math.cos(dAlphaRad),
          math.cos(decRad) - rhoCosPhi * sinPi * math.cos(haRad),
        ) *
        rad2deg;

    return EquatorialCoords(
      raDeg: topoRaDeg,
      decDeg: topoDecDeg,
      distanceAu: geocentric.distanceAu,
    );
  }

  static MoonPhaseInfo moonPhase(DateTime utc) {
    final sun = sunEquatorial(utc);
    final moonG = _moonGeocentric(utc);
    final moon = moonG.eq;

    final aS = sun.raDeg * deg2rad;
    final dS = sun.decDeg * deg2rad;
    final aM = moon.raDeg * deg2rad;
    final dM = moon.decDeg * deg2rad;

    final cosPsi = (math.sin(dS) * math.sin(dM) +
            math.cos(dS) * math.cos(dM) * math.cos(aS - aM))
        .clamp(-1.0, 1.0);
    final psi = math.acos(cosPsi);

    final rSunKm = sun.distanceAu * _auKm;
    final iRad = math.atan2(
      rSunKm * math.sin(psi),
      moonG.distKm - rSunKm * math.cos(psi),
    );
    final k = (1.0 + math.cos(iRad)) / 2.0;

    final T = julianCenturiesTT(utc);
    final sunLon = _sunApparentLongitudeDeg(T);
    final elongDeg = normDeg(moonG.eclLonDeg - sunLon);

    final chi = normDeg(
      math.atan2(
            math.cos(dS) * math.sin(aS - aM),
            math.sin(dS) * math.cos(dM) -
                math.cos(dS) * math.sin(dM) * math.cos(aS - aM),
          ) *
          rad2deg,
    );

    return MoonPhaseInfo(
      illuminatedFraction: k.clamp(0.0, 1.0),
      phaseAngleDeg: iRad * rad2deg,
      elongationDeg: elongDeg,
      brightLimbAngleDeg: chi,
    );
  }

  // Standish JPL 1800–2050 Keplerian Elements + Table 2a perturbations
  static const Map<String, List<double>> _jplElements = {
    'earth': [
      1.00000261, 0.00000562,
      0.01671123, -0.00004392,
      -0.00001531, -0.01294668,
      100.46457166, 35999.37244981,
      102.93768193, 0.32327364,
      0.0, 0.0,
      0.0, 0.0, 0.0, 0.0,
    ],
    'mercury': [
      0.38709927, 0.00000037,
      0.20563593, 0.00001906,
      7.00497902, -0.00594749,
      252.25032350, 149472.67411175,
      77.45779628, 0.16047689,
      48.33076593, -0.12534081,
      0.0, 0.0, 0.0, 0.0,
    ],
    'venus': [
      0.72333566, 0.00000390,
      0.00677672, -0.00004107,
      3.39467605, -0.00078890,
      181.97909950, 58517.81538729,
      131.60246718, 0.00268329,
      76.67984255, -0.27769418,
      0.0, 0.0, 0.0, 0.0,
    ],
    'mars': [
      1.52371034, 0.00001847,
      0.09339410, 0.00007882,
      1.84969142, -0.00813131,
      -4.55343205, 19140.30268499,
      -23.94362959, 0.44441088,
      49.55953891, -0.29257343,
      0.0, 0.0, 0.0, 0.0,
    ],
    'jupiter': [
      5.20288700, -0.00011607,
      0.04838624, -0.00013253,
      1.30439695, -0.00183714,
      34.39644051, 3034.74612775,
      14.72847983, 0.21252668,
      100.47390909, 0.20469106,
      -0.00012452, 0.06064060, -0.35635438, 38.35125000,
    ],
    'saturn': [
      9.53667594, -0.00125060,
      0.05386179, -0.00050991,
      2.48599187, 0.00193609,
      49.95424423, 1222.49362201,
      92.59887831, -0.41897216,
      113.66242448, -0.28867794,
      0.00025899, -0.13434469, 0.87320147, 38.35125000,
    ],
  };

  static ({double x, double y, double z, double r}) _heliocentricEclipticJ2000(
    String key,
    double T,
  ) {
    final el = _jplElements[key]!;
    final a = el[0] + el[1] * T;
    final e = el[2] + el[3] * T;
    final inc = (el[4] + el[5] * T) * deg2rad;
    final L = el[6] + el[7] * T;
    final wBar = el[8] + el[9] * T;
    final om = (el[10] + el[11] * T) * deg2rad;
    final w = (wBar - (el[10] + el[11] * T)) * deg2rad;

    var mDeg = L - wBar;
    final b = el[12];
    final c = el[13];
    final s = el[14];
    final f = el[15];
    if (f != 0.0) {
      mDeg += b * T * T + c * math.cos(f * T * deg2rad) + s * math.sin(f * T * deg2rad);
    }
    mDeg = normDeg(mDeg);
    if (mDeg > 180.0) mDeg -= 360.0;
    final M = mDeg * deg2rad;

    var E = M + e * math.sin(M);
    for (var i = 0; i < 8; i++) {
      final dE = (E - e * math.sin(E) - M) / (1.0 - e * math.cos(E));
      E -= dE;
      if (dE.abs() < 1e-12) break;
    }

    final xPrime = a * (math.cos(E) - e);
    final yPrime = a * math.sqrt(1.0 - e * e) * math.sin(E);

    final cosW = math.cos(w);
    final sinW = math.sin(w);
    final cosOm = math.cos(om);
    final sinOm = math.sin(om);
    final cosI = math.cos(inc);
    final sinI = math.sin(inc);

    final x =
        (cosW * cosOm - sinW * sinOm * cosI) * xPrime +
        (-sinW * cosOm - cosW * sinOm * cosI) * yPrime;
    final y =
        (cosW * sinOm + sinW * cosOm * cosI) * xPrime +
        (-sinW * sinOm + cosW * cosOm * cosI) * yPrime;
    final z = (sinW * sinI) * xPrime + (cosW * sinI) * yPrime;
    final r = math.sqrt(x * x + y * y + z * z);
    return (x: x, y: y, z: z, r: r);
  }

  static ({EquatorialCoords eq, double mag}) _planetApparent(
    CelestialBody body,
    DateTime utc,
  ) {
    final key = body.name;
    final T = julianCenturiesTT(utc);
    final earth = _heliocentricEclipticJ2000('earth', T);
    var p = _heliocentricEclipticJ2000(key, T);

    var dx = p.x - earth.x;
    var dy = p.y - earth.y;
    var dz = p.z - earth.z;
    var dist = math.sqrt(dx * dx + dy * dy + dz * dz);
    final tLight = T - (dist * _lightTimeDaysPerAu) / 36525.0;
    p = _heliocentricEclipticJ2000(key, tLight);
    dx = p.x - earth.x;
    dy = p.y - earth.y;
    dz = p.z - earth.z;
    dist = math.sqrt(dx * dx + dy * dy + dz * dz);

    const eps2000 = 23.4392911111 * deg2rad;
    final cosE = math.cos(eps2000);
    final sinE = math.sin(eps2000);
    final xEq = dx;
    final yEq = cosE * dy - sinE * dz;
    final zEq = sinE * dy + cosE * dz;

    final raJ2000 = normDeg(math.atan2(yEq, xEq) * rad2deg);
    final decJ2000 = math.atan2(zEq, math.sqrt(xEq * xEq + yEq * yEq)) * rad2deg;

    final app = precessJ2000ToApparent(
      raJ2000Deg: raJ2000,
      decJ2000Deg: decJ2000,
      utc: utc,
    );

    final cosPhase = ((p.r * p.r + dist * dist - earth.r * earth.r) /
            (2.0 * p.r * dist))
        .clamp(-1.0, 1.0);
    final iDeg = math.acos(cosPhase) * rad2deg;
    final distTerm = 5.0 * math.log(p.r * dist) / math.ln10;
    double mag;
    switch (body) {
      case CelestialBody.mercury:
        mag = -0.42 + distTerm + 0.0380 * iDeg - 0.000273 * iDeg * iDeg + 0.000002 * iDeg * iDeg * iDeg;
      case CelestialBody.venus:
        mag = -4.40 + distTerm + 0.0009 * iDeg + 0.000239 * iDeg * iDeg - 0.00000065 * iDeg * iDeg * iDeg;
      case CelestialBody.mars:
        mag = -1.52 + distTerm + 0.016 * iDeg;
      case CelestialBody.jupiter:
        mag = -9.40 + distTerm + 0.005 * iDeg;
      case CelestialBody.saturn:
        mag = -8.88 + distTerm + 0.044 * iDeg;
      case CelestialBody.sun:
        mag = -26.74;
      case CelestialBody.moon:
        mag = -12.7;
    }

    return (
      eq: EquatorialCoords(
        raDeg: app.raDeg,
        decDeg: app.decDeg,
        distanceAu: dist,
      ),
      mag: mag,
    );
  }

  static BodyPosition bodyPosition({
    required CelestialBody body,
    required DateTime utc,
    required double latDeg,
    required double lonDeg,
    bool applyRefraction = true,
  }) {
    EquatorialCoords eq;
    double mag;
    if (body == CelestialBody.sun) {
      eq = sunEquatorial(utc);
      mag = -26.74;
    } else if (body == CelestialBody.moon) {
      final moonG = _moonGeocentric(utc);
      eq = applyTopocentricParallax(
        geocentric: moonG.eq,
        utc: utc,
        latDeg: latDeg,
        lonDeg: lonDeg,
      );
      final phase = moonPhase(utc);
      mag = -12.7 + 2.5 * (1.0 - phase.illuminatedFraction);
    } else {
      final p = _planetApparent(body, utc);
      eq = p.eq;
      mag = p.mag;
    }

    final hor = equatorialToHorizontal(
      raDeg: eq.raDeg,
      decDeg: eq.decDeg,
      utc: utc,
      latDeg: latDeg,
      lonDeg: lonDeg,
      applyRefraction: applyRefraction,
    );

    return BodyPosition(
      body: body,
      equatorial: eq,
      horizontal: hor,
      magnitude: mag,
    );
  }

  static DateTime _bisectCrossing(
    double Function(DateTime utc) altFn,
    double targetAltDeg,
    DateTime t0,
    DateTime t1,
  ) {
    var lo = t0.millisecondsSinceEpoch;
    var hi = t1.millisecondsSinceEpoch;
    final fLo = altFn(DateTime.fromMillisecondsSinceEpoch(lo, isUtc: true)) - targetAltDeg;
    for (var i = 0; i < 20; i++) {
      final mid = (lo + hi) ~/ 2;
      final fMid = altFn(DateTime.fromMillisecondsSinceEpoch(mid, isUtc: true)) - targetAltDeg;
      if ((fLo >= 0 && fMid >= 0) || (fLo < 0 && fMid < 0)) {
        lo = mid;
      } else {
        hi = mid;
      }
      if (hi - lo <= 500) break;
    }
    return DateTime.fromMillisecondsSinceEpoch((lo + hi) ~/ 2, isUtc: true);
  }

  static ({List<DateTime> rises, List<DateTime> sets, DateTime? peakTime, double peakAlt})
      _findCrossings({
    required double Function(DateTime utc) altFn,
    required double targetAltDeg,
    required DateTime startUtc,
    required DateTime endUtc,
    int stepMinutes = 20,
  }) {
    final rises = <DateTime>[];
    final sets = <DateTime>[];
    var tPrev = startUtc;
    var aPrev = altFn(tPrev);
    var bestAlt = aPrev;
    var bestTime = tPrev;

    final step = Duration(minutes: stepMinutes);
    while (tPrev.isBefore(endUtc)) {
      var tNext = tPrev.add(step);
      if (tNext.isAfter(endUtc)) tNext = endUtc;
      final aNext = altFn(tNext);

      if (aNext > bestAlt) {
        bestAlt = aNext;
        bestTime = tNext;
      }

      final f0 = aPrev - targetAltDeg;
      final f1 = aNext - targetAltDeg;
      if (f0 < 0 && f1 >= 0) {
        rises.add(_bisectCrossing(altFn, targetAltDeg, tPrev, tNext));
      } else if (f0 >= 0 && f1 < 0) {
        sets.add(_bisectCrossing(altFn, targetAltDeg, tPrev, tNext));
      }

      tPrev = tNext;
      aPrev = aNext;
    }

    var lo = math.max(
      startUtc.millisecondsSinceEpoch,
      bestTime.millisecondsSinceEpoch - step.inMilliseconds,
    );
    var hi = math.min(
      endUtc.millisecondsSinceEpoch,
      bestTime.millisecondsSinceEpoch + step.inMilliseconds,
    );
    for (var i = 0; i < 18; i++) {
      final m1 = lo + ((hi - lo) * 0.382).round();
      final m2 = lo + ((hi - lo) * 0.618).round();
      final v1 = altFn(DateTime.fromMillisecondsSinceEpoch(m1, isUtc: true));
      final v2 = altFn(DateTime.fromMillisecondsSinceEpoch(m2, isUtc: true));
      if (v1 < v2) {
        lo = m1;
      } else {
        hi = m2;
      }
      if (hi - lo <= 1000) break;
    }
    final peakTime = DateTime.fromMillisecondsSinceEpoch((lo + hi) ~/ 2, isUtc: true);
    final peakAlt = altFn(peakTime);

    return (rises: rises, sets: sets, peakTime: peakTime, peakAlt: peakAlt);
  }

  static NightTwilightTimes twilightTimesForLocalDay({
    required DateTime localDayStartUtc,
    required double latDeg,
    required double lonDeg,
  }) {
    final start = localDayStartUtc.toUtc();
    final end = start.add(const Duration(hours: 24));
    double sunTrueAlt(DateTime t) => bodyPosition(
      body: CelestialBody.sun,
      utc: t,
      latDeg: latDeg,
      lonDeg: lonDeg,
      applyRefraction: false,
    ).horizontal.trueAltitudeDeg;

    final sunRS = _findCrossings(
      altFn: sunTrueAlt,
      targetAltDeg: -0.8333,
      startUtc: start,
      endUtc: end,
    );
    final civil = _findCrossings(
      altFn: sunTrueAlt,
      targetAltDeg: -6.0,
      startUtc: start,
      endUtc: end,
    );
    final nautical = _findCrossings(
      altFn: sunTrueAlt,
      targetAltDeg: -12.0,
      startUtc: start,
      endUtc: end,
    );
    final astro = _findCrossings(
      altFn: sunTrueAlt,
      targetAltDeg: -18.0,
      startUtc: start,
      endUtc: end,
    );

    DateTime? tonightAstroDawn;
    if (astro.sets.isNotEmpty) {
      final dusk = astro.sets.first;
      final nextMorning = _findCrossings(
        altFn: sunTrueAlt,
        targetAltDeg: -18.0,
        startUtc: dusk,
        endUtc: dusk.add(const Duration(hours: 18)),
      );
      if (nextMorning.rises.isNotEmpty) {
        tonightAstroDawn = nextMorning.rises.first;
      }
    } else if (astro.rises.isNotEmpty) {
      tonightAstroDawn = astro.rises.first;
    }

    return NightTwilightTimes(
      sunrise: sunRS.rises.isNotEmpty ? sunRS.rises.first : null,
      sunset: sunRS.sets.isNotEmpty ? sunRS.sets.first : null,
      civilDawn: civil.rises.isNotEmpty ? civil.rises.first : null,
      civilDusk: civil.sets.isNotEmpty ? civil.sets.first : null,
      nauticalDawn: nautical.rises.isNotEmpty ? nautical.rises.first : null,
      nauticalDusk: nautical.sets.isNotEmpty ? nautical.sets.first : null,
      astroDusk: astro.sets.isNotEmpty ? astro.sets.first : null,
      astroDawn: tonightAstroDawn,
    );
  }

  static RiseTransitSet riseTransitSet({
    required CelestialBody body,
    required DateTime windowStartUtc,
    required double latDeg,
    required double lonDeg,
  }) {
    final start = windowStartUtc.toUtc();
    final end = start.add(const Duration(hours: 24));
    final double targetAlt;
    if (body == CelestialBody.sun) {
      targetAlt = -0.8333;
    } else if (body == CelestialBody.moon) {
      targetAlt = -0.825;
    } else {
      targetAlt = -0.5667;
    }

    double altFn(DateTime t) => bodyPosition(
      body: body,
      utc: t,
      latDeg: latDeg,
      lonDeg: lonDeg,
      applyRefraction: false,
    ).horizontal.trueAltitudeDeg;

    final res = _findCrossings(
      altFn: altFn,
      targetAltDeg: targetAlt,
      startUtc: start,
      endUtc: end,
    );

    final rise = res.rises.isNotEmpty ? res.rises.first : null;
    final set = res.sets.isNotEmpty ? res.sets.first : null;
    final riseAz = rise != null
        ? bodyPosition(body: body, utc: rise, latDeg: latDeg, lonDeg: lonDeg)
            .horizontal
            .azimuthDeg
        : null;
    final setAz = set != null
        ? bodyPosition(body: body, utc: set, latDeg: latDeg, lonDeg: lonDeg)
            .horizontal
            .azimuthDeg
        : null;

    final startAlt = altFn(start);
    return RiseTransitSet(
      rise: rise,
      riseAzimuthDeg: riseAz,
      transit: res.peakTime,
      transitAltitudeDeg: res.peakAlt,
      set: set,
      setAzimuthDeg: setAz,
      alwaysUp: rise == null && set == null && startAlt >= targetAlt,
      alwaysDown: rise == null && set == null && startAlt < targetAlt,
    );
  }

  static RiseTransitSet starRiseTransitSet({
    required double raJ2000Deg,
    required double decJ2000Deg,
    required DateTime windowStartUtc,
    required double latDeg,
    required double lonDeg,
    double pmRaArcsecYr = 0.0,
    double pmDecArcsecYr = 0.0,
  }) {
    final start = windowStartUtc.toUtc();
    final end = start.add(const Duration(hours: 24));
    const targetAlt = -0.5667;

    double altFn(DateTime t) => starPosition(
      raJ2000Deg: raJ2000Deg,
      decJ2000Deg: decJ2000Deg,
      utc: t,
      latDeg: latDeg,
      lonDeg: lonDeg,
      pmRaArcsecYr: pmRaArcsecYr,
      pmDecArcsecYr: pmDecArcsecYr,
      applyRefraction: false,
    ).trueAltitudeDeg;

    final res = _findCrossings(
      altFn: altFn,
      targetAltDeg: targetAlt,
      startUtc: start,
      endUtc: end,
    );

    final rise = res.rises.isNotEmpty ? res.rises.first : null;
    final set = res.sets.isNotEmpty ? res.sets.first : null;
    final riseAz = rise != null
        ? starPosition(
            raJ2000Deg: raJ2000Deg,
            decJ2000Deg: decJ2000Deg,
            utc: rise,
            latDeg: latDeg,
            lonDeg: lonDeg,
            pmRaArcsecYr: pmRaArcsecYr,
            pmDecArcsecYr: pmDecArcsecYr,
          ).azimuthDeg
        : null;
    final setAz = set != null
        ? starPosition(
            raJ2000Deg: raJ2000Deg,
            decJ2000Deg: decJ2000Deg,
            utc: set,
            latDeg: latDeg,
            lonDeg: lonDeg,
            pmRaArcsecYr: pmRaArcsecYr,
            pmDecArcsecYr: pmDecArcsecYr,
          ).azimuthDeg
        : null;

    final startAlt = altFn(start);
    return RiseTransitSet(
      rise: rise,
      riseAzimuthDeg: riseAz,
      transit: res.peakTime,
      transitAltitudeDeg: res.peakAlt,
      set: set,
      setAzimuthDeg: setAz,
      alwaysUp: rise == null && set == null && startAlt >= targetAlt,
      alwaysDown: rise == null && set == null && startAlt < targetAlt,
    );
  }
}
