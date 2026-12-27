import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import '../../models/campsite.dart';
import 'camping_storage_service.dart';
import 'campsite_cache_transport.dart';

/// Why a cache lookup could not fully serve the requested bounds.
enum CampCacheFailure {
  /// No manifest is available locally and it could not be downloaded.
  manifestUnavailable,

  /// The server answered 429 (per-IP rate limit) or we are backing off.
  rateLimited,

  /// Network error, timeout, or an unexpected HTTP status.
  network,

  /// A downloaded tile did not match the sha256 in the manifest.
  checksumMismatch,

  /// A tile body could not be decoded or parsed.
  invalidTile,
}

/// Outcome of loading campsites for a bounding box from the VPS cache.
class CampCacheResult {
  /// Sites from cache tiles (verified downloads or stored copies), already
  /// filtered to the requested bounds and with out-of-tile records removed.
  final List<Campsite> sites;

  /// True when every tile intersecting the bounds was served from the cache
  /// (tiles absent from the manifest count as served: they are empty).
  final bool complete;

  /// Set when [complete] is false.
  final CampCacheFailure? failure;

  /// Manifest version (generatedAt) the tiles belong to, if known.
  final String? version;

  const CampCacheResult({
    required this.sites,
    required this.complete,
    this.failure,
    this.version,
  });
}

/// One tile listed in the manifest.
class CampCacheTileEntry {
  final String id;
  final String sha256;
  final int? count;

  const CampCacheTileEntry({
    required this.id,
    required this.sha256,
    this.count,
  });
}

/// Parsed manifest.json from atlixoutdoors.com/api/camp-sites/.
class CampCacheManifest {
  final String version;
  final Map<String, CampCacheTileEntry> tiles;

  const CampCacheManifest({required this.version, required this.tiles});

  Map<String, dynamic> toJson() => {
    'version': version,
    'tiles': {
      for (final e in tiles.entries)
        e.key: {
          'sha256': e.value.sha256,
          if (e.value.count != null) 'count': e.value.count,
        },
    },
  };

  /// Parses the server manifest. Throws [FormatException] if unusable.
  factory CampCacheManifest.parse(Object? decoded) {
    if (decoded is! Map) {
      throw const FormatException('manifest is not an object');
    }
    final rawTiles = decoded['tiles'];
    if (rawTiles is! Map) throw const FormatException('manifest has no tiles');
    final version = (decoded['generatedAt'] ?? decoded['version'])?.toString();
    if (version == null || version.isEmpty) {
      throw const FormatException('manifest has no generatedAt');
    }
    final tiles = <String, CampCacheTileEntry>{};
    rawTiles.forEach((key, value) {
      final id = key.toString();
      if (parseCampTileId(id) == null || value is! Map) return;
      final sha = value['sha256']?.toString().toLowerCase();
      if (sha == null || !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) return;
      final count = value['count'];
      tiles[id] = CampCacheTileEntry(
        id: id,
        sha256: sha,
        count: count is num ? count.toInt() : null,
      );
    });
    return CampCacheManifest(version: version, tiles: tiles);
  }

  /// Parses the compact copy stored in Hive.
  factory CampCacheManifest.fromStored(Object? decoded) {
    if (decoded is! Map) throw const FormatException('stored manifest invalid');
    return CampCacheManifest.parse({
      'generatedAt': decoded['version'],
      'tiles': decoded['tiles'],
    });
  }
}

final RegExp _tileIdRe = RegExp(r'^(-?\d+)_(-?\d+)$');

/// Parses a tile id such as "45_-65" into (lat, lon) = floor bounds.
({int lat, int lon})? parseCampTileId(String id) {
  final m = _tileIdRe.firstMatch(id);
  if (m == null) return null;
  final lat = int.tryParse(m.group(1)!);
  final lon = int.tryParse(m.group(2)!);
  if (lat == null || lon == null) return null;
  if (lat < -90 || lat > 89 || lon < -180 || lon > 179) return null;
  return (lat: lat, lon: lon);
}

String campTileId(int lat, int lon) => '${lat}_$lon';

