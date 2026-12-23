import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:atlix/services/pack_bounds.dart';
import 'package:atlix/services/region_lookup.dart';
import 'package:flutter_test/flutter_test.dart';

/// Published trails-v1 pack bounds (atlix-land-data, checked 2026-12-23).
const publishedTrailBounds = <String, List<double>>{
  'ca-ab': [-120.19, 48.93, -109.93, 60.02],
  'ca-bc': [-137.14, 48.3, -114.03, 60.15],
  'ca-nb': [-69.08, 44.5, -63.78, 48.07],
  'ca-nl': [-67.38, 46.62, -52.62, 58.49],
  'ca-ns': [-66.39, 43.39, -59.68, 47.22],
  'ca-nt': [-136.45, 59.93, -102.51, 72.0],
  'ca-nu': [-119.22, 51.36, -61.6, 82.52],
  'ca-on': [-95.37, 41.73, -74.38, 56.13],
  'ca-pe': [-64.41, 45.95, -62.06, 47.06],
  'ca-qc': [-79.75, 44.98, -57.08, 62.43],
  'ca-yt': [-141.69, 59.94, -123.84, 69.6],
  'us-ak': [-178.09, 51.36, 179.39, 71.39],
  'us-dc': [-77.18, 38.79, -76.91, 39.0],
  'us-de': [-75.81, 38.45, -75.05, 39.85],
  'us-md': [-79.52, 37.88, -75.05, 39.74],
  'us-nj': [-75.56, 38.93, -73.9, 41.36],
  'us-ny': [-79.76, 40.5, -71.83, 45.03],
  'us-pa': [-80.54, 39.66, -74.69, 42.26],
  'us-va': [-83.7, 36.4, -75.25, 39.5],
  'us-wv': [-82.64, 37.18, -77.68, 40.63],
  'us-nc': [-84.53, 33.77, -75.46, 36.61],
  'us-oh': [-84.83, 38.41, -80.43, 41.98],
  'us-me': [-71.16, 42.97, -66.88, 47.46],
};

List<String> boxMatchesPoint(double lat, double lon) => [
  for (final e in publishedTrailBounds.entries)
    if (PackBounds.packBoundsContainPoint(e.value, lat, lon)) e.key,
];

List<String> boxMatchesArea(List<double> a) => [
  for (final e in publishedTrailBounds.entries)
    if (PackBounds.packBoundsIntersectArea(e.value, a[0], a[1], a[2], a[3]))
      e.key,
];

List<String> packsForPoint(double lat, double lon) {
  final box = boxMatchesPoint(lat, lon);
  return PackRegionFilter.filter(box, [(lat, lon)]);
}

List<String> packsForArea(List<double> a) {
  final box = boxMatchesArea(a);
  return PackRegionFilter.filter(
    box,
    PackRegionFilter.sampleArea(a[0], a[1], a[2], a[3]),
    area: a,
  );
}

