import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../config.dart';
import 'land_pack_service.dart';
import 'pmtiles_reader.dart';

/// Vector tile layer name inside every parcel PMTiles pack (matches
/// `tippecanoe -l parcels` in `tools/build_parcel_tiles.py`).
const String kParcelSourceLayer = 'parcels';

/// One downloadable private-property parcel chunk listed in
/// `parcels-index.json`.
class ParcelPackInfo {
  final String id;
  final String region;
  final String name;
  final String file;

  /// Absolute download URL; empty when the index gives only [file]
  /// (then resolved next to the index URL).
  final String url;
  final int sizeBytes;
  final String sha256;

  /// Geographic bounding box as `[west, south, east, north]`.
  final List<double> bounds;
  final int parcels;
  final bool hasOwner;
  final String source;
  final String license;

  const ParcelPackInfo({
    required this.id,
    required this.region,
    required this.name,
    required this.file,
    this.url = '',
    this.sizeBytes = 0,
    this.sha256 = '',
    this.bounds = const [],
    this.parcels = 0,
    this.hasOwner = false,
    this.source = '',
    this.license = '',
  });

  factory ParcelPackInfo.fromJson(Map<String, dynamic> j) {
    final id = ((j['id'] as String?) ?? '').toLowerCase();
    final rawBounds = j['bounds'];
    final bounds = rawBounds is List && rawBounds.length == 4
        ? rawBounds.map((e) => (e as num).toDouble()).toList(growable: false)
        : const <double>[];
    return ParcelPackInfo(
      id: id,
      region: ((j['region'] as String?) ?? '').toLowerCase(),
      name: (j['name'] as String?) ?? id,
      file: (j['file'] as String?) ?? '$id.pmtiles',
      url: (j['url'] as String?) ?? '',
      sizeBytes: ((j['size'] ?? j['size_bytes']) as num?)?.toInt() ?? 0,
      sha256: (j['sha256'] as String?) ?? '',
      bounds: bounds,
      parcels: (j['parcels'] as num?)?.toInt() ?? 0,
      hasOwner: (j['has_owner'] as bool?) ?? false,
      source: (j['source'] as String?) ?? '',
      license: (j['license'] as String?) ?? '',
    );
  }

  /// Download URL, resolving a relative [file] against [indexUrl].
  Uri downloadUri(String indexUrl) =>
      url.isNotEmpty ? Uri.parse(url) : Uri.parse(indexUrl).resolve(file);

  /// True when [lat]/[lon] falls inside this pack's `[west, south, east, north]`
  /// bounding box.
  bool containsPoint(double lat, double lon) {
    if (bounds.length != 4) return false;
    return lon >= bounds[0] &&
        lon <= bounds[2] &&
        lat >= bounds[1] &&
        lat <= bounds[3];
  }

  /// True when this pack's `[west, south, east, north]` box overlaps the
  /// rectangle `[south, west, north, east]`.
  bool intersectsBounds(double south, double west, double north, double east) {
    if (bounds.length != 4) return false;
    final pWest = bounds[0];
    final pSouth = bounds[1];
    final pEast = bounds[2];
    final pNorth = bounds[3];
    return pWest <= east && pEast >= west && pSouth <= north && pNorth >= south;
  }
}

/// The hosted parcel index built by `tools/build_parcel_tiles.py`.
class ParcelIndex {
  final int version;
  final String generated;
  final String releaseTag;
  final int minZoom;
  final int maxZoom;
  final String sourceLayer;
  final List<ParcelPackInfo> packs;

  const ParcelIndex({
    this.version = 1,
    this.generated = '',
    this.releaseTag = '',
    this.minZoom = 12,
    this.maxZoom = 16,
    this.sourceLayer = kParcelSourceLayer,
    this.packs = const [],
  });

