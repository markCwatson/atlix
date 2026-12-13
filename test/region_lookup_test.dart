import 'dart:convert';
import 'dart:io';

import 'package:atlix/services/region_lookup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() async {
    final bytes = File('assets/models/region_polygons.bin').readAsBytesSync();
    // Same decoder used by RegionLookup.init(); inject via the public API.
    RegionLookup.loadFromBytes(bytes);
  });

  group('RegionLookup', () {
    const cases = <String, List<double>>{
      // city: [lat, lon]
      'ON': [43.6532, -79.3832], // Toronto
      'NY': [40.7128, -74.0060], // New York City
      'NY2': [42.8864, -78.8784], // Buffalo
      'MN': [44.9778, -93.2650], // Minneapolis
      'WI': [43.0389, -87.9065], // Milwaukee
      'IN': [39.7684, -86.1581], // Indianapolis
      'QC': [45.5019, -73.5674], // Montreal
      'NS': [44.6488, -63.5752], // Halifax
      'PE': [46.2382, -63.1311], // Charlottetown
      'PA': [39.9526, -75.1652], // Philadelphia
      'NJ': [40.7357, -74.1724], // Newark
      'BC': [49.2827, -123.1207], // Vancouver
      'WA': [47.6062, -122.3321], // Seattle
      'AK': [61.2181, -149.9003], // Anchorage
      'CA': [34.0522, -118.2437], // Los Angeles
      'TX': [29.7604, -95.3698], // Houston
    };
    cases.forEach((key, ll) {
      final expected = key.replaceAll(RegExp(r'\d'), '');
      test('$key $ll', () {
        expect(RegionLookup.lookup(ll[0], ll[1]), expected);
      });
    });

    test('outside US/Canada returns null', () {
      expect(RegionLookup.lookup(51.5074, -0.1278), isNull); // London
      expect(RegionLookup.lookup(0, -140), isNull); // Pacific
    });

    test('metadata regions use codes the lookup can return', () {
      final meta =
          jsonDecode(
                File('assets/models/plant_metadata.json').readAsStringSync(),
              )
              as List;
      final codes = <String>{};
      for (final e in meta) {
        codes.addAll((e['regions'] as List).cast<String>());
      }
      expect(codes.length, lessThanOrEqualTo(63));
      expect(codes.contains('DC'), isFalse);
      // Not every species is listed everywhere any more
      final sizes = meta.map((e) => (e['regions'] as List).length).toList();
      expect(sizes.where((s) => s >= 63).length, 0);
    });
  });
}
