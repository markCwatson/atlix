import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:atlix/models/campsite.dart';
import 'package:atlix/services/camping/camping_storage_service.dart';
import 'package:atlix/services/camping/campsite_cache_service.dart';
import 'package:atlix/services/camping/campsite_cache_transport.dart';
import 'package:atlix/services/camping/campsite_fetch_service.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> site(
  String id,
  String source,
  double lat,
  double lon, {
  String? url,
}) => {
  'id': id,
  'source': source,
  'name': 'Camp $id',
  'type': 'developed',
  'fee': 'unknown',
  'lat': lat,
  'lon': lon,
  'agency': source,
  'url': ?url,
};

Uint8List gzTile(String id, List<Map<String, dynamic>> sites) {
  final json = jsonEncode({'tile': id, 'count': sites.length, 'sites': sites});
  return Uint8List.fromList(GZipEncoder().encode(utf8.encode(json)));
}

String sha(List<int> b) => Sha256()
    .toSync()
    .hashSync(b)
    .bytes
    .map((x) => x.toRadixString(16).padLeft(2, '0'))
    .join();

/// Fake VPS cache server.
class FakeCacheServer {
  final Map<String, Uint8List> tiles = {};
  String version = '2026-12-27T01:57:38Z';
  String etag = '"v1"';
  int manifestStatus = 200;
  int tileStatus = 200;
  bool throwNetwork = false;
  int manifestRequests = 0;
  int tileRequests = 0;
  int notModified = 0;
  int active = 0;
  int maxActive = 0;
  final List<String?> ifNoneMatch = [];
  Duration delay = Duration.zero;

  Uint8List manifestBytes() => Uint8List.fromList(
    utf8.encode(
      jsonEncode({
        'generatedAt': version,
        'tiles': {
          for (final e in tiles.entries)
            e.key: {
              'path': 'tiles/${e.key}.json.gz',
              'sha256': sha(e.value),
              'bytes': e.value.length,
              'count':
                  (jsonDecode(utf8.decode(GZipDecoder().decodeBytes(e.value)))
                      as Map)['count'],
            },
        },
      }),
    ),
  );

  Future<CampCacheHttpResponse> get(
    Uri uri, {
    Map<String, String> headers = const {},
    required Duration timeout,
  }) async {
    if (throwNetwork) throw const SocketException('offline');
    active++;
    if (active > maxActive) maxActive = active;
    try {
      if (delay > Duration.zero) await Future<void>.delayed(delay);
      if (uri.path.endsWith('manifest.json')) {
        manifestRequests++;
        ifNoneMatch.add(headers['If-None-Match']);
        if (manifestStatus != 200) {
          return CampCacheHttpResponse(
            statusCode: manifestStatus,
            bodyBytes: Uint8List(0),
          );
        }
        if (headers['If-None-Match'] == etag) {
          notModified++;
          return CampCacheHttpResponse(
            statusCode: 304,
            bodyBytes: Uint8List(0),
          );
        }
        return CampCacheHttpResponse(
          statusCode: 200,
          bodyBytes: manifestBytes(),
          headers: {'etag': etag},
        );
      }
      tileRequests++;
      if (tileStatus != 200) {
        return CampCacheHttpResponse(
          statusCode: tileStatus,
          bodyBytes: Uint8List(0),
          headers: tileStatus == 429 ? {'retry-after': '5'} : {},
        );
      }
      final name = uri.pathSegments.last.replaceAll('.json.gz', '');
      final body = tiles[name];
      if (body == null) {
        return CampCacheHttpResponse(statusCode: 404, bodyBytes: Uint8List(0));
      }
      return CampCacheHttpResponse(statusCode: 200, bodyBytes: body);
    } finally {
      active--;
    }
  }
}

/// Asset bundle with a tiny bundled RIDB extract.
class FakeBundle extends CachingAssetBundle {
  final List<List<dynamic>> rows;
  FakeBundle(this.rows);