/// Whether the area [a] ([south, west, north, east]) touches region [code],
/// by dense sampling plus region vertices inside the area.
bool areaTouchesRegion(String code, List<double> a) {
  final s = a[0], w = a[1], n = a[2], e = a[3];
  const g = 80;
  for (var i = 0; i <= g; i++) {
    for (var j = 0; j <= g; j++) {
      final lat = s + (n - s) * i / g;
      final lon = w + (e - w) * j / g;
      if (PackRegionFilter.distanceKmToRegion(code, lat, lon) == 0) {
        return true;
      }
    }
  }
  for (final r in RegionLookup.polygonsForTesting![code] ?? const []) {
    for (var k = 0; k < r.length; k += 2) {
      if (r[k] >= w && r[k] <= e && r[k + 1] >= s && r[k + 1] <= n) {
        return true;
      }
    }
  }
  return false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    RegionLookup.loadFromBytes(
      Uint8List.fromList(
        File('assets/models/region_polygons.bin').readAsBytesSync(),
      ),
    );
  });

  group('Alaska date line pack bounds', () {
    const ak = [-178.09, 51.36, 179.39, 71.39];

    test(
      'published us-ak bounds are recognised as a min/max date line box',
      () {
        expect(PackBounds.isMinMaxDatelineBox(ak), isTrue);
        expect(PackBounds.crossesDateline(ak), isTrue);
        expect(
          PackBounds.isMinMaxDatelineBox([-66.39, 43.39, -59.68, 47.22]),
          isFalse,
        );
      },
    );

    test('Edmonton and Whitehorse do not match the us-ak box', () {
      expect(
        PackBounds.packBoundsContainPoint(ak, 53.5461, -113.4938),
        isFalse,
      );
      expect(
        PackBounds.packBoundsContainPoint(ak, 60.7212, -135.0568),
        isFalse,
      );
      // Yellowknife and northern Quebec neither.
      expect(
        PackBounds.packBoundsContainPoint(ak, 62.4540, -114.3718),
        isFalse,
      );
      expect(PackBounds.packBoundsContainPoint(ak, 58.1, -68.4), isFalse);
    });

    test('points in Alaska match the us-ak box, including the Aleutians', () {
      expect(PackBounds.packBoundsContainPoint(ak, 61.2181, -149.9003), isTrue);
      expect(PackBounds.packBoundsContainPoint(ak, 64.8378, -147.7164), isTrue);
      expect(PackBounds.packBoundsContainPoint(ak, 58.3019, -134.4197), isTrue);
      expect(PackBounds.packBoundsContainPoint(ak, 55.3422, -131.6461), isTrue);
      // Attu, east of the antimeridian.
      expect(PackBounds.packBoundsContainPoint(ak, 52.83, 173.18), isTrue);
      // Northern Alaska panhandle just east of 141 W.
      expect(PackBounds.packBoundsContainPoint(ak, 60.3, -139.5), isTrue);
    });

    test('RFC 7946 form (west > east) still works', () {
      const rfc = [170.0, 51.0, -130.0, 72.0];
      expect(PackBounds.packBoundsContainPoint(rfc, 52.83, 173.18), isTrue);
      expect(PackBounds.packBoundsContainPoint(rfc, 61.2, -149.9), isTrue);
      expect(PackBounds.packBoundsContainPoint(rfc, 60.0, 160.0), isFalse);
    });

    test('viewport overlap handles the date line box', () {
      // Whitehorse city view.
      expect(
        PackBounds.packBoundsIntersectArea(ak, 60.65, -135.2, 60.8, -134.9),
        isFalse,
      );
      // Edmonton view.
      expect(
        PackBounds.packBoundsIntersectArea(ak, 53.4, -113.7, 53.7, -113.3),
        isFalse,
      );
      // View reaching the panhandle from Whitehorse.
      expect(
        PackBounds.packBoundsIntersectArea(ak, 58.0, -140.0, 64.0, -130.0),
        isTrue,
      );
      // Anchorage.
      expect(
        PackBounds.packBoundsIntersectArea(ak, 61.1, -150.0, 61.3, -149.7),
        isTrue,
      );
      // View crossing the antimeridian over the Aleutians.
      expect(
        PackBounds.packBoundsIntersectArea(ak, 51.5, 179.0, 53.0, -179.0),
        isTrue,
      );
    });
  });

  group('Alaska pack matching with region narrowing', () {
    test('Edmonton and Whitehorse do not get us-ak', () {
      expect(packsForPoint(53.5461, -113.4938), isNot(contains('us-ak')));
      expect(packsForPoint(53.5461, -113.4938), contains('ca-ab'));
      expect(packsForPoint(60.7212, -135.0568), isNot(contains('us-ak')));
      expect(packsForPoint(60.7212, -135.0568), contains('ca-yt'));
    });

    test('points in Alaska get us-ak', () {
      expect(packsForPoint(61.2181, -149.9003), contains('us-ak'));
      expect(packsForPoint(64.8378, -147.7164), contains('us-ak'));
      expect(packsForPoint(58.3019, -134.4197), contains('us-ak'));
      expect(packsForPoint(52.83, 173.18), contains('us-ak'));
    });

    test('Whitehorse city view does not load us-ak', () {
      final packs = packsForArea([60.65, -135.2, 60.8, -134.9]);
      expect(packs, isNot(contains('us-ak')));
      expect(packs, contains('ca-yt'));
    });
  });

  group('neighbour narrowing', () {
    test('Toronto keeps Ontario and drops the overlapping New York box', () {
      expect(boxMatchesPoint(43.6532, -79.3832), contains('us-ny'));
      final packs = packsForPoint(43.6532, -79.3832);
      expect(packs, contains('ca-on'));
      expect(packs, isNot(contains('us-ny')));
    });

    test('keeps a neighbour when the point is within 20 km of it', () {
      // Niagara Falls, Ontario, across the river from New York.
      final packs = packsForPoint(43.0896, -79.0849);
      expect(packs, contains('ca-on'));
      expect(packs, contains('us-ny'));
    });

    test('keeps everything when no sample resolves to a region', () {
      final ids = ['ca-ns', 'us-ak'];
      expect(PackRegionFilter.filter(ids, [(0.0, -30.0)]), ids);
    });

    test('zoomed-out views keep every region they show', () {
      final views = <String, List<double>>{
        'DC zoomed out': [36.5, -80.5, 41.5, -74.5],
        'DC very zoomed out': [30, -90, 48, -66],
        'Halifax zoomed out': [42, -68, 48, -59],
        'Toronto zoomed out': [41, -84, 47, -75],
        'Whitehorse zoomed out': [58, -140, 64, -130],
      };
      views.forEach((name, a) {
        final kept = packsForArea(a);
        for (final id in boxMatchesArea(a)) {
          final code = PackBounds.regionCodeOfPack(id)!;
          if (areaTouchesRegion(code, a)) {
            expect(kept, contains(id), reason: '$name lost $id');
          }
        }
      });
      expect(
        packsForArea([58, -140, 64, -130]),
        contains('us-ak'),
        reason: 'a Whitehorse view that reaches Alaska keeps us-ak',
      );
    });

    test('zoomed-in city views still drop far overlapping boxes', () {
      final halifax = packsForArea([44.55, -63.75, 44.75, -63.45]);
      expect(halifax, ['ca-ns']);
    });
  });

  group('DC', () {
    test('region lookup reports DC as MD', () {
      expect(RegionLookup.lookup(38.9072, -77.0369), 'MD');
      expect(RegionLookup.polygonsForTesting!.containsKey('DC'), isTrue);
    });

    test('a point in DC still gets us-dc', () {
      final box = boxMatchesPoint(38.9072, -77.0369);
      expect(box, containsAll(['us-dc', 'us-md']));
      final packs = packsForPoint(38.9072, -77.0369);
      expect(packs, contains('us-dc'));
      expect(packs, contains('us-md'));
    });

    test('zoomed-out views over DC keep us-dc', () {
      expect(packsForArea([36.5, -80.5, 41.5, -74.5]), contains('us-dc'));
      expect(packsForArea([30, -90, 48, -66]), contains('us-dc'));
    });

    test('fixture ids follow the country-code form', () {
      for (final id in publishedTrailBounds.keys) {
        expect(PackBounds.regionCodeOfPack(id), id.substring(3).toUpperCase());
      }
      expect(
        jsonEncode(publishedTrailBounds['us-dc']),
        '[-77.18,38.79,-76.91,39.0]',
      );
    });
  });
}
