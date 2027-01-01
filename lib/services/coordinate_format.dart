import 'dart:math' as math;

/// Coordinate display formats.
enum CoordinateFormat {
  decimal('Decimal', 'DD', 'Decimal degrees'),
  dms('DMS', 'DMS', 'Degrees, minutes, seconds'),
  utm('UTM', 'UTM', 'Universal Transverse Mercator'),
  mgrs('MGRS', 'MGRS', 'Military Grid Reference System');

  final String label;
  final String shortLabel;
  final String description;
  const CoordinateFormat(this.label, this.shortLabel, this.description);

  CoordinateFormat get next =>
      CoordinateFormat.values[(index + 1) % CoordinateFormat.values.length];

  static CoordinateFormat fromName(Object? name) =>
      CoordinateFormat.values.firstWhere(
        (f) => f.name == name,
        orElse: () => CoordinateFormat.decimal,
      );
}

/// A UTM coordinate on WGS 84.
class UtmCoordinate {
  final int zone;

  /// Latitude band letter (C-X, without I and O).
  final String band;
  final double easting;
  final double northing;
  final bool northernHemisphere;

  const UtmCoordinate({
    required this.zone,
    required this.band,
    required this.easting,
    required this.northing,
    required this.northernHemisphere,
  });

  /// e.g. "20T 454389E 4944099N".
  String format() => '$zone$band ${easting.floor()}E ${northing.floor()}N';
}

/// Formats latitude/longitude as decimal degrees, DMS, UTM or MGRS.
///
/// UTM uses the WGS 84 ellipsoid and the series in USGS Bulletin 1532,
/// including the Norway and Svalbard zone exceptions. UTM and MGRS are
/// defined from 80S to 84N; outside that range the grid formats fall back
/// to DMS.
class CoordinateFormatter {
  const CoordinateFormatter._();

  static const _a = 6378137.0; // WGS 84 semi-major axis
  static const _f = 1 / 298.257223563;
  static const _k0 = 0.9996;
  static const _bands = 'CDEFGHJKLMNPQRSTUVWX';

  static bool inUtmRange(double lat) => lat >= -80 && lat <= 84;

  /// UTM zone number, with the Norway and Svalbard exceptions.
  static int zoneFor(double lat, double lon) {
    var l = lon;
    while (l < -180) {
      l += 360;
    }
    while (l >= 180) {
      l -= 360;
    }
    var zone = ((l + 180) / 6).floor() + 1;
    if (zone > 60) zone = 60;
    // South-west Norway: zone 32 is widened west to 3E.
    if (lat >= 56 && lat < 64 && l >= 3 && l < 12) zone = 32;
    // Svalbard: zones 32, 34 and 36 are not used.
    if (lat >= 72 && lat < 84) {
      if (l >= 0 && l < 9) {
        zone = 31;
      } else if (l >= 9 && l < 21) {
        zone = 33;
      } else if (l >= 21 && l < 33) {
        zone = 35;
      } else if (l >= 33 && l < 42) {
        zone = 37;
      }
    }
    return zone;
  }

  static String bandFor(double lat) {
    if (lat >= 84) return 'X';
    if (lat < -80) return 'C';
    var i = ((lat + 80) / 8).floor();
    if (i > 19) i = 19;
    return _bands[i];
  }