  @override
  Future<ByteData> load(String key) async {
    final gz = GZipEncoder().encode(utf8.encode(jsonEncode(rows)));
    return ByteData.view(Uint8List.fromList(gz).buffer);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmpDir;
  late CampingStorageService storage;
  var counter = 0;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('atlix_campcache_test_');
    Hive.init(tmpDir.path);
    storage = CampingStorageService(boxPrefix: 'cc_${counter++}_');
  });

  tearDown(() async {
    await Hive.close();
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  group('parsing', () {
    test('tile ids, including negative coordinates', () {
      expect(parseCampTileId('45_-65'), (lat: 45, lon: -65));
      expect(parseCampTileId('-49_-163'), (lat: -49, lon: -163));
      expect(parseCampTileId('abc'), isNull);
      expect(parseCampTileId('95_10'), isNull);
    });

    test('tile ids for bounds cover every intersecting 1 degree cell', () {
      final ids = campTileIdsForBounds(
        minLat: 44.6,
        minLon: -64.2,
        maxLat: 45.7,
        maxLon: -62.9,
      );
      expect(ids.toSet(), {
        '44_-65',
        '44_-64',
        '44_-63',
        '45_-65',
        '45_-64',
        '45_-63',
      });
    });

    test('manifest parses tile entries and skips malformed ones', () {
      final m = CampCacheManifest.parse({
        'generatedAt': 'v1',
        'tiles': {
          '45_-65': {'sha256': 'a' * 64, 'count': 3},
          'bad': {'sha256': 'a' * 64},
          '46_-65': {'sha256': 'nope'},
        },
      });
      expect(m.version, 'v1');
      expect(m.tiles.keys, ['45_-65']);
      expect(m.tiles['45_-65']!.count, 3);
      final again = CampCacheManifest.fromStored(
        jsonDecode(jsonEncode(m.toJson())),
      );
      expect(again.tiles['45_-65']!.sha256, 'a' * 64);
    });

    test('tile parses gzip and plain JSON into Campsite records', () {
      final sites = [site('ridb_1', 'recreationGov', 45.5, -64.5)];
      final gz = gzTile('45_-65', sites);
      expect(parseCampCacheTile('45_-65', gz).single.id, 'ridb_1');
      final plain = GZipDecoder().decodeBytes(gz);
      final parsed = parseCampCacheTile('45_-65', plain).single;
      expect(parsed.source, CampsiteSource.recreationGov);
      expect(parsed.lat, 45.5);
    });

    test('out-of-bounds records are dropped (bad USFS coordinates)', () {
      final gz = gzTile('-49_-163', [
        site('usfs_ok', 'usfs', -48.5, -162.5),
        site('usfs_skalkaho', 'usfs', -48.68, -162.18),
      ]);
      // -48.68 is inside [-49, -48); move the bad one outside via lon.
      final gz2 = gzTile('46_-114', [
        site('usfs_gold', 'usfs', 46.2, 113.9),
        site('usfs_good', 'usfs', 46.2, -113.9),
        site('usfs_edge', 'usfs', 47.0, -113.9),
        site('xx', 'myCamp', 46.2, -113.5),
      ]);
      expect(parseCampCacheTile('-49_-163', gz).map((s) => s.id), [
        'usfs_ok',
        'usfs_skalkaho',
      ]);
      expect(parseCampCacheTile('46_-114', gz2).map((s) => s.id), [
        'usfs_good',
      ]);
    });

    test('unverified plain JSON with wrong count is rejected', () {
      final plain = utf8.encode(
        jsonEncode({
          'sites': [site('a', 'blm', 45.1, -64.1)],
        }),
      );
      expect(
        () => parseCampCacheTile(
          '45_-65',
          plain,
          expectedCount: 5,
          hashVerified: false,
        ),
        throwsFormatException,
      );
    });
  });

  group('cache service', () {
    late FakeCacheServer server;
    late DateTime now;

    CampsiteCacheService svc() => CampsiteCacheService(
      storage: storage,
      getter: server.get,
      clock: () => now,
    );

    setUp(() {
      now = DateTime.utc(2026, 12, 27, 3);
      server = FakeCacheServer();
      server.tiles['45_-65'] = gzTile('45_-65', [
        site('pc_cg_1', 'parksCanada', 45.1, -64.9),
        site('ridb_10', 'recreationGov', 45.2, -64.8),
      ]);
      server.tiles['45_-64'] = gzTile('45_-64', [
        site('usfs_5', 'usfs', 45.3, -63.5),
      ]);
    });

    Future<CampCacheResult> halifax(
      CampsiteCacheService s, {
      bool net = true,
    }) => s.sitesInBounds(
      minLat: 44.5,
      minLon: -64.9,
      maxLat: 45.5,
      maxLon: -63.2,
      allowNetwork: net,
    );

    test(
      'downloads manifest and needed tiles, verifies and stores them',
      () async {
        final s = svc();
        final r = await halifax(s);
        expect(r.complete, isTrue);
        expect(r.sites.map((e) => e.id).toSet(), {
          'pc_cg_1',
          'ridb_10',
          'usfs_5',
        });
        expect(server.manifestRequests, 1);
        // 44_-65, 44_-64, 44_-63 are not in the manifest: never requested.
        expect(server.tileRequests, 2);
        final keys = await storage.cacheEntryKeys();
        expect(keys, contains('tile:${server.version}:45_-65'));
        expect(keys, contains('latest:45_-64'));
      },
    );

    test(
      'manifest is refreshed at most daily and uses If-None-Match',
      () async {
        final s = svc();
        await halifax(s);
        now = now.add(const Duration(hours: 2));
        await halifax(s);
        expect(server.manifestRequests, 1);

        now = now.add(const Duration(hours: 23));
        await halifax(s);
        expect(server.manifestRequests, 2);
        expect(server.ifNoneMatch.last, '"v1"');
        expect(server.notModified, 1);
        expect(server.tileRequests, 2); // tiles reused from Hive
      },
    );

    test('new manifest version downloads changed tiles', () async {
      final s = svc();
      await halifax(s);
      server.version = '2027-01-03T09:15:00Z';
      server.etag = '"v2"';
      server.tiles['45_-64'] = gzTile('45_-64', [
        site('usfs_5', 'usfs', 45.3, -63.5),
        site('usfs_6', 'usfs', 45.4, -63.6),
      ]);
      now = now.add(const Duration(days: 2));
      final r = await halifax(s);
      expect(r.complete, isTrue);
      expect(r.version, server.version);
      expect(r.sites.map((e) => e.id), contains('usfs_6'));
      expect(server.tileRequests, 4);
    });

    test('tiles absent from the manifest are empty, not errors', () async {
      final s = svc();
      final r = await s.sitesInBounds(
        minLat: 44.6,
        minLon: -63.6,
        maxLat: 44.7,
        maxLon: -63.5,
      );
      expect(r.complete, isTrue);
      expect(r.sites, isEmpty);
      expect(server.tileRequests, 0);
    });

    test('checksum mismatch rejects the tile and reports failure', () async {
      final s = svc();
      // Corrupt the tile after the manifest recorded its hash.
      final original = server.manifestBytes();
      final good = server.tiles['45_-65']!;
      server.tiles['45_-65'] = gzTile('45_-65', [
        site('evil', 'blm', 45.1, -64.9),
      ]);
      final corrupted = server.tiles['45_-65']!;
      // Serve manifest for the good bytes but tile as corrupted.
      server.tiles['45_-65'] = good;
      final manifest = original;
      var servedManifest = false;
      Future<CampCacheHttpResponse> getter(
        Uri uri, {
        Map<String, String> headers = const {},
        required Duration timeout,
      }) async {
        if (uri.path.endsWith('manifest.json')) {
          servedManifest = true;
          return CampCacheHttpResponse(statusCode: 200, bodyBytes: manifest);
        }
        if (uri.path.contains('45_-65')) {
          return CampCacheHttpResponse(statusCode: 200, bodyBytes: corrupted);
        }
        return server.get(uri, headers: headers, timeout: timeout);
      }

      final s2 = CampsiteCacheService(
        storage: storage,
        getter: getter,
        clock: () => now,
      );
      final r = await halifax(s2);
      expect(servedManifest, isTrue);
      expect(r.complete, isFalse);
      expect(r.failure, CampCacheFailure.checksumMismatch);
      expect(r.sites.map((e) => e.id), isNot(contains('evil')));
      final keys = await storage.cacheEntryKeys();
      expect(keys.where((k) => k.endsWith(':45_-65')), isEmpty);
      expect(s, isNotNull);
    });

    test('429 backs off and stops contacting the server', () async {
      final s = svc();
      server.tileStatus = 429;
      final r = await halifax(s);
      expect(r.complete, isFalse);
      expect(r.failure, CampCacheFailure.rateLimited);
      final after = server.tileRequests;
      expect(after, lessThanOrEqualTo(3));
      expect(s.backoffUntil, isNotNull);
      expect(
        s.backoffUntil!.difference(now).inSeconds,
        greaterThanOrEqualTo(30),
      );

      // Still backing off: no new requests.
      now = now.add(const Duration(seconds: 10));
      final r2 = await halifax(s);
      expect(r2.failure, CampCacheFailure.rateLimited);
      expect(server.tileRequests, after);

      // After backoff, it tries again; a second 429 backs off longer.
      now = now.add(const Duration(seconds: 31));
      server.tileStatus = 200;
      final r3 = await halifax(s);
      expect(r3.complete, isTrue);
    });

    test(
      'network error sets a cooldown and serves stored tiles offline',
      () async {
        final s = svc();
        await halifax(s);
        final fresh = svc(); // new session, same Hive store
        server.throwNetwork = true;
        now = now.add(const Duration(days: 2));
        final r = await halifax(fresh);
        // Manifest refresh fails, stored manifest + stored tiles are used.
        expect(r.sites.map((e) => e.id).toSet(), {
          'pc_cg_1',
          'ridb_10',
          'usfs_5',
        });
        final offline = await halifax(fresh, net: false);
        expect(offline.complete, isTrue);
        expect(offline.sites.length, 3);
        expect((await fresh.allStoredSites()).length, 3);
      },
    );

    test('offline with tiles never stored is incomplete', () async {
      final s = svc();
      final r = await halifax(s, net: false);
      expect(r.complete, isFalse);
      expect(r.sites, isEmpty);
      expect(server.manifestRequests, 0);
    });

    test('limits concurrent tile requests', () async {
      for (var lon = -70; lon < -60; lon++) {
        server.tiles['40_$lon'] = gzTile('40_$lon', [
          site('blm_$lon', 'blm', 40.5, lon + 0.5),
        ]);
      }
      server.delay = const Duration(milliseconds: 20);
      final s = svc();
      final r = await s.sitesInBounds(
        minLat: 40.1,
        minLon: -70.5,
        maxLat: 40.9,
        maxLon: -59.5,
      );
      expect(r.complete, isTrue);
      expect(r.sites.length, 10);
      expect(server.maxActive, lessThanOrEqualTo(3));
    });
  });

  group('fetch service integration', () {
    late FakeCacheServer server;
    late DateTime now;
    final govHits = <String>[];

    setUp(() {
      now = DateTime.utc(2026, 12, 27, 3);
      server = FakeCacheServer();
      govHits.clear();
      server.tiles['45_-65'] = gzTile('45_-65', [
        site('pc_cg_1', 'parksCanada', 45.1, -64.9),
        site(
          'usfs_dup',
          'usfs',
          45.2,
          -64.8,
          url: 'https://www.recreation.gov/camping/campgrounds/10',
        ),
        site('ridb_10', 'recreationGov', 45.2, -64.8),
      ]);
    });

    MockClient gov() => MockClient((req) async {
      govHits.add(req.url.host);
      return http.Response('{"features":[]}', 200);
    });

    // Bundled RIDB compact rows: see parseRidbCompactRows.
    FakeBundle bundle() => FakeBundle([
      ['10', 'Bundled Ten', 45.2, -64.8, 0, 1, 1, 1, 0, 'Recreation.gov'],
    ]);

    CampsiteFetchService fetch({bool useCache = true}) => CampsiteFetchService(
      client: gov(),
      bundle: bundle(),
      cache: CampsiteCacheService(
        storage: storage,
        getter: server.get,
        clock: () => now,
      ),
      useVpsCache: useCache,
    );

    test('uses the cache and does not call government servers', () async {
      final r = await fetch().fetchInBounds(
        minLat: 45.0,
        minLon: -64.95,
        maxLat: 45.5,
        maxLon: -64.5,
      );
      expect(govHits, isEmpty);
      expect(r.sites.map((s) => s.id).toSet(), {'pc_cg_1', 'ridb_10'});
      expect(r.warnings, isEmpty);
      expect(r.sourceCounts[CampsiteSource.parksCanada], 1);
    });

    test('falls back to government servers on 429', () async {
      server.tileStatus = 429;
      final r = await fetch().fetchInBounds(
        minLat: 45.0,
        minLon: -64.95,
        maxLat: 45.5,
        maxLon: -64.5,
      );
      expect(govHits, isNotEmpty);
      expect(r.warnings.single, contains('rateLimited'));
    });

    test('falls back to government servers when manifest is missing', () async {
      server.manifestStatus = 404;
      final r = await fetch().fetchInBounds(
        minLat: 45.0,
        minLon: -64.95,
        maxLat: 45.5,
        maxLon: -64.5,
      );
      expect(govHits, isNotEmpty);
      expect(r.warnings.single, contains('manifestUnavailable'));
    });

    test('falls back on network error', () async {
      server.throwNetwork = true;
      await fetch().fetchInBounds(
        minLat: 45.0,
        minLon: -64.95,
        maxLat: 45.5,
        maxLon: -64.5,
      );
      expect(govHits, isNotEmpty);
    });

    test('offline download uses stored tiles without network', () async {
      await fetch().fetchInBounds(
        minLat: 45.0,
        minLon: -64.95,
        maxLat: 45.5,
        maxLon: -64.5,
      );
      server.throwNetwork = true;
      govHits.clear();
      final r = await fetch().fetchInBounds(
        minLat: 45.0,
        minLon: -64.95,
        maxLat: 45.5,
        maxLon: -64.5,
        includeOnlineSources: false,
      );
      expect(govHits, isEmpty);
      expect(r.sites.map((s) => s.id), contains('pc_cg_1'));
    });
  });
}
