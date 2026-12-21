import 'dart:convert';
import 'dart:io';

import 'package:atlix/screens/map/map_screen.dart';
import 'package:atlix/services/land_pack_service.dart';
import 'package:atlix/services/parcel_pack_service.dart';
import 'package:atlix/services/pmtiles_reader.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const sampleIndexJson = '''
  {
    "version": 1,
    "generated": "2026-12-21",
    "release_tag": "parcels-v1",
    "min_zoom": 12,
    "max_zoom": 14,
    "source_layer": "parcels",
    "packs": [
      {
        "id": "us-vt-north",
        "region": "us-vt",
        "name": "Vermont (North)",
        "file": "us-vt-north.pmtiles",
        "url": "https://github.com/markCwatson/atlix-land-data/releases/download/parcels-v1/us-vt-north.pmtiles",
        "size": 18500000,
        "sha256": "aaa111",
        "bounds": [-73.44, 43.84, -71.46, 45.02],
        "parcels": 214357,
        "has_owner": true,
        "source": "Vermont Center for Geographic Information (VCGI)",
        "license": "Vermont Open Data (Public Domain)"
      },
      {
        "id": "us-vt-south",
        "region": "us-vt",
        "name": "Vermont (South)",
        "file": "us-vt-south.pmtiles",
        "size": 12400000,
        "sha256": "bbb222",
        "bounds": [-73.44, 42.72, -72.15, 43.95],
        "parcels": 129891,
        "has_owner": true,
        "source": "Vermont Center for Geographic Information (VCGI)",
        "license": "Vermont Open Data (Public Domain)"
      },
      {
        "id": "ca-nb-se",
        "region": "ca-nb",
        "name": "New Brunswick (Southeast)",
        "file": "ca-nb-se.pmtiles",
        "size": 15200000,
        "sha256": "ccc333",
        "bounds": [-66.25, 45.05, -63.77, 46.50],
        "parcels": 180000,
        "has_owner": false,
        "source": "GeoNB / Service New Brunswick",
        "license": "Open Government Licence - New Brunswick"
      },
      {
        "id": "../bad-id",
        "region": "xx",
        "name": "Invalid",
        "file": "bad.pmtiles",
        "bounds": [-180, -90, 180, 90]
      }
    ]
  }
  ''';

  group('ParcelIndex & ParcelPackInfo', () {
    test('parses valid packs and ignores invalid ids', () {
      final idx = ParcelIndex.parse(sampleIndexJson);
      expect(idx.version, 1);
      expect(idx.releaseTag, 'parcels-v1');
      expect(idx.minZoom, 12);
      expect(idx.maxZoom, 14);
      expect(idx.sourceLayer, kParcelSourceLayer);
      expect(idx.packs.length, 3);
      expect(idx.packById('../bad-id'), isNull);

      final vtN = idx.packById('us-vt-north')!;
      expect(vtN.region, 'us-vt');
      expect(vtN.hasOwner, isTrue);
      expect(vtN.parcels, 214357);
      expect(
        vtN.downloadUri('https://example.com/releases/parcels-index.json').toString(),
        'https://github.com/markCwatson/atlix-land-data/releases/download/parcels-v1/us-vt-north.pmtiles',
      );

      final nbSe = idx.packById('ca-nb-se')!;
      expect(nbSe.hasOwner, isFalse);
      // Relative file resolves against indexUrl when url is omitted
      expect(
        nbSe.downloadUri('https://example.com/releases/parcels-index.json').toString(),
        'https://example.com/releases/ca-nb-se.pmtiles',
      );
    });

    test('packsForPoint matches single, overlapping, and outside coordinates', () {
      final idx = ParcelIndex.parse(sampleIndexJson);

      // Burlington, VT -> North only
      final burlington = idx.packsForPoint(44.4759, -73.2121);
      expect(burlington.map((p) => p.id), ['us-vt-north']);

      // Overlap strip near lat 43.90 -> both VT chunks
      final overlap = idx.packsForPoint(43.90, -72.80);
      expect(overlap.map((p) => p.id), unorderedEquals(['us-vt-north', 'us-vt-south']));

      // Moncton, NB -> SE chunk
      final moncton = idx.packsForPoint(46.0878, -64.7782);
      expect(moncton.map((p) => p.id), ['ca-nb-se']);

      // Halifax, NS -> outside current prototype coverage
      expect(idx.packsForPoint(44.6488, -63.5752), isEmpty);
    });

    test('packsIntersectingBounds matches offline region boxes', () {
      final idx = ParcelIndex.parse(sampleIndexJson);

      // Box spanning central Vermont [south, west, north, east]
      final vtBox = idx.packsIntersectingBounds(43.50, -73.00, 44.20, -72.20);
      expect(vtBox.map((p) => p.id), unorderedEquals(['us-vt-north', 'us-vt-south']));

      // Box in southern NB
      final nbBox = idx.packsIntersectingBounds(45.50, -65.50, 46.20, -64.50);
      expect(nbBox.map((p) => p.id), ['ca-nb-se']);

      // Box in western Canada -> no match
      expect(idx.packsIntersectingBounds(49.0, -123.5, 49.5, -122.5), isEmpty);
    });

    test('packsNeedingUpdate flags only changed sha256 hashes', () {
      final idx = ParcelIndex.parse(sampleIndexJson);
      final stale = ParcelPackService.packsNeedingUpdate(
        idx,
        {
          'us-vt-north': 'aaa111', // unchanged
          'us-vt-south': 'old999', // changed
          'ca-nb-se': 'ccc333', // unchanged
        },
        ['us-vt-north', 'us-vt-south', 'ca-nb-se'],
      );
      expect(stale, ['us-vt-south']);
    });
  });

  group('ParcelFeatureInfo', () {
    test('decodes US parcel with owner name and formats acreage', () {
      final idx = ParcelIndex.parse(sampleIndexJson);
      final info = ParcelFeatureInfo.fromProperties(
        {
          'pid': '123-456-78901',
          'owner': 'GREEN MOUNTAIN FORESTRY LLC',
          'acres': 42.5,
          'owner_type': 'Woodland',
          'address': '100 Pine Rd, Stowe, VT',
          'county': 'Stowe',
          'region': 'us-vt',
        },
        index: idx,
      );
      expect(info.pid, '123-456-78901');
      expect(info.owner, 'GREEN MOUNTAIN FORESTRY LLC');
      expect(info.acreageLabel, '42.50 ac (17.20 ha)');
      expect(info.regionHasOwner, isTrue);
      expect(info.source, contains('VCGI'));
    });

    test('decodes Canadian parcel without owner name', () {
      final idx = ParcelIndex.parse(sampleIndexJson);
      final info = ParcelFeatureInfo.fromProperties(
        {
          'pid': '00123456',
          'acres': 17.19,
          'county': 'Carleton County',
          'region': 'ca-nb',
        },
        index: idx,
      );
      expect(info.pid, '00123456');
      expect(info.owner, isNull);
      expect(info.regionHasOwner, isFalse);
      expect(info.source, contains('GeoNB'));
    });
  });

  group('PMTiles loopback serving via LandPackService', () {
    test('serves registered parcel PMTiles archive over 127.0.0.1', () async {
      final archive = await PmtilesArchive.open('test/fixtures/land_tiny.pmtiles');
      const testId = 'test-vt';
      final key = '${ParcelPackService.serverPrefix}$testId';
      LandPackService.instance.externalArchives[key] = archive;
      addTearDown(() async {
        LandPackService.instance.externalArchives.remove(key);
        await archive.close();
      });

      final started = await LandPackService.instance.ensureServer();
      expect(started, isTrue);

      final url = ParcelPackService.instance
          .tileUrlTemplate(testId)
          .replaceAll('{z}', '0')
          .replaceAll('{x}', '0')
          .replaceAll('{y}', '0');

      final client = HttpClient();
      addTearDown(client.close);
      final req = await client.getUrl(Uri.parse(url));
      final resp = await req.close();
      expect(resp.statusCode, 200);
      final bytes = await resp.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
      expect(bytes, isNotEmpty);
      expect(latin1.decode(bytes, allowInvalid: true), contains('public_land'));
    });
  });
}
