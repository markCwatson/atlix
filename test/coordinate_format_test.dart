import 'package:atlix/services/coordinate_format.dart';
import 'package:flutter_test/flutter_test.dart';

// UTM easting/northing from PROJ (pyproj 3.8), with the Norway and
// Svalbard zones chosen per the UTM grid exceptions. MGRS strings from
// proj4js/mgrs, plus its published test vectors.
class _Ref {
  final String name;
  final double lat;
  final double lon;
  final int zone;
  final String band;
  final double e;
  final double n;
  final String mgrs;
  const _Ref(
    this.name,
    this.lat,
    this.lon,
    this.zone,
    this.band,
    this.e,
    this.n,
    this.mgrs,
  );
}

const _refs = <_Ref>[
  _Ref('Halifax', 44.6488, -63.5752, 20, 'T', 454389.341, 4944098.633,
      '20TMQ5438944098'),
  _Ref('Sydney AU', -33.8568, 151.2153, 56, 'H', 334900.570, 6252288.753,
      '56HLH3490052288'),
  _Ref('London', 51.5074, -0.1278, 30, 'U', 699316.234, 5710163.758,
      '30UXC9931610163'),
  _Ref('Norway 60N 4E', 60, 4, 32, 'V', 221288.770, 6661953.041,
      '32VKM2128861953'),
  _Ref('Norway 61N 5E', 61, 5, 32, 'V', 283749.823, 6769393.416,
      '32VKN8374969393'),
  _Ref('Norway 62N 11E', 62, 11, 32, 'V', 604742.680, 6875794.505,
      '32VPP0474275794'),
  _Ref('Svalbard 78N 5E', 78, 5, 31, 'X', 546411.017, 8659161.997,
      '31XEG4641159161'),
  _Ref('Svalbard 78N 10E', 78, 10, 33, 'X', 384085.475, 8663320.201,
      '33XUG8408563320'),
  _Ref('Svalbard 78N 20.5E', 78, 20.5, 33, 'X', 627474.900, 8664359.239,
      '33XXG2747464359'),
  _Ref('Svalbard 78N 25E', 78, 25, 35, 'X', 453588.983, 8659161.997,
      '35XMG5358859161'),
  _Ref('Svalbard 79N 40E', 79, 40, 37, 'X', 521300.075, 8770156.482,
      '37XEH2130070156'),
  _Ref('Null Island', 0, 0, 31, 'N', 166021.443, 0.000, '31NAA6602100000'),
  _Ref('Wellington', -41.2865, 174.7762, 60, 'G', 313781.070, 5427052.795,
      '60GUV1378127052'),
  _Ref('Tokyo', 35.6762, 139.6503, 54, 'S', 377855.776, 3948874.392,
      '54SUE7785548874'),
  _Ref('Anchorage', 61.2181, -149.9003, 6, 'V', 344247.206, 6790536.871,
      '6VUN4424790536'),
  _Ref('Alert NU', 82.5018, -62.3481, 20, 'X', 509497.232, 9160897.860,
      '20XNS0949760897'),
  _Ref('Quito', -0.1807, -78.4678, 17, 'M', 781861.457, 9980007.567,
      '17MQV8186180007'),
  _Ref('Ushuaia', -54.8019, -68.3030, 19, 'F', 544805.097, 3927029.885,
      '19FEV4480527029'),
  _Ref('Denver', 39.7392, -104.9903, 13, 'S', 500831.130, 4398811.668,
      '13SED0083198811'),
];

String _spaced(String m) {
  final re = RegExp(r'^(\d{1,2}[C-X])([A-Z]{2})(\d+)$');
  final g = re.firstMatch(m)!;
  final digits = g[3]!;
  final half = digits.length ~/ 2;
  return '${g[1]} ${g[2]} ${digits.substring(0, half)} ${digits.substring(half)}';
}

