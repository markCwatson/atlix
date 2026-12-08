import 'dart:io';

import 'package:atlix/services/land_pack_service.dart';
import 'package:atlix/services/region_lookup.dart';
import 'package:flutter_test/flutter_test.dart';

LandPackRegion _r(String id, {String province = '', List<double>? cover}) =>
    LandPackRegion(
      id: id,
      name: id,
      country: 'CA',
      province: province,
      cover: cover,
      file: 'ca/$id.pmtiles',
      bytes: 1,
      minZoom: 4,
      maxZoom: 12,
      bounds: const [-180, -85, 180, 85],
    );

void main() {
  group('LandPackRegion.fromJson', () {
    test('reads province and cover for split packs', () {
      final r = LandPackRegion.fromJson({
        'id': 'ca-ON2',
        'name': 'Ontario',
        'country': 'CA',
        'province': 'ON',
        'file': 'ca/ca-ON2.pmtiles',
        'bytes': 10,
        'minzoom': 4,
        'maxzoom': 12,
        'bounds': [-85, 41.6, -74.3, 56.9],
        'cover': [-84.0, -90, 180, 90],
      });
      expect(r.province, 'ON');
      expect(r.cover, [-84.0, -90.0, 180.0, 90.0]);
      expect(r.file, 'ca/ca-ON2.pmtiles');
    });

    test('US entries have no cover', () {
      final r = LandPackRegion.fromJson({
        'id': 'us-CO',
        'name': 'Colorado',
        'file': 'us/us-CO.pmtiles',
      });
      expect(r.cover, isNull);
      expect(r.province, '');
    });
  });

  group('resolveCaPackId', () {
    final regions = [
      _r('ca-NS', province: 'NS'),
      _r('ca-ON1', province: 'ON', cover: [-180, -90, -84, 90]),
      _r('ca-ON2', province: 'ON', cover: [-84, -90, 180, 90]),
      _r('us-ME'),
    ];
    test('whole-province pack', () {
      expect(LandPackService.resolveCaPackId('NS', -63.5, regions), 'ca-NS');
    });
    test('split province picks the band by longitude', () {
      expect(LandPackService.resolveCaPackId('ON', -89.2, regions), 'ca-ON1');
      expect(LandPackService.resolveCaPackId('ON', -79.4, regions), 'ca-ON2');
    });
    test('unknown province falls back to the plain id', () {
      expect(LandPackService.resolveCaPackId('NU', -68.5, regions), 'ca-NU');
      expect(LandPackService.resolveCaPackId('QC', -71.2, const []), 'ca-QC');
    });
  });

  group('every province resolves through RegionLookup', () {
    setUpAll(() {
      RegionLookup.loadFromBytes(
        File('assets/models/region_polygons.bin').readAsBytesSync(),
      );
    });
    const capitals = <String, List<double>>{
      'AB': [53.5461, -113.4938], // Edmonton
      'BC': [48.4284, -123.3656], // Victoria
      'MB': [49.8951, -97.1384], // Winnipeg
      'NB': [45.9636, -66.6431], // Fredericton
      'NL': [47.5615, -52.7126], // St. John's
      'NS': [44.6488, -63.5752], // Halifax
      'NT': [62.4540, -114.3718], // Yellowknife
      'NU': [63.7467, -68.5170], // Iqaluit
      'ON': [48.3809, -89.2477], // Thunder Bay
      'PE': [46.2382, -63.1311], // Charlottetown
      'QC': [46.8139, -71.2080], // Quebec City
      'SK': [50.4452, -104.6189], // Regina
      'YT': [60.7212, -135.0568], // Whitehorse
    };
    capitals.forEach((code, ll) {
      test(code, () {
        expect(RegionLookup.lookup(ll[0], ll[1]), code);
      });
    });
  });
}
