import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../config.dart';
import 'land_pack_service.dart';
import 'pack_bounds.dart';
import 'pmtiles_reader.dart';
import 'region_lookup.dart';

/// Vector tile layer name inside every hunting-unit PMTiles pack (matches
/// `LAYER = "hunting_units"` in `tools/build_hunting_units.py`).
const String kHuntingUnitSourceLayer = 'hunting_units';

/// One downloadable hunting-unit pack listed in `hunting-units-index.json`.
class HuntingUnitPackInfo {
  final String id;
  final String region;
  final String name;
  final String file;
  final String url;
  final int sizeBytes;
  final String sha256;

  /// Geographic bounding box as `[west, south, east, north]`.
  final List<double> bounds;
  final int units;
  final String source;
  final String license;
  final String notice;

  const HuntingUnitPackInfo({
    required this.id,
    required this.region,
    required this.name,
    required this.file,
    this.url = '',
    this.sizeBytes = 0,
    this.sha256 = '',
    this.bounds = const [],
    this.units = 0,
    this.source = '',
    this.license = '',
    this.notice = '',
  });

  factory HuntingUnitPackInfo.fromJson(Map<String, dynamic> j) {
    final id = ((j['id'] as String?) ?? '').toLowerCase();
    final rawBounds = j['bounds'];
    final bounds = rawBounds is List && rawBounds.length == 4
        ? rawBounds.map((e) => (e as num).toDouble()).toList(growable: false)
        : const <double>[];
    return HuntingUnitPackInfo(
      id: id,
      region: ((j['region'] as String?) ?? id).toLowerCase(),
      name: (j['name'] as String?) ?? id,
      file: (j['file'] as String?) ?? '$id.pmtiles',
      url: (j['url'] as String?) ?? '',
      sizeBytes: ((j['size'] ?? j['size_bytes']) as num?)?.toInt() ?? 0,
      sha256: (j['sha256'] as String?) ?? '',
      bounds: bounds,
      units: (j['units'] as num?)?.toInt() ?? 0,
      source: (j['source'] as String?) ?? '',
      license: (j['license'] as String?) ?? '',
      notice: (j['notice'] as String?) ?? '',
    );
  }

  /// Download URL, resolving a relative [file] against [indexUrl].
  Uri downloadUri(String indexUrl) =>
      url.isNotEmpty ? Uri.parse(url) : Uri.parse(indexUrl).resolve(file);

  /// True when [lat]/[lon] falls inside this pack's `[west, south, east, north]`
  /// bounding box.
  /// Handles bounding boxes that cross the antimeridian.
  bool containsPoint(double lat, double lon) =>
      PackBounds.packBoundsContainPoint(bounds, lat, lon);

  /// True when this pack's `[west, south, east, north]` box overlaps
  /// `[south, west, north, east]`.
  bool intersectsBounds(double south, double west, double north, double east) =>
      PackBounds.packBoundsIntersectArea(bounds, south, west, north, east);
}

/// The hosted hunting-unit index built by `tools/build_hunting_units.py`.
class HuntingUnitIndex {
  final int version;
  final String generated;
  final String releaseTag;
  final int minZoom;
  final int maxZoom;
  final String sourceLayer;
  final List<HuntingUnitPackInfo> packs;

  const HuntingUnitIndex({
    this.version = 1,
    this.generated = '',
    this.releaseTag = '',
    this.minZoom = 4,
    this.maxZoom = 12,
    this.sourceLayer = kHuntingUnitSourceLayer,
    this.packs = const [],
  });