void main() {
  group('UTM vs PROJ', () {
    for (final r in _refs) {
      test(r.name, () {
        final u = CoordinateFormatter.toUtm(r.lat, r.lon);
        expect(u, isNotNull);
        expect(u!.zone, r.zone, reason: 'zone');
        expect(u.band, r.band, reason: 'band');
        expect(u.easting, closeTo(r.e, 0.01), reason: 'easting');
        expect(u.northing, closeTo(r.n, 0.01), reason: 'northing');
      });
    }
  });

  group('MGRS vs proj4js/mgrs', () {
    for (final r in _refs) {
      test(r.name, () {
        expect(CoordinateFormatter.toMgrs(r.lat, r.lon), _spaced(r.mgrs));
      });
    }

    test('published mgrs.js vectors', () {
      expect(
        CoordinateFormatter.toMgrs(48.24949, 16.41450),
        '33U XP 05004 44997',
      );
      expect(
        CoordinateFormatter.toMgrs(36.2361322, -115.0820944),
        '11S PA 72349 11844',
      );
    });
  });

  group('zone exceptions', () {
    test('south-west Norway uses zone 32 between 3E and 12E', () {
      expect(CoordinateFormatter.zoneFor(60, 4), 32);
      expect(CoordinateFormatter.zoneFor(60, 2.9), 31);
      expect(CoordinateFormatter.zoneFor(55.9, 4), 31);
      expect(CoordinateFormatter.zoneFor(64, 4), 31);
    });

    test('Svalbard skips zones 32, 34 and 36', () {
      expect(CoordinateFormatter.zoneFor(78, 5), 31);
      expect(CoordinateFormatter.zoneFor(78, 10), 33);
      expect(CoordinateFormatter.zoneFor(78, 20.5), 33);
      expect(CoordinateFormatter.zoneFor(78, 25), 35);
      expect(CoordinateFormatter.zoneFor(78, 35), 37);
    });

    test('zone boundaries elsewhere', () {
      expect(CoordinateFormatter.zoneFor(45, -66), 20);
      expect(CoordinateFormatter.zoneFor(45, -66.0001), 19);
      expect(CoordinateFormatter.zoneFor(10, 179.9), 60);
      expect(CoordinateFormatter.zoneFor(10, 180), 1);
      expect(CoordinateFormatter.zoneFor(10, -180), 1);
    });
  });

  group('latitude bands', () {
    test('bands', () {
      expect(CoordinateFormatter.bandFor(-80), 'C');
      expect(CoordinateFormatter.bandFor(-0.1), 'M');
      expect(CoordinateFormatter.bandFor(0), 'N');
      expect(CoordinateFormatter.bandFor(44.6), 'T');
      expect(CoordinateFormatter.bandFor(71.9), 'W');
      expect(CoordinateFormatter.bandFor(72), 'X');
      expect(CoordinateFormatter.bandFor(83.9), 'X');
    });
  });

  group('formatting', () {
    test('decimal', () {
      expect(
        CoordinateFormatter.format(44.6488, -63.5752, CoordinateFormat.decimal),
        '44.64880, -63.57520',
      );
    });

    test('DMS', () {
      expect(
        CoordinateFormatter.format(44.6488, -63.5752, CoordinateFormat.dms),
        '44\u00B038\u002755.7\u0022N 063\u00B034\u002730.7\u0022W',
      );
      // Seconds rounding carries into minutes and degrees.
      expect(
        CoordinateFormatter.dmsPart(12.99999999, 'N', 'S'),
        '13\u00B000\u002700.0\u0022N',
      );
    });

    test('UTM', () {
      expect(
        CoordinateFormatter.format(44.6488, -63.5752, CoordinateFormat.utm),
        '20T 454389E 4944098N',
      );
      expect(
        CoordinateFormatter.format(-33.8568, 151.2153, CoordinateFormat.utm),
        '56H 334900E 6252288N',
      );
    });

    test('polar regions fall back to DMS', () {
      expect(CoordinateFormatter.toUtm(85, 10), isNull);
      expect(CoordinateFormatter.toMgrs(-81, 10), isNull);
      expect(
        CoordinateFormatter.format(85, 10, CoordinateFormat.mgrs),
        CoordinateFormatter.dms(85, 10),
      );
    });

    test('format cycles through all four', () {
      var f = CoordinateFormat.decimal;
      final seen = <CoordinateFormat>[f];
      for (var i = 0; i < 3; i++) {
        f = f.next;
        seen.add(f);
      }
      expect(seen, CoordinateFormat.values);
      expect(f.next, CoordinateFormat.decimal);
      expect(CoordinateFormat.fromName('mgrs'), CoordinateFormat.mgrs);
      expect(CoordinateFormat.fromName('bogus'), CoordinateFormat.decimal);
      expect(CoordinateFormat.fromName(null), CoordinateFormat.decimal);
    });
  });
}
