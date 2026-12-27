import 'dart:math' as math;

import 'wmm2025_coefficients.dart';

/// Magnetic field result from the NOAA World Magnetic Model (WMM2025).
class WmmResult {
  /// Magnetic declination in degrees (east positive, west negative).
  /// True heading = magnetic heading + declinationDeg.
  final double declinationDeg;

  /// Magnetic inclination (dip) in degrees (downward positive).
  final double inclinationDeg;

  /// Horizontal intensity in nT.
  final double horizontalNt;

  /// Total intensity in nT.
  final double totalNt;

  /// North (X), East (Y), Down (Z) components in nT.
  final double xNt;
  final double yNt;
  final double zNt;

  const WmmResult({
    required this.declinationDeg,
    required this.inclinationDeg,
    required this.horizontalNt,
    required this.totalNt,
    required this.xNt,
    required this.yNt,
    required this.zNt,
  });
}

/// NOAA/NCEI World Magnetic Model 2025 (WMM2025, valid 2025.0–2030.0).
///
/// Implements the official degree-12 spherical harmonic synthesis using
/// Schmidt semi-normalized associated Legendre functions and WGS84
/// geodetic-to-geocentric conversion. Public domain.
class Wmm2025 {
  const Wmm2025._();

  // WGS84 ellipsoid constants (km)
  static const double _a = 6378.137;
  static const double _b = 6356.7523142;
  static const double _re = 6371.2; // geomagnetic reference radius (km)
  static const double _e2 = (_a * _a - _b * _b) / (_a * _a);

  /// Converts a UTC [DateTime] to decimal year (e.g. 2026.984).
  static double decimalYear(DateTime dt) {
    final u = dt.toUtc();
    final startOfYear = DateTime.utc(u.year, 1, 1);
    final startOfNext = DateTime.utc(u.year + 1, 1, 1);
    final frac =
        u.difference(startOfYear).inSeconds /
        startOfNext.difference(startOfYear).inSeconds;
    return u.year + frac;
  }

