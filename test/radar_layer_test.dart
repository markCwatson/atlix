import 'dart:io';

import 'package:atlix/services/contour_layer.dart';
import 'package:atlix/services/radar_layer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('RadarLayer', () {
    test('floors timestamps to 6-minute GeoMet cadence and builds 8 frames', () {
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
    });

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
      final client = MockClient((_) async => throw http.ClientException('offline'));
      final latest = await RadarLayer.fetchLatestFrameTime(
        client: client,
        clock: () => DateTime.utc(2026, 12, 31, 0, 50),
      );
      expect(latest, DateTime.utc(2026, 12, 31, 0, 36));
    });

    test('insertBelowLayerId places radar above contours and below app layers', () {
      final layers = [
        (id: 'satellite', type: 'raster'),
        (id: ContourLayer.labelLayerId, type: 'symbol'),
        (id: RadarLayer.layerIdFor(0), type: 'raster'),
        (id: 'hike-track-line', type: 'line'),
      ];
      expect(RadarLayer.insertBelowLayerId(layers), 'hike-track-line');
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
