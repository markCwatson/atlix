import 'dart:io';
import 'dart:typed_data';

import 'package:atlix/services/land_pack_service.dart';
import 'package:atlix/services/trail_pack_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Copies the tiny PMTiles fixture to [dest] with its header bounds replaced
/// by [bounds] (`[west, south, east, north]`), so a pack's bounds really
/// contain the points used in the test.
void _writePack(String dest, List<double> bounds) {
  final bytes = Uint8List.fromList(
    File('test/fixtures/land_tiny.pmtiles').readAsBytesSync(),
  );
  final bd = ByteData.sublistView(bytes);
  for (var i = 0; i < 4; i++) {
    bd.setInt32(102 + 4 * i, (bounds[i] * 1e7).round(), Endian.little);
  }
  File(dest).writeAsBytesSync(bytes);
}

// ca-ns covers Nova Scotia; ca-nb covers New Brunswick and reaches east into
// western Nova Scotia, so the two overlap around Amherst (45.83, -64.21).
const _nsBounds = [-66.5, 43.3, -59.6, 47.1];
const _nbBounds = [-69.1, 44.5, -63.7, 48.1];

const _nsNames =
    '[{"n":"Whopper MTB Trails","t":"trail","s":"osm","r":"",'
    '"m":10312,"lat":44.65024,"lon":-63.68745},'
    '{"n":"Shared Name","t":"trail","s":"usfs","r":"",'
    '"m":5000,"lat":44.65,"lon":-63.69},'
    '{"n":"Border Loop","t":"trail","s":"osm","r":"",'
    '"m":2400,"lat":45.80,"lon":-64.30}]';

const _nbNames =
    '[{"n":"Whopper MTB Trails","t":"trail","s":"osm","r":"",'
    '"m":800,"lat":46.1,"lon":-66.6},'
    '{"n":"Border Loop","t":"trail","s":"osm","r":"",'
    '"m":9100,"lat":45.90,"lon":-64.20}]';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('wholeTrailLengthMeters', () {
    late Directory root;
    late Directory packs;
    final svc = TrailPackService.instance;

    Future<void> install({bool nsNames = true, bool nbNames = true}) async {
      _writePack('${packs.path}/ca-ns.pmtiles', _nsBounds);
      _writePack('${packs.path}/ca-nb.pmtiles', _nbBounds);
      // Names index totals: Whopper MTB Trails is 14 OSM segments, 10,312 m.
      final nsFile = File('${packs.path}/ca-ns-names.json');
      final nbFile = File('${packs.path}/ca-nb-names.json');
      if (nsNames) {
        nsFile.writeAsStringSync(_nsNames);
      } else if (nsFile.existsSync()) {
        nsFile.deleteSync();
      }
      if (nbNames) {
        nbFile.writeAsStringSync(_nbNames);
      } else if (nbFile.existsSync()) {
        nbFile.deleteSync();
      }
      await svc.debugReset(dir: packs);
      await svc.loadInstalled();
    }

    setUp(() async {
      root = await Directory.systemTemp.createTemp('atlix_whole_trail_');
      packs = Directory('${root.path}/trail_packs')..createSync();
      await install();
    });

    tearDown(() async {
      await svc.debugReset();
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    bool contains(List<double> b, double lat, double lon) =>
        b[0] < lon && lon < b[2] && b[1] < lat && lat < b[3];

    test('fixture pack bounds contain the test points', () {
      final ns = svc.pack('ca-ns')!.archive.header.bounds;
      final nb = svc.pack('ca-nb')!.archive.header.bounds;
      expect(ns[0], closeTo(_nsBounds[0], 1e-6));
      expect(nb[2], closeTo(_nbBounds[2], 1e-6));
      // Dartmouth is in ca-ns only; Fredericton in ca-nb only.
      expect(contains(ns, 44.65, -63.69), isTrue);
      expect(contains(nb, 44.65, -63.69), isFalse);
      expect(contains(nb, 45.96, -66.64), isTrue);
      expect(contains(ns, 45.96, -66.64), isFalse);
      // Amherst is inside both packs (overlapping bounds).
      expect(contains(ns, 45.83, -64.21), isTrue);
      expect(contains(nb, 45.83, -64.21), isTrue);
    });

    test('maps a Mapbox source id back to its trail pack id', () {
      expect(
        TrailPackService.packIdFromSourceId('trail-pack-ca-ns-src'),
        'ca-ns',
      );
      expect(
        TrailPackService.packIdFromSourceId('trail-pack-us-ca-src'),
        'us-ca',
      );
      expect(
        TrailPackService.packIdFromSourceId('land-pack-ca-ns-src'),
        isNull,
      );
      expect(TrailPackService.packIdFromSourceId('trail-pack--src'), isNull);
      expect(TrailPackService.packIdFromSourceId(''), isNull);
      expect(TrailPackService.packIdFromSourceId(null), isNull);
    });

    test('returns the names-index total from the tapped pack', () {
      expect(svc.hasNamesIndex('ca-ns'), isTrue);
      final m = svc.wholeTrailLengthMeters(
        'whopper mtb trails ',
        'osm',
        packId: 'ca-ns',
      );
      expect(m, 10312);
    });

    test('same name in another pack: uses the tapped pack entry', () {
      expect(
        svc.wholeTrailLengthMeters(
          'Whopper MTB Trails',
          'osm',
          packId: 'ca-nb',
        ),
        800,
      );
      expect(
        svc.wholeTrailLengthMeters(
          'Whopper MTB Trails',
          'osm',
          packId: 'ca-ns',
        ),
        10312,
      );
    });

    test('overlapping pack bounds: each pack keeps its own total', () {
      // Both packs' bounds contain Amherst, where Border Loop is tapped.
      expect(
        svc.wholeTrailLengthMeters('Border Loop', 'osm', packId: 'ca-ns'),
        2400,
      );
      expect(
        svc.wholeTrailLengthMeters('Border Loop', 'osm', packId: 'ca-nb'),
        9100,
      );
    });

    test('tapped pack index missing: no fallback to another pack', () async {
      await install(nsNames: false);
      expect(svc.hasNamesIndex('ca-ns'), isFalse);
      expect(svc.hasNamesIndex('ca-nb'), isTrue);
      expect(
        svc.wholeTrailLengthMeters(
          'Whopper MTB Trails',
          'osm',
          packId: 'ca-ns',
        ),
        isNull,
      );
    });

    test('name missing from the tapped pack index: no fallback', () {
      // ca-nb has no "Shared Name"; ca-ns does.
      expect(
        svc.wholeTrailLengthMeters('Shared Name', 'usfs', packId: 'ca-nb'),
        isNull,
      );
    });

    test('unknown pack id returns null', () {
      expect(
        svc.wholeTrailLengthMeters('Whopper MTB Trails', 'osm', packId: null),
        isNull,
      );
      expect(
        svc.wholeTrailLengthMeters(
          'Whopper MTB Trails',
          'osm',
          packId: 'ca-pe',
        ),
        isNull,
      );
    });

    test('matches the source and ignores unknown or unnamed trails', () {
      expect(
        svc.wholeTrailLengthMeters('Shared Name', 'osm', packId: 'ca-ns'),
        isNull,
      );
      expect(
        svc.wholeTrailLengthMeters('Shared Name', 'usfs', packId: 'ca-ns'),
        5000,
      );
      expect(svc.wholeTrailLengthMeters(null, 'osm', packId: 'ca-ns'), isNull);
      expect(
        svc.wholeTrailLengthMeters('No Such Trail', 'osm', packId: 'ca-ns'),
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
