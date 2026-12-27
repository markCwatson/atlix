import 'dart:math' as math;

import 'astronomy_engine.dart';

/// Parsed Two-Line Element (TLE) set.
class Tle {
  final String name;
  final String line1;
  final String line2;
  final int satNum;
  final DateTime epochUtc;
  final double jdsatepoch;
  final double bstar;
  final double inclo; // rad
  final double nodeo; // rad
  final double ecco;
  final double argpo; // rad
  final double mo; // rad
  final double noKozai; // rad/min

  const Tle({
    required this.name,
    required this.line1,
    required this.line2,
    required this.satNum,
    required this.epochUtc,
    required this.jdsatepoch,
    required this.bstar,
    required this.inclo,
    required this.nodeo,
    required this.ecco,
    required this.argpo,
    required this.mo,
    required this.noKozai,
  });

  static double _parseTleExp(String s) {
    final trimmed = s.trim();
    if (trimmed.isEmpty) return 0.0;
    // Format like ' 10270-3' or '-11606-4' or ' 00000-0'
    final sign = trimmed.startsWith('-') ? -1.0 : 1.0;
    final body = (trimmed.startsWith('-') || trimmed.startsWith('+'))
        ? trimmed.substring(1)
        : trimmed;
    final idx = body.indexOf(RegExp(r'[+-]'));
    if (idx <= 0) return double.tryParse(trimmed) ?? 0.0;
    final mantissa = double.parse('0.${body.substring(0, idx)}');
    final exp = int.parse(body.substring(idx));
    return sign * mantissa * math.pow(10.0, exp);
  }

  /// Parses a 2-line or 3-line TLE block.
  static Tle? parse(String text) {
    final lines = text
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trimRight())
        .where((l) => l.trim().isNotEmpty)
        .toList();
    String name = 'ISS (ZARYA)';
    String? l1;
    String? l2;
    for (final l in lines) {
      if (l.startsWith('1 ') && l.length >= 68) {
        l1 = l;
      } else if (l.startsWith('2 ') && l.length >= 68) {
        l2 = l;
      } else if (l1 == null) {
        name = l.trim();
      }
    }
    if (l1 == null || l2 == null) return null;

    try {
      const deg2rad = math.pi / 180.0;
      const xpdotp = 1440.0 / (2.0 * math.pi);
      final satNum = int.parse(l1.substring(2, 7).trim());
      final epochYr2 = int.parse(l1.substring(18, 20).trim());
      final year = epochYr2 < 57 ? 2000 + epochYr2 : 1900 + epochYr2;
      final epochDays = double.parse(l1.substring(20, 32).trim());
      final bstar = _parseTleExp(l1.substring(53, 61));

      final inclo = double.parse(l2.substring(8, 16).trim()) * deg2rad;
      final nodeo = double.parse(l2.substring(17, 25).trim()) * deg2rad;
      final ecco = double.parse('0.${l2.substring(26, 33).trim()}');
      final argpo = double.parse(l2.substring(34, 42).trim()) * deg2rad;
      final mo = double.parse(l2.substring(43, 51).trim()) * deg2rad;
      final noRevPerDay = double.parse(l2.substring(52, 63).trim());
      final noKozai = noRevPerDay / xpdotp;

      // Jan 1 00:00 UTC + (epochDays - 1) days
      final jan1 = DateTime.utc(year, 1, 1);
      final ms = ((epochDays - 1.0) * 86400000.0).round();
      final epochUtc = jan1.add(Duration(milliseconds: ms));
      final jdsatepoch = AstronomyEngine.julianDateUtc(jan1) + (epochDays - 1.0);

      return Tle(
        name: name,
        line1: l1,
        line2: l2,
        satNum: satNum,
        epochUtc: epochUtc,
        jdsatepoch: jdsatepoch,
        bstar: bstar,
        inclo: inclo,
        nodeo: nodeo,
        ecco: ecco,
        argpo: argpo,
        mo: mo,
        noKozai: noKozai,
      );
    } catch (_) {
      return null;
    }
  }
}

/// TEME state vector (position in km, velocity in km/s).
class TemeState {
  final double rx, ry, rz;
  final double vx, vy, vz;
  const TemeState(this.rx, this.ry, this.rz, this.vx, this.vy, this.vz);
}

/// Topocentric satellite look angles and sunlit status.
class SatelliteLookAngles {
  final double azimuthDeg;
  final double elevationDeg;
  final double rangeKm;
  final bool sunlit;