  /// Converts to UTM, or null outside 80S-84N.
  static UtmCoordinate? toUtm(double lat, double lon) {
    if (!lat.isFinite || !lon.isFinite || !inUtmRange(lat)) return null;
    final zone = zoneFor(lat, lon);
    const e2 = _f * (2 - _f);
    const ep2 = e2 / (1 - e2);
    final phi = lat * math.pi / 180;
    final lambda = lon * math.pi / 180;
    final lambda0 = ((zone - 1) * 6 - 180 + 3) * math.pi / 180;

    final sinPhi = math.sin(phi);
    final cosPhi = math.cos(phi);
    final tanPhi = math.tan(phi);
    final n = _a / math.sqrt(1 - e2 * sinPhi * sinPhi);
    final t = tanPhi * tanPhi;
    final c = ep2 * cosPhi * cosPhi;
    final a1 = cosPhi * (lambda - lambda0);

    final m = _a *
        ((1 - e2 / 4 - 3 * e2 * e2 / 64 - 5 * e2 * e2 * e2 / 256) * phi -
            (3 * e2 / 8 + 3 * e2 * e2 / 32 + 45 * e2 * e2 * e2 / 1024) *
                math.sin(2 * phi) +
            (15 * e2 * e2 / 256 + 45 * e2 * e2 * e2 / 1024) * math.sin(4 * phi) -
            (35 * e2 * e2 * e2 / 3072) * math.sin(6 * phi));

    final easting = _k0 *
            n *
            (a1 +
                (1 - t + c) * math.pow(a1, 3) / 6 +
                (5 - 18 * t + t * t + 72 * c - 58 * ep2) * math.pow(a1, 5) / 120) +
        500000;
    var northing = _k0 *
        (m +
            n *
                tanPhi *
                (a1 * a1 / 2 +
                    (5 - t + 9 * c + 4 * c * c) * math.pow(a1, 4) / 24 +
                    (61 - 58 * t + t * t + 600 * c - 330 * ep2) *
                        math.pow(a1, 6) /
                        720));
    if (lat < 0) northing += 10000000;

    return UtmCoordinate(
      zone: zone,
      band: bandFor(lat),
      easting: easting,
      northing: northing,
      northernHemisphere: lat >= 0,
    );
  }

  static const _colLetters = ['ABCDEFGH', 'JKLMNPQR', 'STUVWXYZ'];
  static const _rowLetters = 'ABCDEFGHJKLMNPQRSTUV';

  /// MGRS reference at 1 m precision, e.g. "20T MQ 54389 44098".
  /// Null outside 80S-84N.
  static String? toMgrs(double lat, double lon, {int digits = 5}) {
    final u = toUtm(lat, lon);
    if (u == null) return null;
    final set = (u.zone - 1) % 6; // 0..5
    final col = (u.easting / 100000).floor();
    if (col < 1 || col > 8) return null;
    final colLetter = _colLetters[set % 3][col - 1];
    final rowIndex = ((u.northing / 100000).floor() + (set.isOdd ? 5 : 0)) % 20;
    final rowLetter = _rowLetters[rowIndex];
    final d = digits.clamp(1, 5);
    final div = math.pow(10, 5 - d).toInt();
    final e = ((u.easting.floor() % 100000) ~/ div).toString().padLeft(d, '0');
    final n = ((u.northing.floor() % 100000) ~/ div).toString().padLeft(d, '0');
    return '${u.zone}${u.band} $colLetter$rowLetter $e $n';
  }

  /// One angle as DMS, e.g. 44°38'55.7"N. Rounds seconds first so
  /// 59.96" carries into the minutes.
  static String dmsPart(double v, String pos, String neg, {int degWidth = 2}) {
    final hemi = v < 0 ? neg : pos;
    var tenths = (v.abs() * 36000).round(); // tenths of a second
    final d = tenths ~/ 36000;
    tenths -= d * 36000;
    final m = tenths ~/ 600;
    tenths -= m * 600;
    final s = tenths / 10;
    return '${d.toString().padLeft(degWidth, '0')}\u00B0'
        '${m.toString().padLeft(2, '0')}\u0027'
        '${s.toStringAsFixed(1).padLeft(4, '0')}\u0022$hemi';
  }

  /// Decimal degrees, e.g. "44.64880, -63.57520".
  static String decimal(double lat, double lon) =>
      '${lat.toStringAsFixed(5)}, ${lon.toStringAsFixed(5)}';

  static String dms(double lat, double lon) =>
      '${dmsPart(lat, 'N', 'S')} ${dmsPart(lon, 'E', 'W', degWidth: 3)}';

  /// Formats [lat]/[lon] in [format].
  static String format(double lat, double lon, CoordinateFormat format) {
    switch (format) {
      case CoordinateFormat.decimal:
        return decimal(lat, lon);
      case CoordinateFormat.dms:
        return dms(lat, lon);
      case CoordinateFormat.utm:
        return toUtm(lat, lon)?.format() ?? dms(lat, lon);
      case CoordinateFormat.mgrs:
        return toMgrs(lat, lon) ?? dms(lat, lon);
    }
  }
}