  /// Evaluates WMM2025 at geodetic [latDeg], [lonDeg], [altKm] (height above
  /// WGS84 ellipsoid in km, default 0) for [year] (decimal year, e.g. 2026.98).
  static WmmResult evaluate({
    required double latDeg,
    required double lonDeg,
    double altKm = 0.0,
    required double year,
  }) {
    const nMax = kWmm2025MaxDegree;
    final dt = year - kWmm2025Epoch;

    // 1. Geodetic -> geocentric spherical coordinates (r, phi', lambda)
    final latRad = latDeg * math.pi / 180.0;
    final lonRad = lonDeg * math.pi / 180.0;
    final sinLat = math.sin(latRad);
    final cosLat = math.cos(latRad);

    final rc = _a / math.sqrt(1.0 - _e2 * sinLat * sinLat);
    final xp = (rc + altKm) * cosLat;
    final zp = (rc * (1.0 - _e2) + altKm) * sinLat;
    final r = math.sqrt(xp * xp + zp * zp);

    final sinPhiPrime = zp / r;
    final cosPhiPrime = xp / r;
    final phiPrime = math.atan2(zp, xp);

    // 2. Time-adjusted Gauss coefficients g[n][m], h[n][m]
    final g = List.generate(nMax + 1, (_) => List<double>.filled(nMax + 1, 0));
    final h = List.generate(nMax + 1, (_) => List<double>.filled(nMax + 1, 0));
    for (final c in kWmm2025Coefficients) {
      g[c.n][c.m] = c.g + dt * c.dg;
      h[c.n][c.m] = c.h + dt * c.dh;
    }

    // 3. Schmidt semi-normalized associated Legendre functions P[n][m](sin(phi'))
    //    and their derivatives dP/d(phi') = dP[n][m]
    final p = List.generate(nMax + 1, (_) => List<double>.filled(nMax + 1, 0));
    final dp = List.generate(nMax + 1, (_) => List<double>.filled(nMax + 1, 0));
    p[0][0] = 1.0;
    dp[0][0] = 0.0;

    // Unnormalized recursion first, then convert to Schmidt semi-normalized
    // Actually direct Schmidt semi-normalized recursion (WMM technical report):
    // P(n, n) = cos(phi') * sqrt((2n-1)/(2n)) * P(n-1, n-1) for n >= 2; P(1,1) = cos(phi')
    // P(n, m) = (2n-1)/sqrt(n^2 - m^2) * sin(phi') * P(n-1, m)
    //           - sqrt(((n-1)^2 - m^2)/(n^2 - m^2)) * P(n-2, m)
    for (var n = 1; n <= nMax; n++) {
      // Diagonal m = n
      if (n == 1) {
        p[1][1] = cosPhiPrime;
        dp[1][1] = -sinPhiPrime;
      } else {
        final k = math.sqrt((2 * n - 1) / (2 * n));
        p[n][n] = k * cosPhiPrime * p[n - 1][n - 1];
        dp[n][n] = k * (-sinPhiPrime * p[n - 1][n - 1] + cosPhiPrime * dp[n - 1][n - 1]);
      }
      // Sub-diagonals m < n
      for (var m = 0; m < n; m++) {
        final denom = math.sqrt((n * n - m * m).toDouble());
        final a1 = (2 * n - 1) / denom;
        final a2 = (n - 1 >= m)
            ? math.sqrt(((n - 1) * (n - 1) - m * m).toDouble()) / denom
            : 0.0;
        final pPrev2 = (n >= 2 && n - 2 >= m) ? p[n - 2][m] : 0.0;
        final dpPrev2 = (n >= 2 && n - 2 >= m) ? dp[n - 2][m] : 0.0;
        p[n][m] = a1 * sinPhiPrime * p[n - 1][m] - a2 * pPrev2;
        dp[n][m] =
            a1 * (cosPhiPrime * p[n - 1][m] + sinPhiPrime * dp[n - 1][m]) -
            a2 * dpPrev2;
      }
    }

    // 4. Precompute cos(m*lon) and sin(m*lon)
    final cosMLon = List<double>.filled(nMax + 1, 0);
    final sinMLon = List<double>.filled(nMax + 1, 0);
    cosMLon[0] = 1.0;
    sinMLon[0] = 0.0;
    for (var m = 1; m <= nMax; m++) {
      cosMLon[m] = math.cos(m * lonRad);
      sinMLon[m] = math.sin(m * lonRad);
    }

    // 5. Spherical harmonic summation in geocentric coordinates
    //    X' (north), Y' (east), Z' (down)
    var xPrime = 0.0;
    var yPrime = 0.0;
    var zPrime = 0.0;

    final ratio = _re / r;
    var rPow = ratio * ratio; // (Re/r)^2
    for (var n = 1; n <= nMax; n++) {
      rPow *= ratio; // (Re/r)^(n+2)
      for (var m = 0; m <= n; m++) {
        final gCosHSin = g[n][m] * cosMLon[m] + h[n][m] * sinMLon[m];
        final gSinHCos = g[n][m] * sinMLon[m] - h[n][m] * cosMLon[m];
        xPrime -= rPow * gCosHSin * dp[n][m];
        if (cosPhiPrime.abs() > 1e-10) {
          yPrime += rPow * m * gSinHCos * p[n][m] / cosPhiPrime;
        }
        zPrime -= (n + 1) * rPow * gCosHSin * p[n][m];
      }
    }

    // 6. Rotate from geocentric (X', Y', Z') to geodetic (X, Y, Z)
    final psi = phiPrime - latRad;
    final cosPsi = math.cos(psi);
    final sinPsi = math.sin(psi);
    final x = xPrime * cosPsi - zPrime * sinPsi;
    final y = yPrime;
    final z = xPrime * sinPsi + zPrime * cosPsi;

    final hTotal = math.sqrt(x * x + y * y);
    final fTotal = math.sqrt(hTotal * hTotal + z * z);
    final declDeg = math.atan2(y, x) * 180.0 / math.pi;
    final inclDeg = math.atan2(z, hTotal) * 180.0 / math.pi;

    return WmmResult(
      declinationDeg: declDeg,
      inclinationDeg: inclDeg,
      horizontalNt: hTotal,
      totalNt: fTotal,
      xNt: x,
      yNt: y,
      zNt: z,
    );
  }

  /// Convenience helper: magnetic declination in degrees for [latDeg], [lonDeg]
  /// at [dateTime] (UTC).
  static double declinationDeg({
    required double latDeg,
    required double lonDeg,
    double altKm = 0.0,
    DateTime? dateTime,
  }) {
    final year = decimalYear(dateTime ?? DateTime.now().toUtc());
    return evaluate(
      latDeg: latDeg,
      lonDeg: lonDeg,
      altKm: altKm,
      year: year,
    ).declinationDeg;
  }
}