  factory ParcelIndex.fromJson(Map<String, dynamic> j) {
    final parsed = <ParcelPackInfo>[];
    final raw = j['packs'];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          final info = ParcelPackInfo.fromJson(item.cast<String, dynamic>());
          if (ParcelPackService.idPattern.hasMatch(info.id)) {
            parsed.add(info);
          }
        }
      }
    }
    return ParcelIndex(
      version: (j['version'] as num?)?.toInt() ?? 1,
      generated: (j['generated'] as String?) ?? '',
      releaseTag: (j['release_tag'] as String?) ?? '',
      minZoom: (j['min_zoom'] as num?)?.toInt() ?? 12,
      maxZoom: (j['max_zoom'] as num?)?.toInt() ?? 16,
      sourceLayer: (j['source_layer'] as String?) ?? kParcelSourceLayer,
      packs: parsed,
    );
  }

  static ParcelIndex parse(String body) =>
      ParcelIndex.fromJson(jsonDecode(body) as Map<String, dynamic>);

  ParcelPackInfo? packById(String id) {
    for (final p in packs) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// All chunks whose bounding box contains [lat]/[lon].
  List<ParcelPackInfo> packsForPoint(double lat, double lon) => [
    for (final p in packs)
      if (p.containsPoint(lat, lon)) p,
  ];

  /// All chunks overlapping `[south, west, north, east]`.
  List<ParcelPackInfo> packsIntersectingBounds(
    double south,
    double west,
    double north,
    double east,
  ) => [
    for (final p in packs)
      if (p.intersectsBounds(south, west, north, east)) p,
  ];

  /// Metadata for the first pack matching [region] (e.g. `us-vt`, `ca-nb`).
  ParcelPackInfo? firstPackForRegion(String region) {
    final norm = region.toLowerCase();
    for (final p in packs) {
      if (p.region == norm) return p;
    }
    return null;
  }
}

/// An installed parcel pack, opened and ready to serve tiles.
class InstalledParcelPack {
  final String id;
  final int bytes;
  final PmtilesArchive archive;
  const InstalledParcelPack(this.id, this.bytes, this.archive);
}

/// Downloads per-region private-property parcel boundary PMTiles chunks from
/// the atlix-land-data GitHub Releases, keeps them on device for 100% offline
/// use, and serves them through [LandPackService]'s shared loopback tile
/// server.
class ParcelPackService {
  ParcelPackService._();
  static final ParcelPackService instance = ParcelPackService._();

  /// Pack ids look like `us-vt-north`, `ca-nb-sw`, `us-mt`, etc.
  static final RegExp idPattern = RegExp(r'^[a-z]{2}-[a-z0-9-]{2,24}$');

  /// Prefix used for parcel packs on the shared loopback tile server.
  static const String serverPrefix = 'parcel-';

  static const Duration _retryAfter = Duration(minutes: 2);
  static const Duration _updateCheckEvery = Duration(days: 7);
  static const int largePackBytes = 15 * 1000 * 1000;

  final ValueNotifier<int> revision = ValueNotifier<int>(0);
  final Map<String, InstalledParcelPack> _installed = {};
  final Set<String> _inFlight = {};
  final Map<String, DateTime> _lastFailure = {};
  ParcelIndex? _index;
  DateTime? _indexFailedAt;
  bool _loaded = false;
  Directory? _dir;
  bool offlineNoticeShown = false;

  String get indexUrl => AppConfig.parcelIndexUrl.trim();
  bool get isConfigured => indexUrl.isNotEmpty;

  List<InstalledParcelPack> get installed =>
      _installed.values.toList()..sort((a, b) => a.id.compareTo(b.id));
  bool isInstalled(String id) => _installed.containsKey(id);
  InstalledParcelPack? pack(String id) => _installed[id];

  /// Last index seen (live or cached), if any.
  ParcelIndex? get cachedIndex => _index;

  Future<Directory> _packsDir() async {
    if (_dir != null) return _dir!;
    final support = await getApplicationSupportDirectory();
    final d = Directory('${support.path}/parcel_packs');
    if (!await d.exists()) await d.create(recursive: true);
    return _dir = d;
  }

  File _indexCache(Directory d) => File('${d.path}/parcels-index.json');
  File _recordsFile(Directory d) => File('${d.path}/installed.json');

  /// Opens every downloaded parcel pack and registers it with the shared
  /// loopback tile server.
  Future<void> loadInstalled() async {
    if (_loaded) return;
    final d = await _packsDir();
    await for (final f in d.list()) {
      if (f is! File || !f.path.endsWith('.pmtiles')) continue;
      final id = f.uri.pathSegments.last.replaceAll('.pmtiles', '');
      if (!idPattern.hasMatch(id) || _installed.containsKey(id)) continue;
      try {
        _register(id, await f.length(), await PmtilesArchive.open(f.path));
      } catch (e) {
        debugPrint('[ParcelPacks] skipping unreadable pack $id: $e');
      }
    }
    _loaded = true;
  }