  const SatelliteLookAngles({
    required this.azimuthDeg,
    required this.elevationDeg,
    required this.rangeKm,
    required this.sunlit,
  });
}

/// Vallado SGP4 near-Earth propagator (AIAA 2006-6753, WGS72 constants).
class Sgp4Propagator {
  // WGS72 constants (matching Vallado SGP4 verification suite)
  static const double _radiusearthkm = 6378.135;
  static const double _xke = 0.0743669161331734132; // 60 / sqrt(Re^3 / mu)
  static const double _j2 = 0.001082616;
  static const double _j3 = -0.00000253881;
  static const double _j4 = -0.00000165597;
  static const double _j3oj2 = _j3 / _j2;
  static const double _twoPi = 2.0 * math.pi;

  final Tle tle;
  late final double _noUnkozai;
  late final double _aodp;
  late final double _aycof;
  late final double _con41;
  late final double _cc1;
  late final double _cc4;
  late final double _cc5;
  late final double _d2;
  late final double _d3;
  late final double _d4;
  late final double _delmo;
  late final double _eta;
  late final double _argpdot;
  late final double _omgcof;
  late final double _sinmao;
  late final double _t2cof;
  late final double _t3cof;
  late final double _t4cof;
  late final double _t5cof;
  late final double _x1mth2;
  late final double _x7thm1;
  late final double _mdot;
  late final double _nodedot;
  late final double _xlcof;
  late final double _xmcof;
  late final double _nodecf;
  late final bool _isimp;

  Sgp4Propagator(this.tle) {
    _init();
  }

