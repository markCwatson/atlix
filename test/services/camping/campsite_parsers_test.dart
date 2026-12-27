import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:atlix/models/campsite.dart';
import 'package:atlix/services/camping/campsite_parsers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Parks Canada GeoJSON parser (recorded live Banff fixture)', () {
    final fixture = <String, dynamic>{
      'type': 'FeatureCollection',
      'features': [
        {
          'type': 'Feature',
          'id': 1,
          'geometry': {'type': 'Point', 'coordinates': [-115.524268, 51.192131]},
          'properties': {
            'OBJECTID': 1,
            'Name_e': 'Tunnel Mountain Village I',
            'Nom_f': 'Mont-Tunnel (Village I)',
            'URL_e': 'BAN-TMV1-C24',
            'Site_Num_Site': 'C24',
            'Accommodation_Type': 'Camping',
          },
        },
        {
          'type': 'Feature',
          'id': 2,
          'geometry': {'type': 'Point', 'coordinates': [-115.519564, 51.191826]},
          'properties': {
            'OBJECTID': 2,
            'Name_e': 'Tunnel Mountain Village I',
            'Nom_f': 'Mont-Tunnel (Village I)',
            'URL_e': 'https://parks.canada.ca/pn-np/ab/banff/activ/camping',
            'Site_Num_Site': 'B2',
            'Accommodation_Type': 'Camping',
          },
        },
        {
          'type': 'Feature',
          'id': 3,
          'geometry': {'type': 'Point', 'coordinates': [-115.9012, 51.4210]},
          'properties': {
            'OBJECTID': 3,
            'Name_e': 'Luellen Lake Backcountry',
            'URL_e': 'https://parks.canada.ca/pn-np/ab/banff/activ/arrierepays-backcountry',
            'Site_Num_Site': '1',
            'Accommodation_Type': 12,
          },
        },
      ],
    };

    test('groups multi-site campground and preserves individual sites', () {
      final sites = parseParksCanadaGeoJson(fixture);
      // 1 grouped Tunnel Mountain + 2 individual sites + 1 single backcountry site = 4
      expect(sites.length, 4);

      final cg = sites.firstWhere(
        (s) => s.name == 'Tunnel Mountain Village I' && s.type == CampsiteType.developed,
      );
      expect(cg.source, CampsiteSource.parksCanada);
      expect(cg.siteCount, 2);
      expect(cg.url, 'https://parks.canada.ca/pn-np/ab/banff/activ/camping');
      expect(cg.lat, closeTo(51.191978, 0.0005));

      final individuals = sites.where((s) => s.type == CampsiteType.individualSite).toList();
      expect(individuals.length, 2);
      expect(individuals.map((s) => s.siteNumber), containsAll(['C24', 'B2']));
      expect(individuals.every((s) => s.url!.startsWith('https://')), isTrue);

      final bc = sites.firstWhere((s) => s.name == 'Luellen Lake Backcountry');
      expect(bc.type, CampsiteType.primitiveDispersed);
      expect(bc.rv, isFalse);
    });
  });

  group('BLM GeoJSON parser (recorded live Utah fixtures)', () {
    test('parses layer 2 campground, layer 3 developed, layer 4 primitive', () {
      final layer2 = parseBlmGeoJson({
        'features': [
          {
            'id': 65049,
            'geometry': {'type': 'Point', 'coordinates': [-109.793759, 38.560595]},
            'properties': {
              'OBJECTID': 65049,
              'FET_SUBTYPE': 'Campground',
              'FET_NAME': 'Cowboy Camp Camping Area',
              'ADMIN_ST': 'UT',
              'WEB_LINK': null,
            },
          },
        ],
      }, layerId: 2);
      expect(layer2.length, 1);
      expect(layer2.first.type, CampsiteType.developed);
      expect(layer2.first.agency, 'BLM (UT)');

      final layer3 = parseBlmGeoJson({
        'features': [
          {
            'id': 65079,
            'geometry': {'type': 'Point', 'coordinates': [-109.814219, 38.584295]},
            'properties': {
              'OBJECTID': 65079,
              'FET_SUBTYPE': 'Campsite - Developed - Reservable - Fee',
              'FET_NAME': 'Horsethief Campground',
              'ADMIN_ST': 'UT',
            },
          },
        ],
      }, layerId: 3);
      expect(layer3.first.fee, CampsiteFee.fee);
      expect(layer3.first.reservable, isTrue);

      final layer4 = parseBlmGeoJson({
        'features': [
          {
            'id': 66640,
            'geometry': {'type': 'Point', 'coordinates': [-109.588939, 38.083110]},
            'properties': {
              'OBJECTID': 66640,
              'FET_SUBTYPE': 'Campsite - Primitive - Non Reservable - No Fee',
              'FET_NAME': 'Bridger Jack Mesa Designated Dispersed Camping',
              'ADMIN_ST': 'UT',
            },
          },
        ],
      }, layerId: 4);
      expect(layer4.first.type, CampsiteType.primitiveDispersed);
      expect(layer4.first.fee, CampsiteFee.free);
      expect(layer4.first.reservable, isFalse);
    });
  });

  group('USFS GeoJSON parser (recorded live Colorado NF fixture)', () {
    test('parses camping sites and filters out non-camping site types', () {
      final sites = parseUsfsGeoJson({
        'features': [
          {
            'id': 10,
            'geometry': {'type': 'Point', 'coordinates': [-105.535071, 39.511060]},
            'properties': {
              'objectid': 10,
              'site_id': 'CO-1',
              'public_site_name': 'Meridian Campground',
              'site_type': 'CAMPGROUND',
              'development_scale': '3',
              'fee_charged': 'Y',
              'activity_type_list': 'CAMPING, TENT | CAMPING, TRAILER | FISHING',
              'rec1stop_url': 'https://www.recreation.gov/camping/campgrounds/10165445',
            },
          },
          {
            'id': 11,
            'geometry': {'type': 'Point', 'coordinates': [-105.4, 39.4]},
            'properties': {
              'objectid': 11,
              'site_name': 'Trailhead Picnic Area',
              'site_type': 'PICNIC SITE',
            },
          },
        ],
      });
      expect(sites.length, 1);
      final s = sites.first;
      expect(s.name, 'Meridian Campground');
      expect(s.type, CampsiteType.developed);
      expect(s.fee, CampsiteFee.fee);
      expect(s.reservable, isTrue);
      expect(s.tent, isTrue);
      expect(s.rv, isTrue);
    });
  });

  group('Recreation.gov RIDB parser & bundled gzipped asset', () {
    test('decodes bundled assets/camping/ridb_campgrounds.json.gz', () {
      final f = File('assets/camping/ridb_campgrounds.json.gz');
      expect(f.existsSync(), isTrue);
      final raw = const GZipDecoder().decodeBytes(f.readAsBytesSync());
      final rows = jsonDecode(utf8.decode(raw)) as List<dynamic>;
      final sites = parseRidbCompactRows(rows);
      expect(sites.length, greaterThan(5000));
      expect(sites.first.source, CampsiteSource.recreationGov);
      expect(sites.first.url, startsWith('https://www.recreation.gov/camping/campgrounds/'));
    });

    test('deduplicateCampsites merges USFS record matching RIDB facility ID', () {
      const ridb = Campsite(
        id: 'ridb_10165445',
        source: CampsiteSource.recreationGov,
        name: 'Meridian Campground',
        type: CampsiteType.developed,
        fee: CampsiteFee.unknown,
        reservable: true,
        url: 'https://www.recreation.gov/camping/campgrounds/10165445',
        lat: 39.511,
        lon: -105.535,
        agency: 'Recreation.gov',
      );
      const usfs = Campsite(
        id: 'usfs_CO-1',
        source: CampsiteSource.usfs,
        name: 'Meridian Campground',
        type: CampsiteType.developed,
        fee: CampsiteFee.fee,
        tent: true,
        rv: true,
        url: 'https://www.recreation.gov/camping/campgrounds/10165445',
        lat: 39.511,
        lon: -105.535,
        agency: 'USFS',
      );
      final merged = deduplicateCampsites([ridb, usfs]);
      expect(merged.length, 1);
      expect(merged.first.id, 'ridb_10165445');
      expect(merged.first.fee, CampsiteFee.fee);
      expect(merged.first.tent, isTrue);
      expect(merged.first.rv, isTrue);
      expect(merged.first.agency, 'USFS');
    });
  });
}