  factory HuntingUnitIndex.fromJson(Map<String, dynamic> j) {
    final parsed = <HuntingUnitPackInfo>[];
    final raw = j['packs'];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          final info = HuntingUnitPackInfo.fromJson(
            item.cast<String, dynamic>(),
          );
          if (HuntingUnitPackService.idPattern.hasMatch(info.id)) {
            parsed.add(info);
          }
        }
      }
    }
    return HuntingUnitIndex(
      version: (j['version'] as num?)?.toInt() ?? 1,
      generated: (j['generated'] as String?) ?? '',
      releaseTag: (j['release_tag'] as String?) ?? '',
      minZoom: (j['min_zoom'] as num?)?.toInt() ?? 4,
      maxZoom: (j['max_zoom'] as num?)?.toInt() ?? 12,
      sourceLayer: (j['source_layer'] as String?) ?? kHuntingUnitSourceLayer,
      packs: parsed,
    );
  }

  static HuntingUnitIndex parse(String body) =>
      HuntingUnitIndex.fromJson(jsonDecode(body) as Map<String, dynamic>);

  HuntingUnitPackInfo? packById(String id) {
    for (final p in packs) {
      if (p.id == id) return p;
    }
    return null;
  }

  List<HuntingUnitPackInfo> packsForPoint(double lat, double lon) => [
    for (final p in packs)
      if (p.containsPoint(lat, lon)) p,
  ];

  List<HuntingUnitPackInfo> packsIntersectingBounds(
    double south,
    double west,
    double north,
    double east,
  ) => [
    for (final p in packs)
      if (p.intersectsBounds(south, west, north, east)) p,
  ];

  HuntingUnitPackInfo? firstPackForRegion(String region) {
    final norm = region.toLowerCase();
    for (final p in packs) {
      if (p.region == norm) return p;
    }
    return null;
  }
}

/// An installed hunting-unit pack, opened and ready to serve tiles.
class InstalledHuntingUnitPack {
  final String id;
  final int bytes;
  final PmtilesArchive archive;
  const InstalledHuntingUnitPack(this.id, this.bytes, this.archive);
}

/// Downloads per-region wildlife management unit / hunting zone PMTiles packs
/// from the atlix-land-data GitHub Releases, keeps them on device for offline
/// use, and serves them through [LandPackService]'s shared loopback tile
/// server.
class HuntingUnitPackService {
  HuntingUnitPackService._();
  static final HuntingUnitPackService instance = HuntingUnitPackService._();

  /// Pack ids look like `ca-on`, `ca-ab`, `us-co`, etc.
  static final RegExp idPattern = RegExp(r'^[a-z]{2}-[a-z0-9-]{2,24}$');

  /// Prefix used for hunting-unit packs on the shared loopback tile server.
  static const String serverPrefix = 'hunt-';

  static const Duration _retryAfter = Duration(minutes: 2);
  static const Duration _updateCheckEvery = Duration(days: 7);
  static const int largePackBytes = 15 * 1000 * 1000;

  final ValueNotifier<int> revision = ValueNotifier<int>(0);
  final Map<String, InstalledHuntingUnitPack> _installed = {};
  final Set<String> _inFlight = {};
  final Map<String, DateTime> _lastFailure = {};
  HuntingUnitIndex? _index;
  DateTime? _indexFailedAt;
  bool _loaded = false;
  Directory? _dir;
  bool offlineNoticeShown = false;

  String get indexUrl => AppConfig.huntingUnitIndexUrl.trim();
  bool get isConfigured => indexUrl.isNotEmpty;

  List<InstalledHuntingUnitPack> get installed =>
      _installed.values.toList()..sort((a, b) => a.id.compareTo(b.id));
  bool isInstalled(String id) => _installed.containsKey(id);
  InstalledHuntingUnitPack? pack(String id) => _installed[id];

  /// Last index seen (live or cached), if any.
  HuntingUnitIndex? get cachedIndex => _index;

  Future<Directory> _packsDir() async {
    if (_dir != null) return _dir!;
    final support = await getApplicationSupportDirectory();
    final d = Directory('${support.path}/hunting_unit_packs');
    if (!await d.exists()) await d.create(recursive: true);
    return _dir = d;
  }

  File _indexCache(Directory d) => File('${d.path}/hunting-units-index.json');
  File _recordsFile(Directory d) => File('${d.path}/hunting_unit_packs.json');

