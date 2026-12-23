import 'dart:io';

import 'package:atlix/services/trail_pack_service.dart';
import 'package:flutter_test/flutter_test.dart';

const _osm = '© OpenStreetMap contributors (ODbL)';
const _usfs =
    'USDA Forest Service via USGS The National Map (Public Domain / CC0)';
const _ns = 'Province of Nova Scotia (Open Government Licence – Nova Scotia)';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('mapAttributionForPack', () {
    late Directory root;
    late Directory packs;
    final svc = TrailPackService.instance;

    void writePack(String id, String? names) {
      File(
        'test/fixtures/land_tiny.pmtiles',
      ).copySync('${packs.path}/$id.pmtiles');
      if (names != null) {
        File('${packs.path}/$id-names.json').writeAsStringSync(names);
      }
    }

    void writeIndex({String? attribution, String packsJson = ''}) {
      final attr = attribution == null ? '' : '"attribution":"$attribution",';
      File(
        '${packs.path}/trails-index.json',
      ).writeAsStringSync('{$attr"packs":[$packsJson]}');
    }

    setUp(() async {
      root = await Directory.systemTemp.createTemp('atlix_trail_attr_');
      packs = Directory('${root.path}/trail_packs')..createSync();
      await svc.debugReset(dir: packs);
    });

    tearDown(() async {
      await svc.debugReset();
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    test(
      'falls back to the OpenStreetMap credit when no index is loaded',
      () async {
        writePack(
          'ca-nb',
          '[{"n":"Border Loop","t":"trail","s":"osm","r":"","m":900,"lat":46,"lon":-66.6}]',
        );
        await svc.loadInstalled();
        expect(svc.cachedIndex, isNull);
        expect(svc.mapAttributionForPack('ca-nb'), _osm);
      },
    );

    test('uses the loaded index attribution', () async {
      writePack('ca-nb', null);
      writeIndex(attribution: '© OpenStreetMap contributors (ODbL) v2');
      await svc.loadInstalled();
      expect(
        svc.mapAttributionForPack('ca-nb'),
        '© OpenStreetMap contributors (ODbL) v2',
      );
    });

    test('adds the USFS credit when the names index has USFS trails', () async {
      writePack(
        'us-co',
        '[{"n":"Ridge","t":"trail","s":"osm","r":"","m":900,"lat":39.5,"lon":-106},'
            '{"n":"Forest","t":"trail","s":"usfs","r":"","m":900,"lat":39.5,"lon":-106}]',
      );
      await svc.loadInstalled();
      expect(svc.mapAttributionForPack('us-co'), '$_osm; $_usfs');
    });

    test('adds the Nova Scotia credit from the index pack entry', () async {
      writePack('ca-ns', null);
      writeIndex(
        attribution: _osm,
        packsJson:
            '{"id":"ca-ns","source":"OpenStreetMap + Province of Nova Scotia",'
            '"notice":"$_osm; Contains information licensed under the Open Government Licence – Nova Scotia"}',
      );
      await svc.loadInstalled();
      expect(svc.mapAttributionForPack('ca-ns'), '$_osm; $_ns');
    });

    test('adds both extra credits when a pack has both sources', () async {
      writePack(
        'us-xx',
        '[{"n":"A","t":"trail","s":"usfs","r":"","m":1,"lat":39,"lon":-106},'
            '{"n":"B","t":"trail","s":"ns","r":"","m":1,"lat":39,"lon":-106}]',
      );
      await svc.loadInstalled();
      expect(svc.mapAttributionForPack('us-xx'), '$_osm; $_usfs; $_ns');
    });
  });
}