/// Tile ids of the 1° grid intersecting the bounds (inclusive edges).
List<String> campTileIdsForBounds({
  required double minLat,
  required double minLon,
  required double maxLat,
  required double maxLon,
}) {
  if (![minLat, minLon, maxLat, maxLon].every((v) => v.isFinite)) {
    return const [];
  }
  final south = math.min(minLat, maxLat).clamp(-90.0, 90.0);
  final north = math.max(minLat, maxLat).clamp(-90.0, 90.0);
  final west = math.min(minLon, maxLon).clamp(-180.0, 180.0);
  final east = math.max(minLon, maxLon).clamp(-180.0, 180.0);
  final out = <String>[];
  for (var lat = south.floor(); lat <= north.floor(); lat++) {
    if (lat > 89) break;
    for (var lon = west.floor(); lon <= east.floor(); lon++) {
      if (lon > 179) break;
      out.add(campTileId(lat, lon));
    }
  }
  return out;
}

/// Decodes a tile body (gzip bytes or already-decompressed JSON) into sites.
/// Records outside the tile's 1° bounds, with invalid coordinates, or with an
/// unknown source are dropped. When [expectedCount] is given and the body was
/// not hash-verified, a count mismatch throws [FormatException].
List<Campsite> parseCampCacheTile(
  String tileId,
  List<int> bytes, {
  int? expectedCount,
  bool hashVerified = true,
}) {
  final bounds = parseCampTileId(tileId);
  if (bounds == null) throw FormatException('bad tile id $tileId');
  List<int> jsonBytes = bytes;
  if (bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) {
    jsonBytes = const GZipDecoder().decodeBytes(bytes);
  }
  final decoded = jsonDecode(utf8.decode(jsonBytes));
  if (decoded is! Map || decoded['sites'] is! List) {
    throw FormatException('tile $tileId has no sites list');
  }
  final rawSites = decoded['sites'] as List;
  if (!hashVerified &&
      expectedCount != null &&
      rawSites.length != expectedCount) {
    throw FormatException('tile $tileId count mismatch');
  }
  final out = <Campsite>[];
  for (final item in rawSites) {
    if (item is! Map) continue;
    final map = Map<String, dynamic>.from(item);
    final src = map['source'];
    if (src != 'parksCanada' &&
        src != 'recreationGov' &&
        src != 'blm' &&
        src != 'usfs') {
      continue;
    }
    final lat = map['lat'];
    final lon = map['lon'];
    if (lat is! num || lon is! num) continue;
    final la = lat.toDouble();
    final lo = lon.toDouble();
    if (!la.isFinite || !lo.isFinite) continue;
    if (map['id'] is! String || map['name'] is! String) continue;
    // Drop records that do not fall inside their tile (bad source coords).
    if (la < bounds.lat || la >= bounds.lat + 1) continue;
    if (lo < bounds.lon || lo >= bounds.lon + 1) continue;
    try {
      out.add(Campsite.fromJson(map));
    } catch (_) {}
  }
  return out;
}

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// Loads campsites from the Atlix VPS cache at
/// https://atlixoutdoors.com/api/camp-sites/ (static, read-only files).
///
/// - The manifest is cached in Hive and revalidated with If-None-Match at most
///   once a day.
/// - Only tiles listed in the manifest and intersecting the bounds are
///   downloaded, at most [maxConcurrentTileRequests] at a time.
/// - Downloaded gzip tiles are checked against the manifest sha256.
/// - Verified tiles are stored in Hive keyed by tile and manifest version and
///   are reused offline.
/// - On 429 the service backs off (Retry-After or exponential) and does not
///   contact the server until the backoff ends.
class CampsiteCacheService {
  static const String baseUrl = 'https://atlixoutdoors.com/api/camp-sites/';
  static const Duration manifestMaxAge = Duration(hours: 24);
  static const Duration requestTimeout = Duration(seconds: 15);
  static const int maxConcurrentTileRequests = 3;
  static const Duration initialBackoff = Duration(seconds: 30);
  static const Duration maxBackoff = Duration(minutes: 15);
  static const Duration networkFailureCooldown = Duration(seconds: 60);

  static const String _manifestKey = 'manifest';
  static const String _etagKey = 'manifest_etag';
  static const String _checkedKey = 'manifest_checked_at';
  static const String _tilePrefix = 'tile:';
  static const String _latestPrefix = 'latest:';

  static final CampsiteCacheService instance = CampsiteCacheService();

  final CampingStorageService _storage;
  final CampCacheGetter _get;
  final DateTime Function() _now;