  void _register(String id, int bytes, PmtilesArchive archive) {
    _installed[id] = InstalledParcelPack(id, bytes, archive);
    LandPackService.instance.externalArchives['$serverPrefix$id'] = archive;
  }

  Future<void> _close(String id) async {
    LandPackService.instance.externalArchives.remove('$serverPrefix$id');
    final old = _installed.remove(id);
    if (old != null) await old.archive.close();
  }

  /// Fetches `parcels-index.json` (live, else cached copy). Null when neither
  /// is available.
  Future<ParcelIndex?> fetchIndex({bool remoteOnly = false}) async {
    final d = await _packsDir();
    String? body;
    if (isConfigured) {
      try {
        final r = await http
            .get(Uri.parse(indexUrl))
            .timeout(const Duration(seconds: 15));
        if (r.statusCode == 200) {
          ParcelIndex.parse(r.body); // validate before caching
          body = r.body;
          await _indexCache(d).writeAsString(body);
        }
      } catch (e) {
        debugPrint('[ParcelPacks] index fetch failed: $e');
      }
    }
    if (body == null && remoteOnly) return null;
    if (body == null && await _indexCache(d).exists()) {
      body = await _indexCache(d).readAsString();
    }
    if (body == null) return null;
    try {
      return _index = ParcelIndex.parse(body);
    } catch (e) {
      debugPrint('[ParcelPacks] bad index: $e');
      return null;
    }
  }

  /// Index for UI/overlay use: memoised, retried at most every [_retryAfter].
  Future<ParcelIndex?> index() async {
    if (_index != null) return _index;
    final f = _indexFailedAt;
    if (f != null && DateTime.now().difference(f) < _retryAfter) return null;
    final idx = await fetchIndex();
    if (idx == null) _indexFailedAt = DateTime.now();
    return idx;
  }

  /// Ensures all parcel chunks covering [lat]/[lon] are installed locally.
  Future<({LandEnsureResult result, List<InstalledParcelPack> packs})>
  ensurePacksForPoint(double lat, double lon, {bool allowLarge = true}) async {
    await loadInstalled();
    if (!isConfigured) {
      return (result: LandEnsureResult.noCoverage, packs: const <InstalledParcelPack>[]);
    }
    final idx = await index();
    if (idx == null) {
      // Offline with no cached index — still return any installed packs whose
      // PMTiles header bounds cover the point.
      final local = _installedPacksForPoint(lat, lon);
      return (
        result: local.isNotEmpty
            ? LandEnsureResult.present
            : LandEnsureResult.offline,
        packs: local,
      );
    }
    final matching = idx.packsForPoint(lat, lon);
    if (matching.isEmpty) {
      return (result: LandEnsureResult.noCoverage, packs: const <InstalledParcelPack>[]);
    }
    return _ensurePackList(matching, allowLarge: allowLarge);
  }

  /// Ensures all parcel chunks overlapping [bounds] (`[south, west, north, east]`)
  /// are installed locally.
  Future<({LandEnsureResult result, List<InstalledParcelPack> packs})>
  ensurePacksForBounds(List<double> bounds, {bool allowLarge = true}) async {
    await loadInstalled();
    if (!isConfigured || bounds.length != 4) {
      return (result: LandEnsureResult.noCoverage, packs: const <InstalledParcelPack>[]);
    }
    final idx = await index();
    if (idx == null) {
      final local = _installedPacksForBounds(
        bounds[0],
        bounds[1],
        bounds[2],
        bounds[3],
      );
      return (
        result: local.isNotEmpty
            ? LandEnsureResult.present
            : LandEnsureResult.offline,
        packs: local,
      );
    }
    final matching = idx.packsIntersectingBounds(
      bounds[0],
      bounds[1],
      bounds[2],
      bounds[3],
    );
    if (matching.isEmpty) {
      return (result: LandEnsureResult.noCoverage, packs: const <InstalledParcelPack>[]);
    }
    return _ensurePackList(matching, allowLarge: allowLarge);
  }

