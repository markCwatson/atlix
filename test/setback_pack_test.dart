import 'package:atlix/services/setback_pack_service.dart';
import 'package:atlix/services/setback_rules.dart';
import 'package:flutter_test/flutter_test.dart';

const _manifestJson = '''
{
  "data_vintage": "2026-11-18",
  "overture_release": "2026-11-18.0",
  "attribution": "© OpenStreetMap contributors, Overture Maps Foundation",
  "bands_m": [50, 75, 100, 150, 183, 300, 402, 500],
  "packs": {
    "ca-ns": {"file": "ca-ns.pmtiles", "url": "https://example.com/r/ca-ns.pmtiles", "sha256": "abc", "size_bytes": 12345},
    "us-me": {"file": "us-me.pmtiles", "sha256": "def", "size_bytes": 99},
    "BAD ID": {"file": "x.pmtiles"}
  }
}
''';

void main() {
  group('SetbackManifest', () {
    test('parses the pipeline schema', () {
      final m = SetbackManifest.parse(_manifestJson);
      expect(m.dataVintage, '2026-11-18');
      expect(m.overtureRelease, '2026-11-18.0');
      expect(m.attribution, contains('OpenStreetMap'));
      expect(m.bandsM, kSetbackBandsM);
      expect(m.packs.keys, unorderedEquals(['ca-ns', 'us-me']));
      final ns = m.packs['ca-ns']!;
      expect(ns.sha256, 'abc');
      expect(ns.sizeBytes, 12345);
      expect(m.vintageLabel, 'Nov 2026');
    });

    test('resolves relative pack files next to the manifest', () {
      final m = SetbackManifest.parse(_manifestJson);
      const url =
          'https://github.com/markCwatson/atlix-land-data/releases/download/setbacks-latest/setback-manifest.json';
      expect(
        m.packs['us-me']!.downloadUri(url).toString(),
        'https://github.com/markCwatson/atlix-land-data/releases/download/setbacks-latest/us-me.pmtiles',
      );
      expect(
        m.packs['ca-ns']!.downloadUri(url).toString(),
        'https://example.com/r/ca-ns.pmtiles',
      );
    });

    test('defaults missing attribution and bands', () {
      final m = SetbackManifest.fromJson({'data_vintage': '2026-12-01'});
      expect(m.attribution, SetbackManifest.defaultAttribution);
      expect(m.bandsM, kSetbackBandsM);
      expect(m.packs, isEmpty);
    });

    test('flags installed packs whose sha256 changed', () {
      final m = SetbackManifest.parse(_manifestJson);
      expect(
        SetbackPackService.packsNeedingUpdate(
          m,
          {'ca-ns': 'old', 'us-me': 'def'},
          ['ca-ns', 'us-me', 'us-vt'],
        ),
        ['ca-ns'],
      );
    });
  });

  group('formatDataVintage', () {
    test('formats ISO dates as Mon YYYY', () {
      expect(formatDataVintage('2026-11-18'), 'Nov 2026');
      expect(formatDataVintage('2027-01'), 'Jan 2027');
      expect(formatDataVintage('2026-11-18.0'), 'Nov 2026');
    });
    test('returns null for bad input', () {
      expect(formatDataVintage(null), isNull);
      expect(formatDataVintage(''), isNull);
      expect(formatDataVintage('2026-13-01'), isNull);
      expect(formatDataVintage('Nov 2026'), isNull);
    });
  });

  group('setback rules', () {
    test('region ids from RegionLookup codes', () {
      expect(setbackRegionIdForCode('NS'), 'ca-ns');
      expect(setbackRegionIdForCode('ME'), 'us-me');
      expect(setbackRegionIdForCode(null), isNull);
    });

    test('Nova Scotia is verified with 183 / 402 m bands', () {
      final r = SetbackRules.forRegion('ca-ns');
      expect(r.verified, isTrue);
      expect(r.isFallback, isFalse);
      expect(r.citation, contains('144/1989'));
      final ranges = r.bandRanges();
      expect(ranges.map((e) => (e.lo, e.hi)).toList(), [(0, 183), (183, 402)]);
      final rows = r.legendRows();
      expect(rows.first.label, contains('All weapons'));
      expect(rows.last.label, contains('Rifle / slug'));
    });

    test('statutory distances snap up to the next band', () {
      expect(snapToBand(91.44), 100); // 100 yd / 300 ft
      expect(snapToBand(137.16), 150); // 150 yd / 450 ft
      expect(snapToBand(152.4), 183); // 500 ft
      expect(snapToBand(182.88), 183); // 200 yd
      expect(snapToBand(402.34), 402); // 440 yd
      expect(snapToBand(900), 500);
      expect(SetbackRules.forRegion('us-pa').zones.single.bandM, 150);
      expect(
        SetbackRules.forRegion('us-me').zones.single.restriction,
        SetbackRestriction.withoutPermission,
      );
    });

    test('unknown or unlisted regions get the flagged fallback', () {
      final on = SetbackRules.forRegion('ca-on');
      expect(on.isFallback, isTrue);
      expect(on.verified, isFalse);
      expect(on.name, 'Ontario');
      expect(SetbackRules.forRegion(null).isFallback, isTrue);
      expect(SetbackRules.allRegionIds.length, 63);
      for (final id in SetbackRules.specificRegionIds) {
        expect(SetbackRules.allRegionIds, contains(id));
      }
    });

    test('band filter expression', () {
      expect(setbackBandFilter(183, 402), [
        'all',
        [
          '>',
          [
            'to-number',
            ['get', 'band_m'],
          ],
          183,
        ],
        [
          '<=',
          [
            'to-number',
            ['get', 'band_m'],
          ],
          402,
        ],
      ]);
    });
  });
}
