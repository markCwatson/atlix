import 'dart:io';
import 'dart:math' as math;

import 'package:atlix/services/contour_layer.dart';
import 'package:atlix/services/radar_layer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('RadarLayer', () {
    test(
      'floors timestamps to 6-minute GeoMet cadence and builds 8 frames',
      () {
        final raw = DateTime.utc(2026, 12, 31, 0, 41, 29);
        final floored = RadarLayer.floorToSixMinutes(raw);
        expect(floored, DateTime.utc(2026, 12, 31, 0, 36));

        final frames = RadarLayer.buildFrameTimes(raw);
        expect(frames, hasLength(RadarLayer.frameCount));
        expect(frames.last, DateTime.utc(2026, 12, 31, 0, 36));
        expect(frames.first, DateTime.utc(2026, 12, 30, 23, 12));
        for (var i = 1; i < frames.length; i++) {
          expect(
            frames[i].difference(frames[i - 1]),
            const Duration(minutes: RadarLayer.frameStepMinutes),
          );
        }
      },
    );

    test('builds GeoMet WMS 1.3.0 tile URL with TIME and EPSG:3857 bbox', () {
      final url = RadarLayer.tileUrlForTime(DateTime.utc(2026, 12, 31, 0, 36));
      expect(url, contains('https://geo.weather.gc.ca/geomet?'));
      expect(url, contains('LAYERS=RADAR_1KM_RRAI'));
      expect(url, contains('CRS=EPSG:3857'));
      expect(url, contains('BBOX={bbox-epsg-3857}'));
      expect(url, contains('TIME=2026-12-31T00%3A36%3A00Z'));
    });

    test('parses latest timestamp from GetCapabilities XML', () async {
      const sampleXml = '''
<WMS_Capabilities version="1.3.0">
  <Layer>
    <Name>RADAR_1KM_RRAI</Name>
    <Dimension name="time" units="ISO8601" default="2026-12-31T00:36:00Z">2026-12-30T21:36:00Z/2026-12-31T00:36:00Z/PT6M</Dimension>
  </Layer>
</WMS_Capabilities>
''';
      final client = MockClient((_) async => http.Response(sampleXml, 200));
      final latest = await RadarLayer.fetchLatestFrameTime(
        client: client,
        clock: () => DateTime.utc(2026, 12, 31, 0, 50),
      );
      expect(latest, DateTime.utc(2026, 12, 31, 0, 36));
    });

    test('falls back deterministically when GetCapabilities fails', () async {
      final client = MockClient(
        (_) async => throw http.ClientException('offline'),
      );
      final latest = await RadarLayer.fetchLatestFrameTime(
        client: client,
        clock: () => DateTime.utc(2026, 12, 31, 0, 50),
      );
      expect(latest, DateTime.utc(2026, 12, 31, 0, 36));
    });

    test('builds NOAA nowCOAST CONUS WMS tile URL with the ECCC frame time', () {
      final url = RadarLayer.noaaTileUrlForTime(
        DateTime.utc(2026, 12, 31, 0, 36),
      );
      expect(
        url,
        startsWith(
          'https://nowcoast.noaa.gov/geoserver/observations/weather_radar/ows?',
        ),
      );
      expect(url, contains('LAYERS=conus_base_reflectivity_mosaic'));
      expect(url, contains('VERSION=1.3.0'));
      expect(url, contains('CRS=EPSG:3857'));
      expect(url, contains('BBOX={bbox-epsg-3857}'));
      expect(url, contains('TRANSPARENT=true'));
      expect(url, contains('TIME=2026-12-31T00%3A36%3A00Z'));
      // Both sources use the same UTC time format.
      expect(
        Uri.parse(url).queryParameters['TIME'],
        Uri.parse(
          RadarLayer.tileUrlForTime(DateTime.utc(2026, 12, 31, 0, 36)),
        ).queryParameters['TIME'],
      );
    });

    test('US source ids are distinct from the ECCC ids and all cleaned up', () {
      final ids = <String>{
        ...RadarLayer.allLayerIds,
        ...RadarLayer.allUsLayerIds,
      };
      expect(ids, hasLength(RadarLayer.frameCount * 2));
      expect(RadarLayer.allRadarLayerIds.toSet(), ids);
      expect(
        RadarLayer.allUsSourceIds.toSet().intersection(
          RadarLayer.allSourceIds.toSet(),
        ),
        isEmpty,
      );
    });

    test('insertBelowLayerId ignores NOAA radar layers too', () {
      final layers = [
        (id: 'satellite', type: 'raster'),
        (id: RadarLayer.usLayerIdFor(3), type: 'raster'),
        (id: RadarLayer.layerIdFor(3), type: 'raster'),
        (id: 'hike-track-line', type: 'line'),
      ];
      expect(RadarLayer.insertBelowLayerId(layers), 'hike-track-line');
    });

    test('continental US outline classifies US and Canadian cities', () {
      const us = {
        'Seattle': [47.61, -122.33],
        'Boulder': [40.01, -105.27],
        'Houston': [29.76, -95.37],
        'Miami': [25.76, -80.19],
        'Bangor': [44.80, -68.77],
        'Buffalo': [42.89, -78.88],
        'Detroit': [42.33, -83.05],
        'Port Huron': [42.97, -82.45],
        'Cleveland': [41.50, -81.69],
        'Erie PA': [42.129, -80.085],
        'Niagara Falls NY': [43.0962, -79.0377],
        'Sault Ste. Marie MI': [46.4953, -84.3453],
        'Ogdensburg NY': [44.694, -75.486],
        'Massena NY': [44.928, -74.891],
        'Minneapolis': [44.98, -93.27],
        'Northwest Angle': [49.35, -95.0],
        'San Diego': [32.72, -117.16],
      };
      const notUs = {
        'Vancouver': [49.28, -123.12],
        'Victoria': [48.43, -123.37],
        'Calgary': [51.05, -114.07],
        'Toronto': [43.65, -79.38],
        'Windsor': [42.30, -83.02],
        'Sarnia': [42.97, -82.38],
        'Amherstburg': [42.10, -83.08],
        'London ON': [42.98, -81.25],
        'Niagara Falls ON': [43.09, -79.085],
        'Sault Ste. Marie ON': [46.5136, -84.3353],
        'Fort Erie': [42.906, -78.932],
        'Prescott': [44.713, -75.517],
        'Cornwall': [45.021, -74.73],
        'Kingston': [44.231, -76.486],
        'Montreal': [45.50, -73.57],
        'Halifax': [44.65, -63.58],
        'Anchorage': [61.22, -149.90],
        'Honolulu': [21.31, -157.86],
        'Monterrey': [25.69, -100.32],
      };
      us.forEach((name, p) {
        expect(RadarLayer.isInContinentalUs(p[0], p[1]), isTrue, reason: name);
        expect(
          RadarLayer.useUsSourceForCenter(p[0], p[1]),
          isTrue,
          reason: name,
        );
      });
      notUs.forEach((name, p) {
        expect(RadarLayer.isInContinentalUs(p[0], p[1]), isFalse, reason: name);
        expect(
          RadarLayer.useUsSourceForCenter(p[0], p[1]),
          isFalse,
          reason: name,
        );
      });
    });

    test('normalises longitude of repeated world copies', () {
      expect(RadarLayer.useUsSourceForCenter(40.01, -105.27 + 360), isTrue);
      expect(RadarLayer.useUsSourceForCenter(44.65, -63.58 - 360), isFalse);
    });

    test('source choice has hysteresis near the border', () {
      // Just north of the 49th parallel in BC (~0.1° outside the US).
      const lat = 49.10, lon = -120.0;
      expect(RadarLayer.isInContinentalUs(lat, lon), isFalse);
      // Coming from the US side, stay on NOAA until clearly in Canada.
      expect(
        RadarLayer.useUsSourceForCenter(lat, lon, currentlyUs: true),
        isTrue,
      );
      // Coming from the Canadian side, stay on ECCC.
      expect(
        RadarLayer.useUsSourceForCenter(lat, lon, currentlyUs: false),
        isFalse,
      );
      // Just south of the 49th parallel (~0.1° inside the US): coming from
      // Canada, hold ECCC while within the margin.
      expect(RadarLayer.isInContinentalUs(48.90, -120.0), isTrue);
      expect(
        RadarLayer.useUsSourceForCenter(48.90, -120.0, currentlyUs: false),
        isFalse,
      );
      expect(
        RadarLayer.useUsSourceForCenter(48.90, -120.0, currentlyUs: true),
        isTrue,
      );
      // Beyond ~0.3° from the border the outline decides regardless.
      expect(
        RadarLayer.distanceToConusOutlineDegrees(49.45, -120.0),
        greaterThan(RadarLayer.sourceSwitchMarginDegrees),
      );
      expect(
        RadarLayer.useUsSourceForCenter(49.45, -120.0, currentlyUs: true),
        isFalse,
      );
      expect(
        RadarLayer.useUsSourceForCenter(48.55, -120.0, currentlyUs: false),
        isTrue,
      );
      // Well inside either country the choice follows the outline.
      expect(
        RadarLayer.useUsSourceForCenter(47.6, -122.3, currentlyUs: false),
        isTrue,
      );
      expect(
        RadarLayer.useUsSourceForCenter(51.0, -114.0, currentlyUs: true),
        isFalse,
      );
    });

    test(
      'insertBelowLayerId places radar above contours and below app layers',
      () {
        final layers = [
          (id: 'satellite', type: 'raster'),
          (id: ContourLayer.labelLayerId, type: 'symbol'),
          (id: RadarLayer.layerIdFor(0), type: 'raster'),
          (id: 'hike-track-line', type: 'line'),
        ];
        expect(RadarLayer.insertBelowLayerId(layers), 'hike-track-line');
      },
    );
  });

  group('RadarLayer NOAA review regressions', () {
    const noaaXml = '''
<WMS_Capabilities xmlns="http://www.opengis.net/wms">
  <Capability><Layer>
    <Layer>
      <Name>alaska_base_reflectivity_mosaic</Name>
      <Dimension name="time" default="2026-12-31T03:20:00Z">2026-12-31T03:20:00.000Z</Dimension>
    </Layer>
    <Layer>
      <Name>conus_base_reflectivity_mosaic</Name>
      <Dimension name="time" default="2026-12-31T02:59:49Z">2026-12-31T02:55:53.000Z,2026-12-31T02:59:49.000Z,2026-12-31T02:52:01.000Z</Dimension>
    </Layer>
  </Layer></Capability>
</WMS_Capabilities>
''';

    test('reads only published CONUS NOAA scans', () async {
      final client = MockClient((request) async {
        expect(request.url.host, 'nowcoast.noaa.gov');
        expect(request.url.queryParameters['REQUEST'], 'GetCapabilities');
        return http.Response(noaaXml, 200);
      });
      expect(await RadarLayer.fetchNoaaFrameTimes(client: client), [
        DateTime.utc(2026, 12, 31, 2, 52, 1),
        DateTime.utc(2026, 12, 31, 2, 55, 53),
        DateTime.utc(2026, 12, 31, 2, 59, 49),
      ]);
    });

    test('NOAA frames use the nearest published scan and stay in range', () {
      final times = RadarLayer.parseNoaaTimesFromCapabilities(noaaXml);
      expect(
        RadarLayer.matchNoaaFrameTime(DateTime.utc(2026, 12, 31, 2, 53), times),
        DateTime.utc(2026, 12, 31, 2, 52, 1),
      );
      expect(
        RadarLayer.matchNoaaFrameTime(DateTime.utc(2026, 12, 31, 2, 58), times),
        DateTime.utc(2026, 12, 31, 2, 59, 49),
      );
      // nowCOAST returns blank images far outside its available time range.
      expect(
        RadarLayer.matchNoaaFrameTime(DateTime.utc(2026, 12, 31, 3, 30), times),
        times.last,
      );
      expect(
        RadarLayer.matchNoaaFrameTime(DateTime.utc(2026, 12, 31, 1, 0), times),
        times.first,
      );
      final frame = DateTime.utc(2026, 12, 31, 3, 6);
      expect(RadarLayer.matchNoaaFrameTime(frame, const []), frame);
    });

    test('NOAA metadata failures fall back without throwing offline', () async {
      final offline = MockClient(
        (_) async => throw http.ClientException('offline'),
      );
      expect(await RadarLayer.fetchNoaaFrameTimes(client: offline), isEmpty);
      final failed = MockClient((_) async => http.Response('error', 503));
      expect(await RadarLayer.fetchNoaaFrameTimes(client: failed), isEmpty);
      expect(RadarLayer.parseNoaaTimesFromCapabilities('<broken'), isEmpty);
    });

    test('NOAA tile URL preserves scan seconds in UTC', () {
      final url = RadarLayer.noaaTileUrlForTime(
        DateTime.parse('2026-12-30T22:59:49-04:00'),
      );
      final q = Uri.parse(url).queryParameters;
      expect(q['TIME'], '2026-12-31T02:59:49Z');
      expect(q['CRS'], 'EPSG:3857');
      expect(url, contains('BBOX={bbox-epsg-3857}'));
      expect(q.containsKey('SRS'), isFalse);
    });

    test('US coastal locations initially show NOAA radar', () {
      const coastal = {
        'Nantucket': [41.28, -70.10],
        'West Palm Beach': [26.71, -80.05],
        'Cape Canaveral': [28.39, -80.61],
        'Cape Hatteras': [35.22, -75.53],
        'Cape Lookout': [34.60, -76.54],
        'South Padre Island': [26.11, -97.16],
        'Cape Blanco': [42.84, -124.56],
        'Westport': [46.89, -124.13],
        'La Push': [47.91, -124.64],
        'Neah Bay': [48.37, -124.62],
      };
      coastal.forEach((name, p) {
        expect(
          RadarLayer.useUsSourceForCenter(p[0], p[1]),
          isTrue,
          reason: name,
        );
      });
      const outside = {
        'Sooke BC': [48.376, -123.728],
        'Campobello NB': [44.87, -66.93],
        'Bimini': [25.73, -79.30],
        'Tijuana': [32.51, -117.04],
        'Yarmouth NS': [43.84, -66.12],
      };
      outside.forEach((name, p) {
        expect(
          RadarLayer.useUsSourceForCenter(p[0], p[1]),
          isFalse,
          reason: name,
        );
      });
    });

    test('border distance scales longitude and clamps to segment ends', () {
      // Directly north of the 49th-parallel border.
      expect(
        RadarLayer.distanceToConusOutlineDegrees(49.25, -110),
        closeTo(0.25, 0.0001),
      );
      // Directly east of the vertical Maine / New Brunswick border.
      expect(
        RadarLayer.distanceToConusOutlineDegrees(46.3, -67.49),
        closeTo(0.3 * math.cos(46.3 * math.pi / 180), 0.0001),
      );
      // Northwest of the Northwest Angle's northwest corner.
      final dx = 0.15 * math.cos(49.58 * math.pi / 180);
      expect(
        RadarLayer.distanceToConusOutlineDegrees(49.58, -95.30),
        closeTo(math.sqrt(dx * dx + 0.2 * 0.2), 0.0001),
      );
    });

    test('camera checks are serialized and mounting rechecks the camera', () {
      final src = File('lib/screens/map/_radar.dart').readAsStringSync();
      String body(String start) {
        final i = src.indexOf(start);
        expect(i, greaterThan(-1));
        return src.substring(i, src.indexOf('\n  }', i));
      }

      final camera = body('void _onRadarCameraChanged()');
      expect(camera, contains('_queueRadarOp(_reconcileRadarSource)'));
      // An early comparison outside the queue can drop the last movement.
      expect(camera, isNot(contains('_radarUsSourceForCurrentCenter')));
      expect(camera, contains('Timer(const Duration(milliseconds: 450)'));

      final add = body('Future<void> _addRadarLayers(');
      expect(
        add.lastIndexOf('await _reconcileRadarSource();'),
        greaterThan(add.lastIndexOf('_addLayerBelow(')),
      );

      final remove = body('Future<void> _removeRadarLayers(');
      expect(remove, contains('RadarLayer.allRadarLayerIds'));
      expect(remove, contains('RadarLayer.allUsSourceIds'));
      expect(
        remove.indexOf('removeStyleLayer'),
        lessThan(remove.indexOf('removeStyleSource')),
      );
      final toggle = body('Future<void> _toggleRadarOverlay()');
      expect(toggle, contains('_radarSourceCheckTimer?.cancel()'));
    });
  });

  group('RadarLayer Hive persistence', () {
    late Directory tmp;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('atlix_radar_layer_');
      Hive.init(tmp.path);
    });

    tearDown(() async {
      await Hive.close();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('defaults off and persists toggle', () async {
      expect(await RadarLayer.loadEnabled(), isFalse);
      await RadarLayer.saveEnabled(true);
      expect(await RadarLayer.loadEnabled(), isTrue);
      await RadarLayer.saveEnabled(false);
      expect(await RadarLayer.loadEnabled(), isFalse);
    });
  });
}
