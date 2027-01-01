import 'dart:async';
import 'dart:convert';

import 'package:atlix/services/live_land_layers.dart';
import 'package:atlix/services/nl_crown_titles_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('NlCrownTitlesService', () {
    test('snaps viewport bounds outward to the cache grid', () {
      final s = NlCrownTitlesService.snapBounds([-52.751, 47.551, -52.702, 47.589]);
      expect(s[0], closeTo(-52.76, 1e-9));
      expect(s[1], closeTo(47.54, 1e-9));
      expect(s[2], closeTo(-52.70, 1e-9));
      expect(s[3], closeTo(47.60, 1e-9));
    });

    test('builds a WGS84 bbox GeoJSON query with paging', () {
      final uri = NlCrownTitlesService.buildQueryUri(
        [-52.76, 47.54, -52.70, 47.60],
        offset: 2000,
      );
      expect(uri.path, endsWith('/MapServer/3/query'));
      expect(uri.queryParameters['geometryType'], 'esriGeometryEnvelope');
      expect(uri.queryParameters['inSR'], '4326');
      expect(uri.queryParameters['outSR'], '4326');
      expect(uri.queryParameters['f'], 'geojson');
      expect(uri.queryParameters['resultOffset'], '2000');
      expect(uri.queryParameters['geometry'], '-52.76000,47.54000,-52.70000,47.60000');
    });

    test('pages while the transfer limit is exceeded and caches the result', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        final offset = int.parse(req.url.queryParameters['resultOffset']!);
        final more = offset == 0;
        return http.Response(
          jsonEncode({
            'type': 'FeatureCollection',
            'features': [
              {'type': 'Feature', 'properties': {'OBJECTID': offset + 1}, 'geometry': null},
            ],
            if (more) 'exceededTransferLimit': true,
          }),
          200,
        );
      });
      final svc = NlCrownTitlesService(client: client);
      final a = await svc.fetchViewport([-52.751, 47.551, -52.702, 47.589]);
      expect(a, isNotNull);
      expect((jsonDecode(a!) as Map)['features'], hasLength(2));
      expect(calls, 2);
      final b = await svc.fetchViewport([-52.750, 47.552, -52.703, 47.588]);
      expect(b, a);
      expect(calls, 2); // snapped bbox hit the cache
    });

    test('deduplicates concurrent fetches for the same viewport', () async {
      var calls = 0;
      final gate = Completer<void>();
      final svc = NlCrownTitlesService(
        client: MockClient((_) async {
          calls++;
          await gate.future;
          return http.Response(
            jsonEncode({'type': 'FeatureCollection', 'features': []}),
            200,
          );
        }),
      );
      final a = svc.fetchViewport([-52.751, 47.551, -52.702, 47.589]);
      final b = svc.fetchViewport([-52.750, 47.552, -52.703, 47.588]);
      final other = svc.fetchViewport([-53.751, 47.551, -53.702, 47.589]);
      await Future<void>.delayed(Duration.zero);
      expect(calls, 2);
      gate.complete();
      final results = await Future.wait([a, b, other]);
      expect(results[0], isNotNull);
      expect(results[1], results[0]);
      expect(calls, 2);

      svc.clearCache();
      await svc.fetchViewport([-52.751, 47.551, -52.702, 47.589]);
      expect(calls, 3);
    });

    test('reads title details from a drawn feature', () {
      final hit = NlCrownTitlesService.parseDrawnFeature(<Object?, Object?>{
        'OBJECTID': 18838,
        'TITLENO': '81972',
        'TITLETYPE': 'Issued - Licence',
      });
      expect(hit!.label, 'Issued - Licence, Title 81972');
      expect(hit.isGrant, isFalse);
    });

    test('returns null instead of throwing when offline', () async {
      final svc = NlCrownTitlesService(
        client: MockClient((_) async => throw Exception('offline')),
      );
      expect(await svc.fetchViewport([-52.75, 47.55, -52.70, 47.59]), isNull);
      final p = await svc.queryPoint(47.55, -52.75);
      expect(p.failed, isTrue);
      expect(p.hit, isNull);
    });

    test('parses a Crown title point hit and ignores title number 0', () {
      final hit = NlCrownTitlesService.parsePointResponse({
        'features': [
          {
            'attributes': {
              'OBJECTID': 73376,
              'TITLENO': '0',
              'TITLETYPE': 'Issued - Grant',
              'SHAPE_Area': 40468.564224,
            },
          },
        ],
      });
      expect(hit, isNotNull);
      expect(hit!.label, 'Issued - Grant');
      expect(hit.acres, closeTo(10, 0.01));
      expect(NlCrownTitlesService.parsePointResponse({'features': []}), isNull);
    });

    test('draws grants separately and keeps other titles as Crown', () async {
      final types = <String?>[
        'Issued - Grant',
        'Issued - Lease',
        'Issued - Licence',
        'Issued - Easement',
        null,
      ];
      final svc = NlCrownTitlesService(
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'type': 'FeatureCollection',
              'features': [
                for (var i = 0; i < types.length; i++)
                  {
                    'type': 'Feature',
                    'properties': {
                      'OBJECTID': i + 1,
                      'TITLENO': '${i + 1}',
                      'TITLETYPE': types[i],
                    },
                    'geometry': null,
                  },
              ],
            }),
            200,
          ),
        ),
      );
      final body = await svc.fetchViewport([-52.75, 47.55, -52.70, 47.59]);
      final features = (jsonDecode(body!) as Map)['features'] as List;
      expect(
        features.map((f) => (f as Map)['properties']['atlix_grant']).toList(),
        [true, false, false, false, false],
      );
      for (var i = 0; i < types.length; i++) {
        final props = (features[i] as Map)['properties'];
        expect(
          NlCrownTitlesService.parseDrawnFeature(props)!.isGrant,
          i == 0,
        );
      }
      expect(NlCrownTitlesService.crownFilter, [
        '!',
        NlCrownTitlesService.grantFilter,
      ]);
    });

    test('NL bounds guard', () {
      expect(NlCrownTitlesService.inNewfoundlandLabrador(47.56, -52.71), isTrue);
      expect(NlCrownTitlesService.inNewfoundlandLabrador(53.3, -60.4), isTrue);
      expect(NlCrownTitlesService.inNewfoundlandLabrador(44.65, -63.57), isFalse);
    });
  });

  test('NWT federally managed lands gap source is selected in NWT', () {
    final ids = LiveLandLayers.publicLandGapSourcesForPoint(62.4540, -114.3718)
        .map((s) => s.id);
    expect(ids, containsAll(['nt_federal', 'ca_clss']));
    final src = LiveLandLayers.publicLandGapSources
        .firstWhere((s) => s.id == 'nt_federal');
    expect(src.tileUrlTemplate, contains('PlanningCadastre_LCC'));
    expect(src.tileUrlTemplate, contains('{bbox-epsg-3857}'));
    expect(
      LiveLandLayers.publicLandGapSourcesForPoint(44.65, -63.58).map((s) => s.id),
      isNot(contains('nt_federal')),
    );
  });
}