  void _init() {
    final inclo = tle.inclo;
    final ecco = tle.ecco;
    final argpo = tle.argpo;
    final mo = tle.mo;
    final bstar = tle.bstar;

    final ss = 78.0 / _radiusearthkm + 1.0;
    final qzms2t = math.pow((120.0 - 78.0) / _radiusearthkm, 4).toDouble();
    final x2o3 = 2.0 / 3.0;

    // Recover original mean motion (no_unkozai) and semimajor axis (aodp)
    final ak = math.pow(_xke / tle.noKozai, x2o3).toDouble();
    final d1 = 0.75 * _j2 * (3.0 * math.cos(inclo) * math.cos(inclo) - 1.0) /
        math.pow(1.0 - ecco * ecco, 1.5);
    var del = d1 / (ak * ak);
    final adel = ak * (1.0 - del * del - del * (1.0 / 3.0 + 134.0 * del * del / 81.0));
    del = d1 / (adel * adel);
    _noUnkozai = tle.noKozai / (1.0 + del);
    _aodp = math.pow(_xke / _noUnkozai, x2o3).toDouble();

    final cosio = math.cos(inclo);
    final cosio2 = cosio * cosio;
    final sinio = math.sin(inclo);
    final eccsq = ecco * ecco;
    final omeosq = 1.0 - eccsq;
    final rteosq = math.sqrt(omeosq);
    final perige = (_aodp * (1.0 - ecco) - 1.0) * _radiusearthkm;

    var sfour = ss;
    var qzms24 = qzms2t;
    if (perige < 156.0) {
      sfour = perige - 78.0;
      if (perige < 98.0) sfour = 20.0;
      qzms24 = math.pow((120.0 - sfour) / _radiusearthkm, 4).toDouble();
      sfour = sfour / _radiusearthkm + 1.0;
    }
    final pinvsq = 1.0 / (_aodp * _aodp * omeosq * omeosq);
    final tsi = 1.0 / (_aodp - sfour);
    _eta = _aodp * ecco * tsi;
    final etasq = _eta * _eta;
    final eeta = ecco * _eta;
    final psisq = (1.0 - etasq).abs();
    final coef = qzms24 * math.pow(tsi, 4);
    final coef1 = coef / math.pow(psisq, 3.5);
    final cc2 = coef1 *
        _noUnkozai *
        (_aodp * (1.0 + 1.5 * etasq + eeta * (4.0 + etasq)) +
            0.375 * _j2 * tsi / psisq * (3.0 * cosio2 - 1.0) * (8.0 + 3.0 * etasq * (8.0 + etasq)));
    _cc1 = bstar * cc2;
    var cc3 = 0.0;
    if (ecco > 1.0e-4) {
      cc3 = -2.0 * coef * tsi * _j3oj2 * _noUnkozai * sinio / ecco;
    }
    _x1mth2 = 1.0 - cosio2;
    _con41 = 3.0 * cosio2 - 1.0;
    _cc4 = 2.0 *
        _noUnkozai *
        coef1 *
        _aodp *
        omeosq *
        (_eta * (2.0 + 0.5 * etasq) +
            ecco * (0.5 + 2.0 * etasq) -
            _j2 * tsi / (_aodp * psisq) *
                (-3.0 * _con41 * (1.0 - 2.0 * eeta + etasq * (1.5 - 0.5 * eeta)) +
                    0.75 * _x1mth2 * (2.0 * etasq - eeta * (1.0 + etasq)) * math.cos(2.0 * argpo)));
    _cc5 = 2.0 * coef1 * _aodp * omeosq * (1.0 + 2.75 * (etasq + eeta) + eeta * etasq);

    final cosio4 = cosio2 * cosio2;
    final temp1 = 1.5 * _j2 * pinvsq * _noUnkozai;
    final temp2 = 0.5 * temp1 * _j2 * pinvsq;
    final temp3 = -0.46875 * _j4 * pinvsq * pinvsq * _noUnkozai;
    _mdot = _noUnkozai +
        0.5 * temp1 * rteosq * _con41 +
        0.0625 * temp2 * rteosq * (13.0 - 78.0 * cosio2 + 137.0 * cosio4);
    _argpdot = -0.5 * temp1 * (1.0 - 5.0 * cosio2) +
        0.0625 * temp2 * (7.0 - 114.0 * cosio2 + 395.0 * cosio4) +
        temp3 * (3.0 - 36.0 * cosio2 + 49.0 * cosio4);
    final xhdot1 = -temp1 * cosio;
    _nodedot = xhdot1 +
        (0.5 * temp2 * (4.0 - 19.0 * cosio2) + 2.0 * temp3 * (3.0 - 7.0 * cosio2)) * cosio;
    _omgcof = bstar * cc3 * math.cos(argpo);
    _xmcof = ecco > 1.0e-4 ? -x2o3 * coef * bstar / eeta : 0.0;
    _nodecf = 3.5 * omeosq * xhdot1 * _cc1;
    _t2cof = 1.5 * _cc1;
    _xlcof = (cosio + 1.0).abs() > 1.5e-12
        ? -0.25 * _j3oj2 * sinio * (3.0 + 5.0 * cosio) / (1.0 + cosio)
        : -0.25 * _j3oj2 * sinio * (3.0 + 5.0 * cosio) / 1.5e-12;
    _aycof = -0.5 * _j3oj2 * sinio;
    _delmo = math.pow(1.0 + _eta * math.cos(mo), 3).toDouble();
    _sinmao = math.sin(mo);
    _x7thm1 = 7.0 * cosio2 - 1.0;

    _isimp = (_aodp * (1.0 - ecco)) < (220.0 / _radiusearthkm + 1.0);
    if (!_isimp) {
      final cc1sq = _cc1 * _cc1;
      _d2 = 4.0 * _aodp * tsi * cc1sq;
      final temp = _d2 * tsi * _cc1 / 3.0;
      _d3 = (17.0 * _aodp + sfour) * temp;
      _d4 = 0.5 * temp * _aodp * tsi * (221.0 * _aodp + 31.0 * sfour) * _cc1;
      _t3cof = _d2 + 2.0 * cc1sq;
      _t4cof = 0.25 * (3.0 * _d3 + _cc1 * (12.0 * _d2 + 10.0 * cc1sq));
      _t5cof = 0.2 *
          (3.0 * _d4 +
              12.0 * _cc1 * _d3 +
              6.0 * _d2 * _d2 +
              15.0 * cc1sq * (2.0 * _d2 + cc1sq));
    } else {
      _d2 = 0.0;
      _d3 = 0.0;
      _d4 = 0.0;
      _t3cof = 0.0;
      _t4cof = 0.0;
      _t5cof = 0.0;
    }
  }

