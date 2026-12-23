import 'package:flutter_test/flutter_test.dart';
import 'package:atlix/screens/map/map_screen.dart';
import 'package:atlix/services/hunting_unit_pack_service.dart';

void main() {
  const sampleJson = '''
{
  "version": 1,
  "release_tag": "hunting-units-v1",
  "source_layer": "hunting_units",
  "min_zoom": 4,
  "max_zoom": 12,
  "generated": "2026-12-23T14:02:01Z",
  "packs": [
    {
      "id": "ca-ns",
      "region": "ca-ns",
      "name": "Nova Scotia Deer Management Zones",
      "file": "ca-ns.pmtiles",
      "size": 120000,
      "sha256": "abc123",
      "bounds": [-66.5, 43.3, -59.6, 47.1],
      "units": 12,
      "source": "Nova Scotia Deer Management Zones",
      "license": "Open Government Licence - Nova Scotia",
      "notice": "Deer Management Zones, Province of Nova Scotia."
    },
    {
      "id": "ca-on",
      "region": "ca-on",
      "name": "Ontario Wildlife Management Units",
      "file": "ca-on.pmtiles",
      "size": 3360900,
      "sha256": "def456",
      "bounds": [-95.15, 41.67, -74.32, 56.85],
      "units": 151,
      "source": "Ontario Wildlife Management Units (LIO)",
      "license": "Open Government Licence - Ontario",
      "notice": "Wildlife Management Unit, Ontario MNRF."
    }
  ]
}
''';

  group('HuntingUnitIndex', () {
    test('parses packs and matches points & bounds', () {
      final idx = HuntingUnitIndex.parse(sampleJson);
      expect(idx.packs.length, 2);
      expect(idx.sourceLayer, 'hunting_units');

      // Halifax NS
      final ns = idx.packsForPoint(44.65, -63.57);
      expect(ns.map((p) => p.id), ['ca-ns']);

      // Ottawa ON
      final on = idx.packsForPoint(45.42, -75.69);
      expect(on.map((p) => p.id), ['ca-on']);

      // Outside Canada
      expect(idx.packsForPoint(30.0, -90.0), isEmpty);

      // Bounding box spanning NS
      final box = idx.packsIntersectingBounds(44.0, -64.0, 45.0, -62.0);
      expect(box.map((p) => p.id), ['ca-ns']);
    });

    test('detects packs needing update by sha256', () {
      final idx = HuntingUnitIndex.parse(sampleJson);
      final updates = HuntingUnitPackService.packsNeedingUpdate(
        idx,
        {'ca-ns': 'oldsha', 'ca-on': 'def456'},
        ['ca-ns', 'ca-on'],
      );
      expect(updates, ['ca-ns']);
    });
  });

  group('HuntingUnitFeatureInfo', () {
    test('parses tile feature properties and enriches from index', () {
      final idx = HuntingUnitIndex.parse(sampleJson);
      final info = HuntingUnitFeatureInfo.fromProperties(
        {
          'unit': '102',
          'name': 'Halifax East',
          'kind': 'Deer Management Zone',
          'agency': 'NS DNRR',
          'prov': 'NS',
        },
        index: idx,
      );
      expect(info.unit, '102');
      expect(info.name, 'Halifax East');
      expect(info.kind, 'Deer Management Zone');
      expect(info.province, 'NS');
      expect(info.heading, 'Deer Management Zone 102');
      expect(info.source, 'Nova Scotia Deer Management Zones');
      expect(info.license, 'Open Government Licence - Nova Scotia');
    });
    test('resolves US pack metadata through the country property', () {
      const usJson = '''
{
  "version": 1, "release_tag": "hunting-units-v1", "source_layer": "hunting_units",
  "min_zoom": 4, "max_zoom": 12, "generated": "2026-12-23T14:02:01Z",
  "packs": [
    {"id": "us-mi", "region": "us-mi", "name": "Michigan Deer Management Units",
     "file": "us-mi.pmtiles", "size": 1461634, "sha256": "aa",
     "bounds": [-90.42, 41.7, -82.42, 48.26], "units": 115,
     "source": "Michigan Deer Management Units",
     "license": "Michigan DNR open data", "notice": "Michigan DNR."},
    {"id": "ca-mb", "region": "ca-mb", "name": "Manitoba Game Hunting Areas",
     "file": "ca-mb.pmtiles", "size": 1, "sha256": "bb",
     "bounds": [-102, 49, -89, 60], "units": 62,
     "source": "Manitoba Game Hunting Areas", "license": "OpenMB", "notice": "MB."}
  ]
}
''';
      final idx = HuntingUnitIndex.parse(usJson);
      final us = HuntingUnitFeatureInfo.fromProperties(
        {'unit': '001', 'prov': 'MI', 'country': 'us'},
        index: idx,
      );
      expect(us.source, 'Michigan Deer Management Units');
      expect(us.license, 'Michigan DNR open data');
      // Older packs have no country property and are Canadian.
      final ca = HuntingUnitFeatureInfo.fromProperties(
        {'unit': '5', 'prov': 'MB'},
        index: idx,
      );
      expect(ca.license, 'OpenMB');
    });
  });
}
