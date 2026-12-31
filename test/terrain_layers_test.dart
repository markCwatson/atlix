import 'dart:io';

import 'package:atlix/services/contour_layer.dart';
import 'package:atlix/services/offline_region_service.dart';
import 'package:atlix/services/terrain_layers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';

void main() {
  group('ReliefLayer', () {
    test('uses Mapbox terrain DEM tileset included in offline regions', () {
      final descriptors = OfflineRegionService.tilesetDescriptors(
        minZoom: 8,
        maxZoom: 16,
      );
      final allTilesets = [
        for (final d in descriptors) ...?d.tilesets,
      ];
      expect(allTilesets, contains(ReliefLayer.demTileset));
    });

    test('insertBelowLayerId places hillshade below slope, contours and app layers', () {
      const base = [
        (id: 'background', type: 'background'),
        (id: 'satellite', type: 'raster'),
        (id: 'road-label', type: 'symbol'),
      ];
      // Base-map labels stay above the shading.
      expect(ReliefLayer.insertBelowLayerId(base), 'road-label');

      expect(
        ReliefLayer.insertBelowLayerId([
          ...base,
          (id: SlopeLayer.usgsLayerId, type: 'raster'),
          (id: ContourLayer.casingLayerId, type: 'line'),
        ]),
        // road-label is a base-map label below the slope layer.
        'road-label',
      );

      expect(
        ReliefLayer.insertBelowLayerId([
          ...base,
          (id: ContourLayer.casingLayerId, type: 'line'),
          (id: 'hike-track-line', type: 'line'),
        ]),
        'road-label',
      );

      expect(
        ReliefLayer.insertBelowLayerId([
          ...base,
          (id: ReliefLayer.layerId, type: 'hillshade'),
          (id: 'parcel-pack-fill', type: 'fill'),
        ]),
        'road-label',
      );
    });
  });

  group('SlopeLayer', () {
    test('configures USGS 3DEP and NRCan HRDEM lidar WMS templates', () {
      expect(SlopeLayer.usgsTileUrl, contains('3DEPElevation/ImageServer/exportImage'));
      expect(SlopeLayer.usgsTileUrl, contains('{bbox-epsg-3857}'));
      expect(SlopeLayer.usgsTileUrl, contains('Slope%20Map'));

      expect(SlopeLayer.nrcanTileUrl, contains('datacube.services.geo.ca/wrapper/ogc/elevation-hrdem-mosaic'));
      expect(SlopeLayer.nrcanTileUrl, contains('LAYERS=dtm-slope'));
      expect(SlopeLayer.nrcanTileUrl, contains('{bbox-epsg-3857}'));

      expect(SlopeLayer.layerIds, [
        SlopeLayer.usgsLayerId,
        SlopeLayer.nrcanLayerId,
      ]);
      expect(SlopeLayer.usgsLegendStops, hasLength(4));
      expect(SlopeLayer.nrcanLegendStops, hasLength(5));
      // Use the endpoint that serves tiles directly (no 308 redirect).
      expect(
        SlopeLayer.nrcanTileUrl,
        startsWith('https://datacube.services.geo.ca/wrapper/ogc/elevation-hrdem-mosaic?'),
      );
    });

    test('insertBelowLayerId keeps relief and slope below base-map labels', () {
      final style = [
        (id: 'satellite', type: 'raster'),
        (id: 'road-label', type: 'symbol'),
        (id: 'settlement-label', type: 'symbol'),
      ];
      expect(ReliefLayer.insertBelowLayerId(style), 'road-label');
      expect(SlopeLayer.insertBelowLayerId(style), 'road-label');
    });

    test('insertBelowLayerId places slope above relief and below contours/app layers', () {
      final style = [
        (id: 'satellite', type: 'raster'),
        (id: ReliefLayer.layerId, type: 'hillshade'),
        (id: ContourLayer.casingLayerId, type: 'line'),
        (id: 'trail-pack-1', type: 'line'),
      ];
      expect(SlopeLayer.insertBelowLayerId(style), ContourLayer.casingLayerId);

      final withoutContours = [
        (id: 'satellite', type: 'raster'),
        (id: ReliefLayer.layerId, type: 'hillshade'),
        (id: 'trail-pack-1', type: 'line'),
      ];
      expect(SlopeLayer.insertBelowLayerId(withoutContours), 'trail-pack-1');
    });
  });

  group('NaipImageryLayer', () {
    test('uses USGS National Map cached NAIP XYZ tiles bounded to CONUS', () {
      expect(
        NaipImageryLayer.tileUrl,
        'https://basemap.nationalmap.gov/arcgis/rest/services/USGSImageryOnly/MapServer/tile/{z}/{y}/{x}',
      );
      expect(NaipImageryLayer.bounds, [-125.0, 24.0, -66.5, 49.5]);
    });

    test('insertBelowLayerId places NAIP above base raster and below roads/labels', () {
      const style = [
        (id: 'background', type: 'background'),
        (id: 'mapbox-satellite', type: 'raster'),
        (id: 'road-simple', type: 'line'),
        (id: 'settlement-label', type: 'symbol'),
      ];
      expect(NaipImageryLayer.insertBelowLayerId(style), 'road-simple');
    });
  });

  group('Hive persistence', () {
    late Directory tmp;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('atlix_terrain_layers_');
      Hive.init(tmp.path);
    });

    tearDown(() async {
      await Hive.close();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('defaults off and round-trips saved preferences', () async {
      expect(await ReliefLayer.loadEnabled(), isFalse);
      expect(await SlopeLayer.loadEnabled(), isFalse);
      expect(await NaipImageryLayer.loadEnabled(), isFalse);

      await ReliefLayer.saveEnabled(true);
      await SlopeLayer.saveEnabled(true);
      await NaipImageryLayer.saveEnabled(true);

      expect(await ReliefLayer.loadEnabled(), isTrue);
      expect(await SlopeLayer.loadEnabled(), isTrue);
      expect(await NaipImageryLayer.loadEnabled(), isTrue);

      await ReliefLayer.saveEnabled(false);
      expect(await ReliefLayer.loadEnabled(), isFalse);
    });
  });
}