  CampsiteCacheService({
    CampingStorageService? storage,
    CampCacheGetter? getter,
    DateTime Function()? clock,
  }) : _storage = storage ?? CampingStorageService.instance,
       _get = getter ?? defaultCampCacheGet,
       _now = clock ?? DateTime.now;

  CampCacheManifest? _manifest;
  bool _manifestLoadedFromStore = false;
  Future<CampCacheManifest?>? _manifestInFlight;

  DateTime? _backoffUntil;
  int _rateLimitStrikes = 0;
  DateTime? _networkCooldownUntil;

  final Map<String, List<Campsite>> _memoryTiles = {};
  final Map<String, Future<_TileOutcome>> _tileInFlight = {};

  /// Exposed for tests.
  @visibleForTesting
  DateTime? get backoffUntil => _backoffUntil;

  bool get _inBackoff {
    final until = _backoffUntil;
    return until != null && _now().isBefore(until);
  }

  bool get _inNetworkCooldown {
    final until = _networkCooldownUntil;
    return until != null && _now().isBefore(until);
  }

  void _noteRateLimited(String? retryAfter) {
    // Parallel requests that were already in flight when the first 429
    // arrived belong to the same episode; count them once.
    if (_inBackoff) return;
    _rateLimitStrikes++;
    var wait = initialBackoff * math.pow(2, _rateLimitStrikes - 1).toDouble();
    final secs = int.tryParse(retryAfter?.trim() ?? '');
    if (secs != null && secs > 0) {
      final ra = Duration(seconds: secs);
      if (ra > wait) wait = ra;
    }
    if (wait > maxBackoff) wait = maxBackoff;
    _backoffUntil = _now().add(wait);
    debugPrint('[Camping] cache rate limited; backing off ${wait.inSeconds}s');
  }

  void _noteNetworkFailure() {
    _networkCooldownUntil = _now().add(networkFailureCooldown);
  }

  // ---------------------------------------------------------------- manifest

  Future<CampCacheManifest?> _loadStoredManifest() async {
    if (_manifestLoadedFromStore) return _manifest;
    _manifestLoadedFromStore = true;
    try {
      final raw = await _storage.readCacheEntry(_manifestKey);
      if (raw != null) {
        _manifest = CampCacheManifest.fromStored(jsonDecode(raw));
      }
    } catch (e) {
      debugPrint('[Camping] stored cache manifest unreadable: $e');
    }
    return _manifest;
  }

  /// Returns the current manifest, refreshing it at most daily. Never throws.
  Future<CampCacheManifest?> manifest({bool allowNetwork = true}) async {
    final stored = await _loadStoredManifest();
    if (!allowNetwork) return stored;
    if (_inBackoff || _inNetworkCooldown) return stored;
    try {
      final checkedRaw = await _storage.readCacheEntry(_checkedKey);
      final checked = checkedRaw == null ? null : DateTime.tryParse(checkedRaw);
      if (stored != null &&
          checked != null &&
          _now().difference(checked) < manifestMaxAge &&
          !_now().isBefore(checked)) {
        return stored;
      }
    } catch (_) {}
    final pending = _manifestInFlight;
    if (pending != null) return pending;
    final future = _refreshManifest(stored);
    _manifestInFlight = future;
    try {
      return await future;
    } finally {
      _manifestInFlight = null;
    }
  }

  Future<CampCacheManifest?> _refreshManifest(CampCacheManifest? stored) async {
    try {
      final etag = await _storage.readCacheEntry(_etagKey);
      final headers = <String, String>{'Accept-Encoding': 'identity'};
      if (stored != null && etag != null && etag.isNotEmpty) {
        headers['If-None-Match'] = etag;
      }
      final resp = await _get(
        Uri.parse('${baseUrl}manifest.json'),
        headers: headers,
        timeout: requestTimeout,
      );
      final nowIso = _now().toUtc().toIso8601String();
      if (resp.statusCode == 304 && stored != null) {
        await _storage.writeCacheEntry(_checkedKey, nowIso);
        return stored;
      }
      if (resp.statusCode == 429) {
        _noteRateLimited(resp.header('retry-after'));
        return stored;
      }
      if (resp.statusCode != 200) {
        _noteNetworkFailure();
        return stored;
      }
      var bytes = resp.bodyBytes;
      if (bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) {
        bytes = Uint8List.fromList(const GZipDecoder().decodeBytes(bytes));
      }
      final parsed = CampCacheManifest.parse(jsonDecode(utf8.decode(bytes)));
      _manifest = parsed;
      _rateLimitStrikes = 0;
      await _storage.writeCacheEntry(_manifestKey, jsonEncode(parsed.toJson()));
      final newEtag = resp.header('etag');
      if (newEtag != null && newEtag.isNotEmpty) {
        await _storage.writeCacheEntry(_etagKey, newEtag);
      } else {
        await _storage.deleteCacheEntries([_etagKey]);
      }
      await _storage.writeCacheEntry(_checkedKey, nowIso);
      unawaited(_pruneOldVersions(parsed.version));
      return parsed;
    } catch (e) {
      debugPrint('[Camping] cache manifest refresh failed: $e');
      _noteNetworkFailure();
      return stored;
    }
  }