  Future<({LandEnsureResult result, List<InstalledParcelPack> packs})>
  _ensurePackList(
    List<ParcelPackInfo> matching, {
    required bool allowLarge,
  }) async {
    var overall = LandEnsureResult.present;
    final ready = <InstalledParcelPack>[];
    for (final info in matching) {
      final r = await ensurePack(info.id, allowLarge: allowLarge);
      final p = _installed[info.id];
      if (p != null) ready.add(p);
      if (r == LandEnsureResult.installed &&
          overall == LandEnsureResult.present) {
        overall = LandEnsureResult.installed;
      } else if (r == LandEnsureResult.offline || r == LandEnsureResult.failed) {
        overall = r;
      }
    }
    return (result: overall, packs: ready);
  }

  List<InstalledParcelPack> _installedPacksForPoint(double lat, double lon) => [
    for (final p in _installed.values)
      if (_headerContains(p.archive.header.bounds, lat, lon)) p,
  ];

  List<InstalledParcelPack> _installedPacksForBounds(
    double south,
    double west,
    double north,
    double east,
  ) => [
    for (final p in _installed.values)
      if (_headerIntersects(p.archive.header.bounds, south, west, north, east))
        p,
  ];

  static bool _headerContains(List<double> b, double lat, double lon) =>
      b.length == 4 &&
      lon >= b[0] &&
      lon <= b[2] &&
      lat >= b[1] &&
      lat <= b[3];

  static bool _headerIntersects(
    List<double> b,
    double south,
    double west,
    double north,
    double east,
  ) =>
      b.length == 4 &&
      b[0] <= east &&
      b[2] >= west &&
      b[1] <= north &&
      b[3] >= south;

  Future<LandEnsureResult> ensurePack(
    String id, {
    bool allowLarge = true,
    bool force = false,
  }) async {
    await loadInstalled();
    if (!force && _installed.containsKey(id)) return LandEnsureResult.present;
    if (!isConfigured) return LandEnsureResult.noCoverage;
    if (_inFlight.contains(id)) return LandEnsureResult.deferred;
    final failedAt = _lastFailure[id];
    if (failedAt != null && DateTime.now().difference(failedAt) < _retryAfter) {
      return LandEnsureResult.offline;
    }
    _inFlight.add(id);
    try {
      final idx = await index();
      if (idx == null) {
        _lastFailure[id] = DateTime.now();
        return LandEnsureResult.offline;
      }
      final info = idx.packById(id);
      if (info == null) return LandEnsureResult.noCoverage;
      if (!allowLarge &&
          info.sizeBytes > largePackBytes &&
          !await LandPackService.instance.onWifi()) {
        return LandEnsureResult.deferred;
      }
      await download(info);
      _lastFailure.remove(id);
      return LandEnsureResult.installed;
    } catch (e) {
      _lastFailure[id] = DateTime.now();
      debugPrint('[ParcelPacks] download of $id failed: $e');
      return (e is SocketException ||
              e is TimeoutException ||
              e is http.ClientException)
          ? LandEnsureResult.offline
          : LandEnsureResult.failed;
    } finally {
      _inFlight.remove(id);
    }
  }

  /// Background prefetch for the given points; large packs wait for Wi-Fi.
  /// Also runs the weekly sha256 update check.
  Future<void> prefetch(List<(double, double)> points) async {
    if (!isConfigured) return;
    try {
      final idx = await index();
      if (idx == null) return;
      final ids = <String>{};
      for (final (lat, lon) in points) {
        for (final p in idx.packsForPoint(lat, lon)) {
          ids.add(p.id);
        }
      }
      for (final id in ids) {
        await ensurePack(id, allowLarge: false);
      }
      await checkForUpdates();
    } catch (e) {
      debugPrint('[ParcelPacks] prefetch failed: $e');
    }
  }

  /// Downloads every parcel chunk overlapping `[south, west, north, east]`
  /// when the user saves an offline map region.
  Future<void> prefetchBounds(List<double> bounds) async {
    if (!isConfigured || bounds.length != 4) return;
    try {
      await ensurePacksForBounds(bounds, allowLarge: true);
    } catch (e) {
      debugPrint('[ParcelPacks] prefetchBounds failed: $e');
    }
  }

  Future<Map<String, dynamic>> _readRecords() async {
    try {
      final d = await _packsDir();
      return jsonDecode(await _recordsFile(d).readAsString())
          as Map<String, dynamic>;
    } catch (_) {
      return {'packs': <String, dynamic>{}};
    }
  }