  Future<void> loadInstalled() async {
    if (_loaded) return;
    _loaded = true;
    final d = await _packsDir();
    final cached = _indexCache(d);
    if (await cached.exists()) {
      try {
        _index = HuntingUnitIndex.parse(await cached.readAsString());
      } catch (_) {}
    }
    await for (final ent in d.list()) {
      if (ent is! File || !ent.path.endsWith('.pmtiles')) continue;
      final name = ent.uri.pathSegments.last;
      final id = name.substring(0, name.length - '.pmtiles'.length);
      if (!idPattern.hasMatch(id)) continue;
      try {
        final archive = await PmtilesArchive.open(ent.path);
        _register(id, await ent.length(), archive);
      } catch (e) {
        debugPrint('[HuntingUnitPacks] skipping unreadable pack $id: $e');
      }
    }
    revision.value++;
  }

  void _register(String id, int bytes, PmtilesArchive archive) {
    _installed[id] = InstalledHuntingUnitPack(id, bytes, archive);
    LandPackService.instance.externalArchives['$serverPrefix$id'] = archive;
  }

  Future<void> _close(String id) async {
    LandPackService.instance.externalArchives.remove('$serverPrefix$id');
    final old = _installed.remove(id);
    if (old != null) await old.archive.close();
  }

  Future<HuntingUnitIndex?> fetchIndex({bool remoteOnly = false}) async {
    if (!isConfigured) return null;
    if (!remoteOnly && _index != null) return _index;
    if (_indexFailedAt != null &&
        DateTime.now().difference(_indexFailedAt!) < _retryAfter) {
      return _index;
    }
    String? body;
    try {
      final resp = await http
          .get(Uri.parse(indexUrl))
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        body = resp.body;
        _indexFailedAt = null;
        final d = await _packsDir();
        await _indexCache(d).writeAsString(body);
      }
    } catch (e) {
      _indexFailedAt = DateTime.now();
      debugPrint('[HuntingUnitPacks] index fetch failed: $e');
    }
    if (body == null && !remoteOnly) {
      final f = _indexCache(await _packsDir());
      if (await f.exists()) body = await f.readAsString();
    }
    if (body == null) return _index;
    try {
      return _index = HuntingUnitIndex.parse(body);
    } catch (e) {
      debugPrint('[HuntingUnitPacks] bad index: $e');
      return _index;
    }
  }

  Future<HuntingUnitIndex?> index() => fetchIndex();

  Future<({LandEnsureResult result, List<InstalledHuntingUnitPack> packs})>
  ensurePacksForPoint(
    double lat,
    double lon, {
    List<double>? viewBounds,
    bool allowLarge = true,
  }) async {
    await loadInstalled();
    if (!isConfigured) {
      return (
        result: LandEnsureResult.noCoverage,
        packs: const <InstalledHuntingUnitPack>[],
      );
    }
    final idx = await index();
    if (idx == null) {
      final local = _installedPacksForPoint(lat, lon);
      return (
        result: local.isNotEmpty
            ? LandEnsureResult.present
            : LandEnsureResult.offline,
        packs: local,
      );
    }
    final useView = viewBounds != null && viewBounds.length == 4;
    var matching = useView
        ? idx.packsIntersectingBounds(
            viewBounds[0],
            viewBounds[1],
            viewBounds[2],
            viewBounds[3],
          )
        : idx.packsForPoint(lat, lon);
    matching = await _narrowToNearbyRegions(
      matching,
      useView
          ? PackRegionFilter.sampleArea(
              viewBounds[0],
              viewBounds[1],
              viewBounds[2],
              viewBounds[3],
            )
          : [(lat, lon)],
      area: useView ? viewBounds : null,
    );
    if (matching.isEmpty) {
      return (
        result: LandEnsureResult.noCoverage,
        packs: const <InstalledHuntingUnitPack>[],
      );
    }
    return _ensurePackList(matching, allowLarge: allowLarge);
  }

  Future<({LandEnsureResult result, List<InstalledHuntingUnitPack> packs})>
  ensurePacksForBounds(List<double> bounds, {bool allowLarge = true}) async {
    await loadInstalled();
    if (!isConfigured || bounds.length != 4) {
      return (
        result: LandEnsureResult.noCoverage,
        packs: const <InstalledHuntingUnitPack>[],
      );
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
    var matching = idx.packsIntersectingBounds(
      bounds[0],
      bounds[1],
      bounds[2],
      bounds[3],
    );
    matching = await _narrowToNearbyRegions(
      matching,
      PackRegionFilter.sampleArea(bounds[0], bounds[1], bounds[2], bounds[3]),
      area: bounds,
    );
    if (matching.isEmpty) {
      return (
        result: LandEnsureResult.noCoverage,
        packs: const <InstalledHuntingUnitPack>[],
      );
    }
    return _ensurePackList(matching, allowLarge: allowLarge);
  }

  Future<({LandEnsureResult result, List<InstalledHuntingUnitPack> packs})>
  _ensurePackList(
    List<HuntingUnitPackInfo> matching, {
    required bool allowLarge,
  }) async {
    var overall = LandEnsureResult.present;
    final ready = <InstalledHuntingUnitPack>[];
    for (final info in matching) {
      final r = await ensurePack(info.id, allowLarge: allowLarge);
      final p = _installed[info.id];
      if (p != null) ready.add(p);
      if (r == LandEnsureResult.installed &&
          overall == LandEnsureResult.present) {
        overall = LandEnsureResult.installed;
      } else if (r == LandEnsureResult.offline ||
          r == LandEnsureResult.failed) {
        overall = r;
      }
    }
    return (result: overall, packs: ready);
  }

  List<InstalledHuntingUnitPack> _installedPacksForPoint(
    double lat,
    double lon,
  ) => [
    for (final p in _installed.values)
      if (_headerContains(p.archive.header.bounds, lat, lon)) p,
  ];

  List<InstalledHuntingUnitPack> _installedPacksForBounds(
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
      PackBounds.packBoundsContainPoint(b, lat, lon);

  static bool _headerIntersects(
    List<double> b,
    double south,
    double west,
    double north,
    double east,
  ) => PackBounds.packBoundsIntersectArea(b, south, west, north, east);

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
      debugPrint('[HuntingUnitPacks] download of $id failed: $e');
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
  /// Drops bounding-box matches whose own region is far from every sampled
  /// point (see [PackRegionFilter]).
  Future<List<HuntingUnitPackInfo>> _narrowToNearbyRegions(
    List<HuntingUnitPackInfo> matching,
    List<(double, double)> samples, {
    List<double>? area,
  }) async {
    if (matching.length <= 1) return matching;
    await RegionLookup.init();
    final keep = PackRegionFilter.filter(
      [for (final p in matching) p.id],
      samples,
      area: area,
    ).toSet();
    return [
      for (final p in matching)
        if (keep.contains(p.id)) p,
    ];
  }

  Future<void> prefetch(List<(double, double)> points) async {
    if (!isConfigured) return;
    try {
      final idx = await index();
      if (idx == null) return;
      final ids = <String>{};
      for (final (lat, lon) in points) {
        final m = await _narrowToNearbyRegions(idx.packsForPoint(lat, lon), [
          (lat, lon),
        ]);
        for (final p in m) {
          ids.add(p.id);
        }
      }
      for (final id in ids) {
        await ensurePack(id, allowLarge: false);
      }
      await checkForUpdates();
    } catch (e) {
      debugPrint('[HuntingUnitPacks] prefetch failed: $e');
    }
  }

  /// Downloads every hunting-unit pack overlapping `[south, west, north, east]`
  /// when the user saves an offline map region.
  Future<void> prefetchBounds(List<double> bounds) async {
    if (!isConfigured || bounds.length != 4) return;
    try {
      await ensurePacksForBounds(bounds, allowLarge: true);
    } catch (e) {
      debugPrint('[HuntingUnitPacks] prefetchBounds failed: $e');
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

  Future<void> checkForUpdates() async {
    if (!isConfigured) return;
    final rec = await _readRecords();
    final last = DateTime.tryParse((rec['lastCheck'] as String?) ?? '');
    if (last != null && DateTime.now().difference(last) < _updateCheckEvery) {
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
      debugPrint('[HuntingUnitPacks] updating $id');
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

  @visibleForTesting
  static List<String> packsNeedingUpdate(
    HuntingUnitIndex idx,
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

  Future<void> download(
    HuntingUnitPackInfo info, {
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