  // ------------------------------------------------------------------- tiles

  String _tileKey(String version, String id) => '$_tilePrefix$version:$id';

  Future<List<Campsite>?> _readStoredTile(String id, {String? version}) async {
    try {
      String? v = version;
      if (v != null) {
        final mem = _memoryTiles[_tileKey(v, id)];
        if (mem != null) return mem;
      } else {
        v = await _storage.readCacheEntry('$_latestPrefix$id');
        if (v == null) return null;
        final mem = _memoryTiles[_tileKey(v, id)];
        if (mem != null) return mem;
      }
      var raw = await _storage.readCacheEntry(_tileKey(v, id));
      if (raw == null && version != null) {
        // Fall back to the newest stored copy of this tile.
        final latest = await _storage.readCacheEntry('$_latestPrefix$id');
        if (latest == null) return null;
        v = latest;
        raw = await _storage.readCacheEntry(_tileKey(v, id));
      }
      if (raw == null) return null;
      final sites = parseCampCacheTile(id, utf8.encode(raw));
      _memoryTiles[_tileKey(v, id)] = sites;
      return sites;
    } catch (e) {
      debugPrint('[Camping] stored cache tile $id unreadable: $e');
      return null;
    }
  }

  Future<void> _storeTile(String version, String id, String json) async {
    try {
      await _storage.writeCacheEntry(_tileKey(version, id), json);
      await _storage.writeCacheEntry('$_latestPrefix$id', version);
    } catch (e) {
      debugPrint('[Camping] could not store cache tile $id: $e');
    }
  }

  Future<_TileOutcome> _downloadTile(
    CampCacheManifest m,
    CampCacheTileEntry e,
  ) {
    final key = _tileKey(m.version, e.id);
    final pending = _tileInFlight[key];
    if (pending != null) return pending;
    final f = _downloadTileInner(m, e);
    _tileInFlight[key] = f;
    f.whenComplete(() => _tileInFlight.remove(key));
    return f;
  }

  Future<_TileOutcome> _downloadTileInner(
    CampCacheManifest m,
    CampCacheTileEntry e,
  ) async {
    final CampCacheHttpResponse resp;
    try {
      resp = await _get(
        Uri.parse('${baseUrl}tiles/${e.id}.json.gz'),
        headers: const {'Accept-Encoding': 'identity'},
        timeout: requestTimeout,
      );
    } catch (err) {
      debugPrint('[Camping] cache tile ${e.id} download failed: $err');
      return const _TileOutcome.failed(CampCacheFailure.network);
    }
    if (resp.statusCode == 429) {
      return _TileOutcome.failed(
        CampCacheFailure.rateLimited,
        retryAfter: resp.header('retry-after'),
      );
    }
    if (resp.statusCode == 404) {
      // Listed but gone (e.g. mid-publish). Treat as empty, do not retry.
      return const _TileOutcome.ok([]);
    }
    if (resp.statusCode != 200) {
      return const _TileOutcome.failed(CampCacheFailure.network);
    }
    final bytes = resp.bodyBytes;
    final isGzip = bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b;
    if (isGzip) {
      final digest = _hex(Sha256().toSync().hashSync(bytes).bytes);
      if (digest != e.sha256) {
        debugPrint('[Camping] cache tile ${e.id} sha256 mismatch');
        return const _TileOutcome.failed(CampCacheFailure.checksumMismatch);
      }
    }
    try {
      final jsonBytes = isGzip ? const GZipDecoder().decodeBytes(bytes) : bytes;
      final json = utf8.decode(jsonBytes);
      final sites = parseCampCacheTile(
        e.id,
        jsonBytes,
        expectedCount: e.count,
        hashVerified: isGzip,
      );
      await _storeTile(m.version, e.id, json);
      _memoryTiles[_tileKey(m.version, e.id)] = sites;
      return _TileOutcome.ok(sites);
    } catch (err) {
      debugPrint('[Camping] cache tile ${e.id} invalid: $err');
      return const _TileOutcome.failed(CampCacheFailure.invalidTile);
    }
  }

