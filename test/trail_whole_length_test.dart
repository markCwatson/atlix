import 'dart:io';

import 'package:atlix/services/land_pack_service.dart';
import 'package:atlix/services/trail_pack_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('wholeTrailLengthMeters', () {
    late Directory root;
    late Directory packs;
    final svc = TrailPackService.instance;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('atlix_whole_trail_');
      packs = Directory('${root.path}/trail_packs')..createSync();
      for (final id in ['ca-ns', 'ca-nb']) {
        File(
          'test/fixtures/land_tiny.pmtiles',
        ).copySync('${packs.path}/$id.pmtiles');
      }
      // Names index totals: Whopper MTB Trails is 14 OSM segments, 10,312 m.
      File('${packs.path}/ca-ns-names.json').writeAsStringSync(
        '[{"n":"Whopper MTB Trails","t":"trail","s":"osm","r":"",'
        '"m":10312,"lat":44.65024,"lon":-63.68745},'
        '{"n":"Shared Name","t":"trail","s":"usfs","r":"",'
        '"m":5000,"lat":44.65,"lon":-63.69}]',
      );
      File('${packs.path}/ca-nb-names.json').writeAsStringSync(
        '[{"n":"Whopper MTB Trails","t":"trail","s":"osm","r":"",'
        '"m":800,"lat":46.1,"lon":-66.6}]',
      );
      await svc.debugReset(dir: packs);
      await svc.loadInstalled();
    });

    tearDown(() async {
      await svc.debugReset();
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    test('returns the names-index total for the tapped name', () {
      expect(svc.hasNamesIndex('ca-ns'), isTrue);
      final m = svc.wholeTrailLengthMeters(
        'whopper mtb trails ',
        'osm',
        lat: 44.651,
        lon: -63.688,
      );
      expect(m, 10312);
    });

    test('same name in another pack: picks the entry nearest the tap', () {
      final m = svc.wholeTrailLengthMeters(
        'Whopper MTB Trails',
        'osm',
        lat: 46.09,
        lon: -66.61,
      );
      expect(m, 800);
    });

    test('matches the source and ignores unknown or unnamed trails', () {
      expect(
        svc.wholeTrailLengthMeters(
          'Shared Name',
          'osm',
          lat: 44.65,
          lon: -63.69,
        ),
        isNull,
      );
      expect(
        svc.wholeTrailLengthMeters(
          'Shared Name',
          'usfs',
          lat: 44.65,
          lon: -63.69,
        ),
        5000,
      );
      expect(
        svc.wholeTrailLengthMeters(null, 'osm', lat: 44.65, lon: -63.69),
        isNull,
      );
      expect(
        svc.wholeTrailLengthMeters(
          'No Such Trail',
          'osm',
          lat: 44.65,
          lon: -63.69,
        ),
        isNull,
      );
    });
  });

  group('superseded land packs (ca-QC split into ca-QC1/2/3)', () {
    const manifest = ['ca-NS', 'ca-QC1', 'ca-QC2', 'ca-QC3', 'ca-MB'];

    test('old ca-QC is superseded once all three parts are installed', () {
      expect(
        LandPackService.supersededPackIds([
          'ca-QC',
          'ca-QC1',
          'ca-QC2',
          'ca-QC3',
          'ca-NS',
        ], manifest),
        {'ca-QC'},
      );
    });

    test('old ca-QC is kept while a replacement is missing (offline)', () {
      expect(
        LandPackService.supersededPackIds([
          'ca-QC',
          'ca-QC1',
          'ca-QC3',
        ], manifest),
        isEmpty,
      );
      expect(LandPackService.supersededPackIds(['ca-QC'], manifest), isEmpty);
    });

    test('nothing is dropped without a manifest or for listed packs', () {
      expect(
        LandPackService.supersededPackIds(['ca-QC', 'ca-QC1'], const []),
        isEmpty,
      );
      expect(
        LandPackService.supersededPackIds([
          'ca-QC1',
          'ca-QC2',
          'ca-NS',
        ], manifest),
        isEmpty,
      );
    });
  });
}
