import 'dart:io';

import 'package:atlix/services/contour_layer.dart';
import 'package:atlix/services/offline_region_service.dart';
import 'package:atlix/services/units.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  group('contour labels', () {
    test('imperial labels show feet with thousands separators', () {
      expect(ContourLayer.formatLabel(381, Units.imperial), '1,250 ft');
      expect(ContourLayer.formatLabel(100, Units.imperial), '328 ft');
      expect(ContourLayer.formatLabel(0, Units.imperial), '0 ft');
    });

    test('metric labels show metres', () {
      expect(ContourLayer.formatLabel(381, Units.metric), '381 m');
      expect(ContourLayer.formatLabel(1234.4, Units.metric), '1,234 m');
      expect(ContourLayer.formatLabel(-10, Units.metric), '-10 m');
    });

    test('label expressions convert ele and add the unit', () {
      final imperial = ContourLayer.labelExpression(Units.imperial);
      expect(imperial.first, 'concat');
      expect(imperial.last, ' ft');
      expect(imperial[1], [
        'number-format',
        [
          'round',
          [
            '/',
            ['get', 'ele'],
            Units.metersPerFoot,
          ],
        ],
        {'locale': 'en'},
      ]);

      final metric = ContourLayer.labelExpression(Units.metric);
      expect(metric.last, ' m');
      expect(metric[1], [
        'number-format',
        [
          'round',
          ['get', 'ele'],
        ],
        {'locale': 'en'},
      ]);
    });

    test('index filter selects index 5 and 10, coastline excluded', () {
      expect(ContourLayer.indexFilter, [
        'in',
        ['get', 'index'],
        [
          'literal',
          [5, 10],
        ],
      ]);
      expect(ContourLayer.allContoursFilter, [
        '!=',
        ['get', 'index'],
        -1,
      ]);
    });
  });

  group('contour placement', () {
    ({String id, String type}) l(String id, [String type = 'line']) =>
        (id: id, type: type);

    test('goes below the lowest app or annotation layer', () {
      final layers = [
        l('background', 'background'),
        l('satellite', 'raster'),
        l('road-label', 'symbol'),
        l('B2AD7', 'symbol'),
        l('gpx-route-line'),
      ];
      expect(
        ContourLayer.insertBelowLayerId(layers),
        'B2AD7',
      );
      expect(
        ContourLayer.insertBelowLayerId([
          l('satellite', 'raster'),
          l('trail-pack-ns-trail'),
          l('pointAnnotation'),
        ]),
        'trail-pack-ns-trail',
      );
    });

    test('recognises iOS and Android annotation manager layer ids', () {
      expect(ContourLayer.isAppLayer('B2AD7', 'symbol'), isTrue);
      expect(ContourLayer.isAppLayer('63C39', 'line'), isTrue);
      expect(ContourLayer.isAppLayer('0', 'symbol'), isTrue);
      expect(ContourLayer.isAppLayer('2', 'line'), isTrue);
      // Base satellite-streets layers are not app layers.
      for (final id in [
        'satellite',
        'road-label',
        'continent-label',
        'admin-0-boundary',
        'bridge-major-link-2',
      ]) {
        expect(ContourLayer.isAppLayer(id, 'line'), isFalse, reason: id);
      }
      expect(
        ContourLayer.insertBelowLayerId([
          l('satellite', 'raster'),
          l('continent-label', 'symbol'),
          l('0', 'symbol'),
          l('1', 'line'),
          l('puck', 'location-indicator'),
        ]),
        '0',
      );
    });

    test('adds on top when only base style layers exist', () {
      expect(
        ContourLayer.insertBelowLayerId([
          l('background', 'background'),
          l('satellite', 'raster'),
          l('road-label', 'symbol'),
        ]),
        isNull,
      );
    });

    test('ignores the contour layers themselves', () {
      expect(
        ContourLayer.insertBelowLayerId([
          for (final id in ContourLayer.layerIds) l(id),
          l('hike-track-line'),
        ]),
        'hike-track-line',
      );
    });
  });

  group('contour preference', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('atlix-contours');
      Hive.init(dir.path);
    });

    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    test('defaults to off', () async {
      expect(await ContourLayer.loadEnabled(), isFalse);
    });

    test('saves and reloads the choice', () async {
      await ContourLayer.saveEnabled(true);
      await Hive.close();
      Hive.init(dir.path);
      expect(await ContourLayer.loadEnabled(), isTrue);
      await ContourLayer.saveEnabled(false);
      expect(await ContourLayer.loadEnabled(), isFalse);
    });
  });

  group('offline descriptors', () {
    test('include the terrain-v2 contour tileset', () {
      final d = OfflineRegionService.tilesetDescriptors(
        minZoom: 10,
        maxZoom: 16,
      );
      final tilesets = [for (final o in d) ...?o.tilesets];
      expect(tilesets, contains(ContourLayer.contourTileset));
      expect(tilesets, contains('mapbox://mapbox.mapbox-terrain-dem-v1'));
      // Base style tiles are still downloaded.
      expect(d.first.tilesets, isNull);
      final contour = d.firstWhere(
        (o) => o.tilesets?.contains(ContourLayer.contourTileset) ?? false,
      );
      expect(contour.minZoom, 10);
      expect(contour.maxZoom, ContourLayer.maxDataZoom);
    });

    test('keep a lower max zoom and the legacy setback tileset', () {
      final d = OfflineRegionService.tilesetDescriptors(
        minZoom: 10,
        maxZoom: 12,
        setbackTileset: 'example.setbacks',
      );
      final contour = d.firstWhere(
        (o) => o.tilesets?.contains(ContourLayer.contourTileset) ?? false,
      );
      expect(contour.maxZoom, 12);
      expect(
        d.any((o) => o.tilesets?.contains('mapbox://example.setbacks') ?? false),
        isTrue,
      );
    });
  });
}