  Future<void> _pruneOldVersions(String current) async {
    try {
      final keys = await _storage.cacheEntryKeys();
      final stale = <String>[];
      for (final k in keys) {
        if (!k.startsWith(_tilePrefix)) continue;
        final rest = k.substring(_tilePrefix.length);
        final sep = rest.lastIndexOf(':');
        if (sep < 0) continue;
        final version = rest.substring(0, sep);
        final id = rest.substring(sep + 1);
        if (version == current) continue;
        final latest = await _storage.readCacheEntry('$_latestPrefix$id');
        if (latest == version) continue; // keep newest stored copy per tile
        stale.add(k);
      }
      if (stale.isNotEmpty) await _storage.deleteCacheEntries(stale);
    } catch (_) {}
  }

  // ----------------------------------------------------------------- queries

  List<Campsite> _filterBounds(
    Iterable<Campsite> sites, {
    required double minLat,
    required double minLon,
    required double maxLat,
    required double maxLon,
  }) {
    final byId = <String, Campsite>{};
    for (final s in sites) {
      if (s.lat >= minLat &&
          s.lat <= maxLat &&
          s.lon >= minLon &&
          s.lon <= maxLon) {
        byId[s.id] = s;
      }
    }
    return byId.values.toList();
  }

  /// Loads campsites for the bounds from the VPS cache, downloading missing
  /// tiles when [allowNetwork] is true. Never throws.
  Future<CampCacheResult> sitesInBounds({
    required double minLat,
    required double minLon,
    required double maxLat,
    required double maxLon,
    bool allowNetwork = true,
  }) async {
    try {
      return await _sitesInBounds(
        minLat: minLat,
        minLon: minLon,
        maxLat: maxLat,
        maxLon: maxLon,
        allowNetwork: allowNetwork,
      );
    } catch (e) {
      debugPrint('[Camping] cache lookup failed: $e');
      return const CampCacheResult(
        sites: [],
        complete: false,
        failure: CampCacheFailure.network,
      );
    }
  }

  Future<CampCacheResult> _sitesInBounds({
    required double minLat,
    required double minLon,
    required double maxLat,
    required double maxLon,
    required bool allowNetwork,
  }) async {
    final m = await manifest(allowNetwork: allowNetwork);
    final ids = campTileIdsForBounds(
      minLat: minLat,
      minLon: minLon,
      maxLat: maxLat,
      maxLon: maxLon,
    );
    final collected = <Campsite>[];
    CampCacheFailure? failure;
    var uncovered = false;
    final incompleteOffline = <String>{};

    if (m == null) {
      // No manifest: serve whatever tiles were stored earlier, if any.
      for (final id in ids) {
        final stored = await _readStoredTile(id);
        if (stored != null) collected.addAll(stored);
      }
      // Without a manifest we cannot know which tiles exist, so this is
      // only complete when nothing was ever needed. Report incomplete.
      return CampCacheResult(
        sites: _filterBounds(
          collected,
          minLat: minLat,
          minLon: minLon,
          maxLat: maxLat,
          maxLon: maxLon,
        ),
        complete: false,
        failure: _inBackoff
            ? CampCacheFailure.rateLimited
            : CampCacheFailure.manifestUnavailable,
      );
    }

    final missing = <CampCacheTileEntry>[];
    for (final id in ids) {
      final entry = m.tiles[id];
      if (entry == null) continue; // not in manifest: empty tile
      final current = await _readStoredTile(id, version: m.version);
      final hasCurrent =
          current != null &&
          (await _storage.readCacheEntry(_tileKey(m.version, id))) != null;
      if (hasCurrent) {
        collected.addAll(current);
      } else {
        missing.add(entry);
      }
    }

    if (missing.isNotEmpty) {
      final canDownload = allowNetwork && !_inBackoff && !_inNetworkCooldown;
      if (!canDownload) {
        failure = !allowNetwork
            ? null
            : _inBackoff
            ? CampCacheFailure.rateLimited
            : CampCacheFailure.network;
        for (final e in missing) {
          final stored = await _readStoredTile(e.id);
          if (stored != null) {
            collected.addAll(stored);
          } else if (!allowNetwork) {
            failure ??= CampCacheFailure.network;
          } else {
            failure ??= CampCacheFailure.network;
          }
          if (stored == null) {
            incompleteOffline.add(e.id);
            uncovered = true;
          }
        }
      } else {
        final outcomes = await _downloadAll(m, missing);
        for (var i = 0; i < missing.length; i++) {
          final o = outcomes[i];
          if (o != null && o.sites != null) {
            collected.addAll(o.sites!);
            continue;
          }
          failure ??= o?.failure ?? CampCacheFailure.network;
          final stored = await _readStoredTile(missing[i].id);
          if (stored != null) {
            collected.addAll(stored);
          } else {
            uncovered = true;
          }
        }
      }
    }

    // Offline lookups are complete only if every needed tile was stored.
    // A failed download is still covered when an older stored copy of that
    // tile exists; otherwise the caller falls back to the direct sources.
    var complete = failure == null || !uncovered;
    if (!allowNetwork && missing.isNotEmpty) {
      for (final e in missing) {
        if (incompleteOffline.contains(e.id)) complete = false;
      }
    }

    return CampCacheResult(
      sites: _filterBounds(
        collected,
        minLat: minLat,
        minLon: minLon,
        maxLat: maxLat,
        maxLon: maxLon,
      ),
      complete: complete,
      failure: complete ? null : (failure ?? CampCacheFailure.network),
      version: m.version,
    );
  }