  /// Propagates to [tsinceMinutes] minutes since TLE epoch.
  TemeState? propagateMinutes(double tsinceMinutes) {
    final tsince = tsinceMinutes;
    final xmdf = tle.mo + _mdot * tsince;
    final argpdf = tle.argpo + _argpdot * tsince;
    final nodedf = tle.nodeo + _nodedot * tsince;
    var argpm = argpdf;
    var mm = xmdf;
    final t2 = tsince * tsince;
    final nodem = nodedf + _nodecf * t2;
    var tempa = 1.0 - _cc1 * tsince;
    var tempe = tle.bstar * _cc4 * tsince;
    var templ = _t2cof * t2;

    if (!_isimp) {
      final delomg = _omgcof * tsince;
      final delmtemp = 1.0 + _eta * math.cos(xmdf);
      final delm = _xmcof * (delmtemp * delmtemp * delmtemp - _delmo);
      final temp = delomg + delm;
      mm = xmdf + temp;
      argpm = argpdf - temp;
      final t3 = t2 * tsince;
      final t4 = t3 * tsince;
      tempa = tempa - _d2 * t2 - _d3 * t3 - _d4 * t4;
      tempe = tempe + tle.bstar * _cc5 * (math.sin(mm) - _sinmao);
      templ = templ + _t3cof * t3 + t4 * (_t4cof + tsince * _t5cof);
    }

    final am = math.pow(_xke / _noUnkozai, 2.0 / 3.0) * tempa * tempa;
    final nm = _xke / math.pow(am, 1.5);
    var em = tle.ecco - tempe;
    if (em >= 1.0 || em < -0.001) return null;
    if (em < 1.0e-6) em = 1.0e-6;
    mm = mm + _noUnkozai * templ;
    final xlm = mm + argpm + nodem;
    final nodemMod = nodem % _twoPi;
    final argpmMod = argpm % _twoPi;
    final mmMod = (xlm - argpmMod - nodemMod) % _twoPi;

    final sinim = math.sin(tle.inclo);
    final cosim = math.cos(tle.inclo);
    final axnl = em * math.cos(argpmMod);
    var temp = 1.0 / (am * (1.0 - em * em));
    final aynl = em * math.sin(argpmMod) + temp * _aycof;
    final xl = mmMod + argpmMod + nodemMod + temp * _xlcof * axnl;

    // Solve Kepler's equation for u = E + omega
    final u = (xl - nodemMod) % _twoPi;
    var eo1 = u;
    var sineo1 = 0.0;
    var coseo1 = 0.0;
    for (var i = 0; i < 10; i++) {
      sineo1 = math.sin(eo1);
      coseo1 = math.cos(eo1);
      final tem5 = (u - aynl * coseo1 + axnl * sineo1 - eo1) /
          (1.0 - coseo1 * axnl - sineo1 * aynl);
      final delta = tem5.clamp(-0.95, 0.95);
      eo1 += delta;
      if (delta.abs() < 1.0e-12) break;
    }

    // Short-period preliminary quantities
    final ecose = axnl * coseo1 + aynl * sineo1;
    final esine = axnl * sineo1 - aynl * coseo1;
    final el2 = axnl * axnl + aynl * aynl;
    final pl = am * (1.0 - el2);
    if (pl < 0.0) return null;
    final rl = am * (1.0 - ecose);
    final rdotl = math.sqrt(am) * esine / rl;
    final rvdotl = math.sqrt(pl) / rl;
    final betal = math.sqrt(1.0 - el2);
    temp = esine / (1.0 + betal);
    final sinu = am / rl * (sineo1 - aynl - axnl * temp);
    final cosu = am / rl * (coseo1 - axnl + aynl * temp);
    final su = math.atan2(sinu, cosu);
    final sin2u = (cosu + cosu) * sinu;
    final cos2u = 1.0 - 2.0 * sinu * sinu;
    temp = 1.0 / pl;
    final temp1 = 0.5 * _j2 * temp;
    final temp2 = temp1 * temp;

    // Short-period periodics
    final mrt = rl * (1.0 - 1.5 * temp2 * betal * _con41) + 0.5 * temp1 * _x1mth2 * cos2u;
    if (mrt < 1.0) return null;
    final suFinal = su - 0.25 * temp2 * _x7thm1 * sin2u;
    final xnode = nodemMod + 1.5 * temp2 * cosim * sin2u;
    final xinc = tle.inclo + 1.5 * temp2 * cosim * sinim * cos2u;
    final mvt = rdotl - nm * temp1 * _x1mth2 * sin2u / _xke;
    final rvdot = rvdotl + nm * temp1 * (_x1mth2 * cos2u + 1.5 * _con41) / _xke;

    // Orientation vectors
    final sinsu = math.sin(suFinal);
    final cossu = math.cos(suFinal);
    final snod = math.sin(xnode);
    final cnod = math.cos(xnode);
    final sini = math.sin(xinc);
    final cosi = math.cos(xinc);
    final xmx = -snod * cosi;
    final xmy = cnod * cosi;
    final ux = xmx * sinsu + cnod * cossu;
    final uy = xmy * sinsu + snod * cossu;
    final uz = sini * sinsu;
    final vx = xmx * cossu - cnod * sinsu;
    final vy = xmy * cossu - snod * sinsu;
    final vz = sini * cossu;

    final vkmpersec = _radiusearthkm * _xke / 60.0;
    return TemeState(
      mrt * ux * _radiusearthkm,
      mrt * uy * _radiusearthkm,
      mrt * uz * _radiusearthkm,
      (mvt * ux + rvdot * vx) * vkmpersec,
      (mvt * uy + rvdot * vy) * vkmpersec,
      (mvt * uz + rvdot * vz) * vkmpersec,
    );
  }

