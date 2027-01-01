import 'dart:convert';

import 'package:atlix/services/live_land_layers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('LiveLandLayers.regionForPoint', () {
    test('resolves Maritime provinces accurately', () {
      // Halifax, NS
      expect(LiveLandLayers.regionForPoint(44.6488, -63.5752), LiveLandRegion.ns);
      // Sydney / Cape Breton, NS
      expect(LiveLandLayers.regionForPoint(46.1368, -60.1942), LiveLandRegion.ns);
      // Charlottetown, PEI
      expect(LiveLandLayers.regionForPoint(46.2382, -63.1311), LiveLandRegion.pe);
      // Fredericton, NB
      expect(LiveLandLayers.regionForPoint(45.9636, -66.6431), LiveLandRegion.nb);
      // St. John's, NL
      expect(LiveLandLayers.regionForPoint(47.5615, -52.7126), LiveLandRegion.nl);
    });

    test('resolves central, western, and territorial Canada', () {
      // Quebec City, QC
      expect(LiveLandLayers.regionForPoint(46.8139, -71.2080), LiveLandRegion.qc);
      // Toronto, ON
      expect(LiveLandLayers.regionForPoint(43.6532, -79.3832), LiveLandRegion.on);
      // Winnipeg, MB
      expect(LiveLandLayers.regionForPoint(49.8951, -97.1384), LiveLandRegion.mb);
      // Regina, SK
      expect(LiveLandLayers.regionForPoint(50.4452, -104.6189), LiveLandRegion.sk);
      // Calgary, AB
      expect(LiveLandLayers.regionForPoint(51.0447, -114.0719), LiveLandRegion.ab);
      // Vancouver, BC
      expect(LiveLandLayers.regionForPoint(49.2827, -123.1207), LiveLandRegion.bc);
      // Whitehorse, YT
      expect(LiveLandLayers.regionForPoint(60.7212, -135.0568), LiveLandRegion.yt);
      // Yellowknife, NT
      expect(LiveLandLayers.regionForPoint(62.4540, -114.3718), LiveLandRegion.nt);
      // Iqaluit, NU
      expect(LiveLandLayers.regionForPoint(63.7467, -68.5170), LiveLandRegion.nu);
    });

    test('returns other for US locations', () {
      // Denver, CO
      expect(LiveLandLayers.regionForPoint(39.7392, -104.9903), LiveLandRegion.other);
      // Boston, MA
      expect(LiveLandLayers.regionForPoint(42.3601, -71.0589), LiveLandRegion.other);
    });
  });

  group('LiveLandLayers source selection & URL builders', () {
    test('selects NS parcels and NS NovaRoc + CLSS for Halifax', () {
      final parcels = LiveLandLayers.propertyLineSourcesForPoint(44.65, -63.58);
      expect(parcels.map((s) => s.id), ['ns_parcels']);
      expect(parcels.first.tileUrlTemplate, contains('{bbox-epsg-3857}'));
      expect(parcels.first.tileUrlTemplate, contains('PLAN_NSPRD_WM84'));
      expect(parcels.first.attribution, contains('Service Nova Scotia'));

      final publicGap = LiveLandLayers.publicLandGapSourcesForPoint(44.65, -63.58);
      expect(publicGap.map((s) => s.id), containsAll(['ns_wild', 'ca_clss']));
    });

    test('selects AB, SK, QC, PE, YT supplemental sources without duplicating NB/ON/BC', () {
      expect(
        LiveLandLayers.propertyLineSourcesForPoint(46.24, -63.13).map((s) => s.id),
        ['pe_parcels'],
      );
      expect(
        LiveLandLayers.propertyLineSourcesForPoint(45.96, -66.64),
        isEmpty,
      );
      expect(
        LiveLandLayers.publicLandGapSourcesForPoint(51.04, -114.07).map((s) => s.id),
        containsAll(['ab_green', 'ab_grazing', 'ab_military', 'ca_clss']),
      );
      expect(
        LiveLandLayers.publicLandGapSourcesForPoint(50.45, -104.62).map((s) => s.id),
        containsAll(['sk_crown', 'sk_wild', 'ca_clss']),
      );
      expect(
        LiveLandLayers.publicLandGapSourcesForPoint(46.81, -71.21).map((s) => s.id),
        containsAll(['qc_crown', 'qc_wild', 'ca_clss']),
      );
    });

    test('buildParcelDynamicLayersJson produces valid JSON with PID label', () {
      final dl = LiveLandLayers.buildParcelDynamicLayersJson(0, labelField: 'PID');
      final decoded = jsonDecode(dl) as List;
      expect(decoded, hasLength(1));
      final layer = decoded.first as Map;
      expect(layer['id'], 0);
      expect(layer['drawingInfo']['showLabels'], isTrue);
      expect(layer['drawingInfo']['labelingInfo'][0]['labelExpression'], '[PID]');
    });
  });

  group('LiveLandIdentifyService parsing & caching', () {
    test('parses private NS parcel, skips ROAD_SEG, computes area & Property Online hint', () {
      final parcelJson = {
        'results': [
          {
            'attributes': {'PID': '40925489', 'SOURCE_ID': 'ROAD_SEG', 'SHAPE.AREA': '500'},
          },
          {
            'attributes': {
              'PID': '00144980',
              'SOURCE_ID': 'MU0832',
              'UPDAT_DATE': '20241025',
              'SHAPE.AREA': '40468.564224',
            },
          },
        ],
      };
      final crownJson = {'results': []};

      final res = LiveLandIdentifyService.parseIdentifyResponses(
        region: LiveLandRegion.ns,
        parcelJson: parcelJson,
        crownJson: crownJson,
        parcelSourceName: 'Service Nova Scotia (NSPRD)',
      );

      expect(res.hasHit, isTrue);
      expect(res.isCrownLand, isFalse);
      expect(res.pid, '00144980');
      expect(res.acres, closeTo(10.0, 0.01));
      expect(res.acreageLabel, contains('10.00 ac'));
      expect(res.acreageLabel, contains('4.05 ha'));
      expect(res.updatedDate, '2024-10-25');
      expect(res.ownerLookupHint, contains('Property Online'));
      expect(res.ownerLookupHint, contains('00144980'));
    });

    test('identifies NS Crown land and suppresses private owner lookup hint', () {
      final crownJson = {
        'results': [
          {
            'attributes': {'TENURE': 'Provincial Crown Land'},
          },
        ],
      };
      final res = LiveLandIdentifyService.parseIdentifyResponses(
        region: LiveLandRegion.ns,
        parcelJson: {'results': []},
        crownJson: crownJson,
      );
      expect(res.hasHit, isTrue);
      expect(res.isCrownLand, isTrue);
      expect(res.crownLandName, 'Provincial Crown Land');
      expect(res.ownerLookupHint, isNull);
    });

    test('computes spherical area from WGS84 polygon rings', () {
      // ~100 m x 100 m square near Halifax (lat 44.65)
      const dLat = 0.0009; // ~100 m
      const dLon = 0.00126; // ~100 m at 44.65 N
      final sqMeters = LiveLandIdentifyService.computeRingsAreaSqMeters([
        [
          [-63.60, 44.65],
          [-63.60 + dLon, 44.65],
          [-63.60 + dLon, 44.65 + dLat],
          [-63.60, 44.65 + dLat],
          [-63.60, 44.65],
        ],
      ]);
      expect(sqMeters, isNotNull);
      expect(sqMeters!, greaterThan(8000));
      expect(sqMeters, lessThan(12000));
    });

    test('caches repeated lookups and handles offline errors gracefully', () async {
      int calls = 0;
      final mock = MockClient((req) async {
        calls++;
        if (req.url.host.contains('nsgiwa2')) {
          return http.Response(
            jsonEncode({
              'results': [
                {'attributes': {'PID': '12345678', 'SHAPE.AREA': '8093.71'}},
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'results': []}), 200);
      });
      final svc = LiveLandIdentifyService(client: mock);
      final r1 = await svc.identifyAt(44.6500, -63.6000);
      final r2 = await svc.identifyAt(44.6500, -63.6000);
      expect(r1.pid, '12345678');
      expect(r2.pid, '12345678');
      expect(calls, 2); // second call hit cache

      final failingSvc = LiveLandIdentifyService(
        client: MockClient((_) async => throw Exception('offline')),
      );
      final errRes = await failingSvc.identifyAt(44.6500, -63.6000);
      expect(errRes.errorMessage, contains('internet connection'));
    });

    test('Yukon identify picks the surveyed parcel, not QUAD/GROUP admin areas', () {
      final parcelJson = {
        'results': [
          {
            'layerId': 22,
            'layerName': 'Communities and Subdivisions - Surveyed',
            'attributes': {'ENGLISH_NAME': 'QUAD 105D/11', 'ADMIN_AREA_TYPE': 'QUAD'},
            'geometry': {'rings': [[[-135.0, 60.5], [-134.0, 60.5], [-134.0, 61.0], [-135.0, 60.5]]]},
          },
          {
            'layerId': 23,
            'layerName': 'Legal Survey Annotation',
            'attributes': {'TEXTSTRING': '10'},
          },
          {
            'layerId': 27,
            'layerName': 'Land Parcels Polygon - Surveyed',
            'attributes': {'PARCEL_ID_NUMBER': '8010458', 'GEOMETRY.AREA': '464.5'},
            'geometry': {'rings': [[[-135.0570, 60.7210], [-135.0567, 60.7210], [-135.0567, 60.7212], [-135.0570, 60.7212], [-135.0570, 60.7210]]]},
          },
        ],
      };
      final res = LiveLandIdentifyService.parseIdentifyResponses(
        region: LiveLandRegion.yt,
        parcelJson: parcelJson,
      );
      expect(res.hasHit, isTrue);
      expect(res.pid, '8010458');
      expect(res.acres!, lessThan(1.0));
    });

    test('Yukon admin areas alone are not reported as a parcel', () {
      final res = LiveLandIdentifyService.parseIdentifyResponses(
        region: LiveLandRegion.yt,
        parcelJson: {
          'results': [
            {
              'layerId': 22,
              'layerName': 'Communities and Subdivisions - Surveyed',
              'attributes': {'ENGLISH_NAME': 'GROUP 5'},
              'geometry': {'rings': [[[-135.0, 60.5], [-134.0, 60.5], [-134.0, 61.0], [-135.0, 60.5]]]},
            },
          ],
        },
      );
      expect(res.hasHit, isFalse);
    });

    test('Alberta ATS identify prefers the legal subdivision over section/township', () {
      Map<String, Object?> layer(int id, String name, String? pid) => {
        'layerId': id,
        'layerName': name,
        'attributes': {'PID': ?pid},
      };
      final res = LiveLandIdentifyService.parseIdentifyResponses(
        region: LiveLandRegion.ab,
        parcelJson: {
          'results': [
            layer(2, 'ATS Section with Road Allowance Label Above Hydro', '501024160'),
            layer(7, 'ATS Township Index Outline 1', '501024'),
            layer(19, 'ATS Quarter Section with Road Allowance Outline', '50102416500'),
            layer(20, 'ATS Legal Subdivision with Road Allowance Outline', '50102416080'),
          ],
        },
      );
      expect(res.pid, '50102416080');
    });

    test('supportsRegion is true only where a live lookup exists', () {
      expect(LiveLandIdentifyService.supportsRegion(LiveLandRegion.ns), isTrue);
      expect(LiveLandIdentifyService.supportsRegion(LiveLandRegion.pe), isTrue);
      expect(LiveLandIdentifyService.supportsRegion(LiveLandRegion.ab), isTrue);
      expect(LiveLandIdentifyService.supportsRegion(LiveLandRegion.yt), isTrue);
      expect(LiveLandIdentifyService.supportsRegion(LiveLandRegion.on), isFalse);
      expect(LiveLandIdentifyService.supportsRegion(LiveLandRegion.other), isFalse);
    });

    test('ring area subtracts holes and sums multi-part parcels', () {
      List<List<double>> square(double lon, double lat, double d, bool cw) {
        final pts = <List<double>>[
          [lon, lat],
          [lon, lat + d],
          [lon + d, lat + d],
          [lon + d, lat],
          [lon, lat],
        ];
        return cw ? pts : pts.reversed.toList();
      }
      final outer = square(-63.60, 44.65, 0.009, true);
      final hole = square(-63.597, 44.653, 0.003, false);
      final second = square(-63.50, 44.65, 0.009, true);
      final aOuter = LiveLandIdentifyService.computeRingsAreaSqMeters([outer])!;
      final aHole = LiveLandIdentifyService.computeRingsAreaSqMeters([outer, hole])!;
      final aHoleFirst = LiveLandIdentifyService.computeRingsAreaSqMeters([hole, outer])!;
      final aMulti = LiveLandIdentifyService.computeRingsAreaSqMeters([outer, second])!;
      expect(aOuter, greaterThan(600000));
      expect(aHole, lessThan(aOuter));
      expect(aHole, greaterThan(aOuter * 0.8));
      expect(aHoleFirst, closeTo(aHole, 1.0));
      expect(aMulti, closeTo(2 * aOuter, 1.0));
      final ccw = LiveLandIdentifyService.computeRingsAreaSqMeters([
        square(-63.60, 44.65, 0.009, false),
      ])!;
      expect(ccw, closeTo(aOuter, 1.0));
    });
  });
}
