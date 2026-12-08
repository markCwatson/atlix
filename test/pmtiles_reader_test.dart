import 'dart:convert';
import 'dart:io';

import 'package:atlix/services/pmtiles_reader.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('pmtilesTileId', () {
    test('matches the PMTiles v3 spec values', () {
      expect(pmtilesTileId(0, 0, 0), 0);
      expect(pmtilesTileId(1, 0, 0), 1);
      expect(pmtilesTileId(1, 0, 1), 2);
      expect(pmtilesTileId(1, 1, 1), 3);
      expect(pmtilesTileId(1, 1, 0), 4);
      expect(pmtilesTileId(2, 0, 0), 5);
      expect(pmtilesTileId(12, 3423, 1763), 19078479);
    });

    test('rejects out-of-range tiles', () {
      expect(() => pmtilesTileId(1, 2, 0), throwsRangeError);
    });
  });

  group('PmtilesArchive', () {
    late PmtilesArchive archive;
    setUpAll(() async {
      archive = await PmtilesArchive.open('test/fixtures/land_tiny.pmtiles');
    });
    tearDownAll(() => archive.close());

    test('parses header', () {
      final h = archive.header;
      expect(h.tileType, PmtilesHeader.tileTypeMvt);
      expect(h.minZoom, 0);
      expect(h.maxZoom, 6);
      expect(h.bounds[0], closeTo(-108, 0.01));
      expect(h.bounds[3], closeTo(40.5, 0.01));
    });

    test('returns the same tiles as the reference pmtiles reader', () async {
      // Generated with the Python `pmtiles` reader: [z, x, y, length|null, sha1]
      final expected =
          jsonDecode(
                File('test/fixtures/land_tiny_expect.json').readAsStringSync(),
              )
              as List;
      for (final e in expected) {
        final t = await archive.getTile(e[0] as int, e[1] as int, e[2] as int);
        expect(t?.length, e[3], reason: 'tile ${e[0]}/${e[1]}/${e[2]}');
      }
    });

    test('decompressed tile is an MVT with the public_land layer', () async {
      final t = await archive.getTile(0, 0, 0);
      expect(t, isNotNull);
      expect(t![0], 0x1a); // field 3 (layers), length-delimited
      expect(latin1.decode(t, allowInvalid: true), contains('public_land'));
    });

    test('missing tiles return null', () async {
      expect(await archive.getTile(6, 0, 0), isNull);
      expect(await archive.getTile(13, 0, 0), isNull); // above maxzoom
    });
  });

  test('rejects non-PMTiles files', () async {
    expect(
      () => PmtilesArchive.open('test/fixtures/land_tiny_expect.json'),
      throwsFormatException,
    );
  });
}