  /// Downloads [entries] with bounded concurrency. Stops scheduling new
  /// requests after the first failure; unscheduled entries get null.
  Future<List<_TileOutcome?>> _downloadAll(
    CampCacheManifest m,
    List<CampCacheTileEntry> entries,
  ) async {
    final results = List<_TileOutcome?>.filled(entries.length, null);
    var next = 0;
    var stop = false;
    Future<void> worker() async {
      while (!stop) {
        if (_inBackoff) {
          stop = true;
          break;
        }
        final i = next++;
        if (i >= entries.length) break;
        final o = await _downloadTile(m, entries[i]);
        results[i] = o;
        if (o.sites == null) {
          stop = true;
          if (o.failure == CampCacheFailure.rateLimited) {
            _noteRateLimited(o.retryAfter);
          } else {
            // Network error, checksum mismatch or invalid tile: pause cache
            // requests briefly instead of refetching on every map idle.
            _noteNetworkFailure();
          }
          break;
        }
      }
    }

    final workers = math.min(maxConcurrentTileRequests, entries.length);
    await Future.wait(List.generate(workers, (_) => worker()));
    return results;
  }

  /// Sites from tiles already stored on the device that intersect the bounds.
  /// Never touches the network. Used to show cached campsites offline.
  Future<List<Campsite>> storedSitesInBounds({
    required double minLat,
    required double minLon,
    required double maxLat,
    required double maxLon,
  }) async {
    final r = await sitesInBounds(
      minLat: minLat,
      minLon: minLon,
      maxLat: maxLat,
      maxLon: maxLon,
      allowNetwork: false,
    );
    return r.sites;
  }

  /// All sites from tiles stored on the device. Never touches the network.
  Future<List<Campsite>> allStoredSites() async {
    try {
      final keys = await _storage.cacheEntryKeys();
      final out = <String, Campsite>{};
      for (final k in keys) {
        if (!k.startsWith(_latestPrefix)) continue;
        final id = k.substring(_latestPrefix.length);
        final sites = await _readStoredTile(id);
        if (sites == null) continue;
        for (final s in sites) {
          out[s.id] = s;
        }
      }
      return out.values.toList();
    } catch (e) {
      debugPrint('[Camping] could not read stored cache tiles: $e');
      return const [];
    }
  }
}

class _TileOutcome {
  final List<Campsite>? sites;
  final CampCacheFailure? failure;
  final String? retryAfter;

  const _TileOutcome.ok(this.sites) : failure = null, retryAfter = null;
  const _TileOutcome.failed(this.failure, {this.retryAfter}) : sites = null;
}
