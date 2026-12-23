import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:atlix/services/pmtiles_reader.dart';
import 'package:atlix/services/trail_pack_service.dart';
import 'package:flutter_test/flutter_test.dart';

const _osm = '© OpenStreetMap contributors (ODbL)';
const _nsMeta =
    '© OpenStreetMap contributors (ODbL); Contains information licensed '
    'under the Open Government Licence – Nova Scotia (data.novascotia.ca a6gf-w68e)';
const _usfsMeta =
    '© OpenStreetMap contributors (ODbL); USDA Forest Service National '
    'Forest System Trails via USGS The National Map (Public Domain / CC0)';

/// Copies the tiny PMTiles fixture to [dest], replacing its JSON metadata
/// with [metadata], gzip-compressed like the published packs. Pass null
/// for no metadata.
void _writePack(
  String dest,
  Map<String, Object?>? metadata, {
  bool gzipMetadata = true,
}) {
  final src = File('test/fixtures/land_tiny.pmtiles').readAsBytesSync();
  final h = ByteData.sublistView(Uint8List.fromList(src));
  final rootOff = h.getUint64(8, Endian.little);
  final rootLen = h.getUint64(16, Endian.little);
  final metaOff = h.getUint64(24, Endian.little);
  final metaLen = h.getUint64(32, Endian.little);
  final leafOff = h.getUint64(40, Endian.little);
  final tileOff = h.getUint64(56, Endian.little);

  Uint8List meta = Uint8List(0);
  if (metadata != null) {
    final json = utf8.encode(jsonEncode(metadata));
    meta = gzipMetadata
        ? Uint8List.fromList(gzip.encode(json))
        : Uint8List.fromList(json);
  }
  final root = src.sublist(rootOff, rootOff + rootLen);
  final rest = src.sublist(metaOff + metaLen); // leaf dirs + tile data
  final newMetaOff = 127 + root.length;
  final shift = meta.length - metaLen;

  final out = BytesBuilder()
    ..add(src.sublist(0, 127))
    ..add(root)
    ..add(meta)
    ..add(rest);
  final bytes = out.toBytes();
  final bd = ByteData.sublistView(bytes);
  bd.setUint64(24, newMetaOff, Endian.little);
  bd.setUint64(32, meta.length, Endian.little);
  bd.setUint64(40, leafOff + shift, Endian.little);
  bd.setUint64(56, tileOff + shift, Endian.little);
  File(dest).writeAsBytesSync(bytes);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('mapAttributionForPack (PMTiles metadata)', () {
    late Directory root;
    late Directory packs;
    final svc = TrailPackService.instance;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('atlix_trail_attr_');
      packs = Directory('${root.path}/trail_packs')..createSync();
      // No trails-index.json and no names indexes: offline, nothing cached.
      _writePack('${packs.path}/ca-ns.pmtiles', {
        'name': 'Nova Scotia Trails',
        'attribution': _nsMeta,
      });
      _writePack('${packs.path}/us-co.pmtiles', {
        'name': 'Colorado Trails',
        'attribution': _usfsMeta,
      });
      _writePack('${packs.path}/ca-ab.pmtiles', {
        'name': 'Alberta Trails',
        'attribution': _osm,
      });
      _writePack('${packs.path}/ca-nb.pmtiles', {'name': 'No attribution'});
      _writePack('${packs.path}/ca-pe.pmtiles', null);
      await svc.debugReset(dir: packs);
      await svc.loadInstalled();
    });

    tearDown(() async {
      await svc.debugReset();
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    test('rewritten fixtures stay readable PMTiles archives', () async {
      final a = await PmtilesArchive.open('${packs.path}/ca-ns.pmtiles');
      final tile = await a.getTile(0, 0, 0);
      await a.close();
      final orig = await PmtilesArchive.open('test/fixtures/land_tiny.pmtiles');
      final origTile = await orig.getTile(0, 0, 0);
      await orig.close();
      expect(tile, isNotNull);
      expect(tile, origTile);
    });

    test('no indexes loaded: Nova Scotia pack keeps its NS credit', () async {
      expect(svc.cachedIndex, isNull);
      expect(svc.hasNamesIndex('ca-ns'), isFalse);
      expect(await svc.mapAttributionForPack('ca-ns'), _nsMeta);
    });

    test('no indexes loaded: USFS pack keeps its USFS credit', () async {
      expect(svc.cachedIndex, isNull);
      expect(await svc.mapAttributionForPack('us-co'), _usfsMeta);
    });

    test('OSM-only pack shows the OpenStreetMap credit', () async {
      expect(await svc.mapAttributionForPack('ca-ab'), _osm);
    });

    test('metadata without attribution falls back to OpenStreetMap', () async {
      expect(await svc.mapAttributionForPack('ca-nb'), _osm);
    });

    test('no metadata falls back to OpenStreetMap', () async {
      expect(await svc.mapAttributionForPack('ca-pe'), _osm);
    });

    test('pack that is not installed falls back to OpenStreetMap', () async {
      expect(await svc.mapAttributionForPack('us-wy'), _osm);
    });
  });
}