  Future<void> _writeRecords(Map<String, dynamic> rec) async {
    final d = await _packsDir();
    await _recordsFile(d).writeAsString(jsonEncode(rec));
  }

  /// Re-downloads installed parcel packs whose sha256 changed in the remote
  /// index. Runs at most once a week and defers large packs off Wi-Fi.
  Future<void> checkForUpdates() async {
    if (!isConfigured) return;
    final rec = await _readRecords();
    final last = DateTime.tryParse((rec['lastCheck'] as String?) ?? '');
    if (last != null &&
        DateTime.now().difference(last) < _updateCheckEvery) {
      return;
    }
    await loadInstalled();
    final fresh = await fetchIndex(remoteOnly: true);
    if (fresh == null) return;
    final packs = Map<String, dynamic>.from((rec['packs'] as Map?) ?? const {});
    for (final id in packsNeedingUpdate(
      fresh,
      packs,
      _installed.keys.toList(),
    )) {
      debugPrint('[ParcelPacks] updating $id');
      await ensurePack(id, allowLarge: false, force: true);
    }
    for (final id in _installed.keys) {
      packs.putIfAbsent(id, () => fresh.packById(id)?.sha256 ?? '');
    }
    final now = await _readRecords();
    await _writeRecords({
      'lastCheck': DateTime.now().toIso8601String(),
      'packs': {...packs, ...Map<String, dynamic>.from(now['packs'] as Map)},
    });
  }

  /// Installed packs whose recorded sha256 differs from [idx].
  @visibleForTesting
  static List<String> packsNeedingUpdate(
    ParcelIndex idx,
    Map<String, dynamic> recorded,
    Iterable<String> installed,
  ) {
    final out = <String>[];
    for (final id in installed) {
      final info = idx.packById(id);
      if (info != null &&
          info.sha256.isNotEmpty &&
          recorded[id] is String &&
          recorded[id] != info.sha256) {
        out.add(id);
      }
    }
    return out;
  }

  /// Downloads [info] atomically to local storage, probes it with
  /// [PmtilesArchive.open], and registers it with the loopback tile server.
  Future<void> download(
    ParcelPackInfo info, {
    void Function(double progress)? onProgress,
  }) async {
    final d = await _packsDir();
    final dest = File('${d.path}/${info.id}.pmtiles');
    final part = File('${dest.path}.part');
    final client = http.Client();
    try {
      final req = http.Request('GET', info.downloadUri(indexUrl))
        ..followRedirects = true
        ..maxRedirects = 10;
      final resp = await client.send(req).timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200) {
        throw HttpException('HTTP ${resp.statusCode} for ${info.file}');
      }
      final total = resp.contentLength ?? info.sizeBytes;
      var got = 0;
      final sink = part.openWrite();
      try {
        await for (final chunk in resp.stream) {
          sink.add(chunk);
          got += chunk.length;
          if (total > 0) onProgress?.call((got / total).clamp(0.0, 1.0));
        }
      } finally {
        await sink.close();
      }
      if (info.sizeBytes > 0 && got != info.sizeBytes) {
        throw HttpException(
          'Incomplete download ($got of ${info.sizeBytes} bytes)',
        );
      }
      final probe = await PmtilesArchive.open(part.path);
      await probe.close();
      await _close(info.id);
      await part.rename(dest.path);
      _register(info.id, got, await PmtilesArchive.open(dest.path));
      final rec = await _readRecords();
      final packs = Map<String, dynamic>.from((rec['packs'] as Map?) ?? {});
      packs[info.id] = info.sha256;
      rec['packs'] = packs;
      await _writeRecords(rec);
      revision.value++;
    } finally {
      client.close();
      if (await part.exists()) await part.delete();
    }
  }

  Future<void> delete(String id) async {
    await _close(id);
    final d = await _packsDir();
    final f = File('${d.path}/$id.pmtiles');
    if (await f.exists()) await f.delete();
    revision.value++;
  }

  /// `{z}/{x}/{y}` URL template for pack [id] on the shared tile server.
  String tileUrlTemplate(String id) =>
      LandPackService.instance.tileUrlTemplate('$serverPrefix$id');
}