  /// Propagates to UTC [utc].
  TemeState? propagate(DateTime utc) {
    final jd = AstronomyEngine.julianDateUtc(utc);
    final tsince = (jd - tle.jdsatepoch) * 1440.0;
    return propagateMinutes(tsince);
  }

  /// Topocentric look angles (Az/El/Range) and sunlit state at [utc] for
  /// observer at geodetic [latDeg], [lonDeg], [altKm].
  SatelliteLookAngles? lookAngles({
    required DateTime utc,
    required double latDeg,
    required double lonDeg,
    double altKm = 0.0,
  }) {
    final state = propagate(utc);
    if (state == null) return null;

    // GMST in radians (Vallado gstime)
    final jd = AstronomyEngine.julianDateUtc(utc);
    final tut1 = (jd - 2451545.0) / 36525.0;
    var gmstSec = -6.2e-6 * tut1 * tut1 * tut1 +
        0.093104 * tut1 * tut1 +
        (876600.0 * 3600.0 + 8640184.812866) * tut1 +
        67310.54841;
    gmstSec = (gmstSec % 86400.0 + 86400.0) % 86400.0;
    final gmst = gmstSec * math.pi / 43200.0;

    // TEME -> ECEF
    final cosG = math.cos(gmst);
    final sinG = math.sin(gmst);
    final satX = cosG * state.rx + sinG * state.ry;
    final satY = -sinG * state.rx + cosG * state.ry;
    final satZ = state.rz;

    // Observer ECEF (WGS84)
    const a = 6378.137;
    const f = 1.0 / 298.257223563;
    const e2 = 2.0 * f - f * f;
    final lat = latDeg * AstronomyEngine.deg2rad;
    final lon = lonDeg * AstronomyEngine.deg2rad;
    final sinLat = math.sin(lat);
    final cosLat = math.cos(lat);
    final sinLon = math.sin(lon);
    final cosLon = math.cos(lon);
    final n = a / math.sqrt(1.0 - e2 * sinLat * sinLat);
    final obsX = (n + altKm) * cosLat * cosLon;
    final obsY = (n + altKm) * cosLat * sinLon;
    final obsZ = (n * (1.0 - e2) + altKm) * sinLat;

    final dx = satX - obsX;
    final dy = satY - obsY;
    final dz = satZ - obsZ;

    // ECEF -> SEZ (South, East, Zenith)
    final s = sinLat * cosLon * dx + sinLat * sinLon * dy - cosLat * dz;
    final e = -sinLon * dx + cosLon * dy;
    final z = cosLat * cosLon * dx + cosLat * sinLon * dy + sinLat * dz;

    final rangeKm = math.sqrt(s * s + e * e + z * z);
    final elDeg = math.asin((z / rangeKm).clamp(-1.0, 1.0)) * AstronomyEngine.rad2deg;
    final azDeg = AstronomyEngine.normDeg(math.atan2(e, -s) * AstronomyEngine.rad2deg);

    // Cylindrical Earth shadow test in ECI/TEME frame
    final sunEq = AstronomyEngine.sunEquatorial(utc);
    final sRa = sunEq.raDeg * AstronomyEngine.deg2rad;
    final sDec = sunEq.decDeg * AstronomyEngine.deg2rad;
    final sx = math.cos(sDec) * math.cos(sRa);
    final sy = math.cos(sDec) * math.sin(sRa);
    final sz = math.sin(sDec);
    final proj = state.rx * sx + state.ry * sy + state.rz * sz;
    var sunlit = true;
    if (proj < 0.0) {
      final r2 = state.rx * state.rx + state.ry * state.ry + state.rz * state.rz;
      final perp2 = r2 - proj * proj;
      sunlit = perp2 > (_radiusearthkm * _radiusearthkm);
    }

    return SatelliteLookAngles(
      azimuthDeg: azDeg,
      elevationDeg: elDeg,
      rangeKm: rangeKm,
      sunlit: sunlit,
    );
  }
}
