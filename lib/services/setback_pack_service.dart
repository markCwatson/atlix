import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../config.dart';
import 'land_pack_service.dart';
import 'pmtiles_reader.dart';
import 'region_lookup.dart';
import 'setback_rules.dart';

/// One downloadable setback pack listed in `setback-manifest.json`.
class SetbackPackInfo {
  final String id;
  final String file;

  /// Absolute download URL; empty when the manifest gives only [file]
  /// (then resolved next to the manifest).
  final String url;
  final String sha256;
  final int sizeBytes;

  const SetbackPackInfo({
    required this.id,
    required this.file,
    this.url = '',
    this.sha256 = '',
    this.sizeBytes = 0,
  });

  factory SetbackPackInfo.fromJson(String id, Map<String, dynamic> j) =>
      SetbackPackInfo(
        id: id,
        file: (j['file'] as String?) ?? '$id.pmtiles',
        url: (j['url'] as String?) ?? '',
        sha256: (j['sha256'] as String?) ?? '',
        sizeBytes: (j['size_bytes'] as num?)?.toInt() ?? 0,
      );

  /// Download URL, resolving a relative [file] against [manifestUrl].
  Uri downloadUri(String manifestUrl) =>
      url.isNotEmpty ? Uri.parse(url) : Uri.parse(manifestUrl).resolve(file);
}

/// The hosted setback manifest built by the monthly Overture pipeline:
///
/// ```json
/// {
///   "data_vintage": "2026-11-18",
///   "overture_release": "2026-11-18.0",
///   "attribution": "© OpenStreetMap contributors, Overture Maps Foundation",
///   "bands_m": [50, 75, 100, 150, 183, 300, 402, 500],
///   "packs": {"ca-ns": {"file": "ca-ns.pmtiles", "url": "...",
///             "sha256": "...", "size_bytes": 12345}}
/// }
/// ```
class SetbackManifest {
  static const String defaultAttribution =
      '© OpenStreetMap contributors, Overture Maps Foundation';

  final String dataVintage;
  final String overtureRelease;
  final String attribution;
  final List<int> bandsM;
  final Map<String, SetbackPackInfo> packs;

  const SetbackManifest({
    required this.dataVintage,
    this.overtureRelease = '',
    this.attribution = defaultAttribution,
    this.bandsM = kSetbackBandsM,
    this.packs = const {},
  });

  factory SetbackManifest.fromJson(Map<String, dynamic> j) {
    final packs = <String, SetbackPackInfo>{};
    final raw = j['packs'];
    if (raw is Map) {
      raw.forEach((k, v) {
        final id = (k as String).toLowerCase();
        if (v is Map && SetbackPackService.idPattern.hasMatch(id)) {
          packs[id] = SetbackPackInfo.fromJson(id, v.cast<String, dynamic>());
        }
      });
    }
    final attribution = (j['attribution'] as String?)?.trim() ?? '';
    final bands = (j['bands_m'] as List?)
        ?.map((e) => (e as num).toInt())
        .toList();
    return SetbackManifest(
      dataVintage: (j['data_vintage'] as String?) ?? '',
      overtureRelease: (j['overture_release'] as String?) ?? '',
      attribution: attribution.isEmpty ? defaultAttribution : attribution,
      bandsM: (bands == null || bands.isEmpty) ? kSetbackBandsM : bands,
      packs: packs,
    );
  }

  static SetbackManifest parse(String body) =>
      SetbackManifest.fromJson(jsonDecode(body) as Map<String, dynamic>);

  /// "Nov 2026" for `data_vintage` "2026-11-18"; null when missing/invalid.
  String? get vintageLabel => formatDataVintage(dataVintage);
}

const List<String> _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// Formats an ISO date (`2026-11-18`, `2026-11`, or `2026-11-18.0`) as
/// "Nov 2026". Returns null when it cannot be parsed.
String? formatDataVintage(String? iso) {
  if (iso == null) return null;
  final m = RegExp(r'^(\d{4})-(\d{2})').firstMatch(iso.trim());
  if (m == null) return null;
  final month = int.parse(m.group(2)!);
  if (month < 1 || month > 12) return null;
  return '${_months[month - 1]} ${m.group(1)}';
}

/// An installed setback pack, opened and ready to serve tiles.
class InstalledSetbackPack {
  final String id;
  final int bytes;
  final PmtilesArchive archive;
  const InstalledSetbackPack(this.id, this.bytes, this.archive);
}

/// Downloads per-state / per-province setback packs (PMTiles) from the
/// atlix-land-data GitHub Releases, keeps them on device for offline use and
/// serves them through [LandPackService]'s loopback tile server (same
/// architecture as the public-land packs).
class SetbackPackService {
  SetbackPackService._();
  static final SetbackPackService instance = SetbackPackService._();

  /// Pack ids look like `ca-ns` or `us-me` (split packs: `ca-on2`).
  static final RegExp idPattern = RegExp(r'^[a-z]{2}-[a-z0-9]{2,4}$');

  /// Prefix used for setback packs on the shared tile server.
  static const String serverPrefix = 'setback-';

  static const Duration _retryAfter = Duration(minutes: 2);
  static const Duration _updateCheckEvery = Duration(days: 7);
  static const int largePackBytes = 15 * 1000 * 1000;

  final ValueNotifier<int> revision = ValueNotifier<int>(0);
  final Map<String, InstalledSetbackPack> _installed = {};
  final Set<String> _inFlight = {};
  final Map<String, DateTime> _lastFailure = {};
  SetbackManifest? _manifest;
  DateTime? _manifestFailedAt;
  bool _loaded = false;
  Directory? _dir;
  bool offlineNoticeShown = false;

  String get manifestUrl => AppConfig.setbackManifestUrl.trim();
  bool get isConfigured => manifestUrl.isNotEmpty;

  /// Legacy Mapbox tileset (NS-only, `zone_type` property) used as a
  /// fallback while no pack is installed for the area.
  String get legacyTilesetId => AppConfig.setbackTilesetId.trim();

  List<InstalledSetbackPack> get installed =>
      _installed.values.toList()..sort((a, b) => a.id.compareTo(b.id));
  bool isInstalled(String id) => _installed.containsKey(id);
  InstalledSetbackPack? pack(String id) => _installed[id];

  /// Last manifest seen (live or cached), if any.
  SetbackManifest? get cachedManifest => _manifest;

  Future<Directory> _packsDir() async {
    if (_dir != null) return _dir!;
    final support = await getApplicationSupportDirectory();
    final d = Directory('${support.path}/setback_packs');
    if (!await d.exists()) await d.create(recursive: true);
    return _dir = d;
  }

  File _manifestCache(Directory d) => File('${d.path}/setback-manifest.json');
  File _recordsFile(Directory d) => File('${d.path}/installed.json');

  /// Setback region id (`ca-ns`, `us-me`) for a point, or null outside the
  /// US and Canada.
  Future<String?> regionIdFor(double lat, double lon) async {
    await RegionLookup.init();
    return setbackRegionIdForCode(RegionLookup.lookup(lat, lon));
  }

  /// Opens every downloaded pack and registers it with the tile server.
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
        debugPrint('[SetbackPacks] skipping unreadable pack $id: $e');
      }
    }
    _loaded = true;
  }

  void _register(String id, int bytes, PmtilesArchive archive) {
    _installed[id] = InstalledSetbackPack(id, bytes, archive);
    LandPackService.instance.externalArchives['$serverPrefix$id'] = archive;
  }

  Future<void> _close(String id) async {
    LandPackService.instance.externalArchives.remove('$serverPrefix$id');
    final old = _installed.remove(id);
    if (old != null) await old.archive.close();
  }

  /// Fetches the manifest (live, else the cached copy). Null when neither
  /// is available.
  Future<SetbackManifest?> fetchManifest({bool remoteOnly = false}) async {
    final d = await _packsDir();
    String? body;
    if (isConfigured) {
      try {
        // http.get follows redirects (GitHub Releases -> CDN).
        final r = await http
            .get(Uri.parse(manifestUrl))
            .timeout(const Duration(seconds: 15));
        if (r.statusCode == 200) {
          SetbackManifest.parse(r.body); // validate before caching
          body = r.body;
          await _manifestCache(d).writeAsString(body);
        }
      } catch (e) {
        debugPrint('[SetbackPacks] manifest fetch failed: $e');
      }
    }
    if (body == null && remoteOnly) return null;
    if (body == null && await _manifestCache(d).exists()) {
      body = await _manifestCache(d).readAsString();
    }
    if (body == null) return null;
    try {
      return _manifest = SetbackManifest.parse(body);
    } catch (e) {
      debugPrint('[SetbackPacks] bad manifest: $e');
      return null;
    }
  }

  /// Manifest for UI use: memoised, retried at most every [_retryAfter].
  Future<SetbackManifest?> manifest() async {
    if (_manifest != null) return _manifest;
    final f = _manifestFailedAt;
    if (f != null && DateTime.now().difference(f) < _retryAfter) return null;
    final m = await fetchManifest();
    if (m == null) _manifestFailedAt = DateTime.now();
    return m;
  }

  /// Silently makes sure the pack covering [lat]/[lon] is on the device.
  Future<({LandEnsureResult result, InstalledSetbackPack? pack, String? id})>
  ensurePackFor(double lat, double lon, {bool allowLarge = true}) async {
    final id = await regionIdFor(lat, lon);
    if (id == null) {
      return (result: LandEnsureResult.noCoverage, pack: null, id: null);
    }
    final r = await ensurePack(id, allowLarge: allowLarge);
    return (result: r, pack: _installed[id], id: id);
  }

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
      final m = await manifest();
      if (m == null) {
        _lastFailure[id] = DateTime.now();
        return LandEnsureResult.offline;
      }
      final info = m.packs[id];
      if (info == null) return LandEnsureResult.noCoverage; // not published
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
      debugPrint('[SetbackPacks] download of $id failed: $e');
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
  /// Also runs the weekly update check.
  Future<void> prefetch(List<(double, double)> points) async {
    if (!isConfigured) return;
    try {
      final ids = <String>{};
      for (final (lat, lon) in points) {
        final id = await regionIdFor(lat, lon);
        if (id != null) ids.add(id);
      }
      for (final id in ids) {
        await ensurePack(id, allowLarge: false);
      }
      await checkForUpdates();
    } catch (e) {
      debugPrint('[SetbackPacks] prefetch failed: $e');
    }
  }

  /// Fetches every pack intersecting [south, west, north, east] (offline
  /// map downloads). Samples a 5x5 grid.
  Future<void> prefetchBounds(List<double> bounds) async {
    if (!isConfigured || bounds.length != 4) return;
    final ids = <String>{};
    for (var i = 0; i <= 4; i++) {
      for (var j = 0; j <= 4; j++) {
        final id = await regionIdFor(
          bounds[0] + (bounds[2] - bounds[0]) * i / 4,
          bounds[1] + (bounds[3] - bounds[1]) * j / 4,
        );
        if (id != null) ids.add(id);
      }
    }
    for (final id in ids) {
      await ensurePack(id);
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

  Future<void> _writeRecords(Map<String, dynamic> r) async {
    final d = await _packsDir();
    await _recordsFile(d).writeAsString(jsonEncode(r));
  }

  /// At most weekly (online only): refreshes the manifest (so the vintage
  /// date updates) and re-downloads installed packs whose sha256 changed.
  Future<void> checkForUpdates({bool force = false}) async {
    if (!isConfigured) return;
    final rec = await _readRecords();
    final last = DateTime.tryParse(rec['lastCheck'] as String? ?? '');
    if (!force &&
        last != null &&
        DateTime.now().difference(last) < _updateCheckEvery) {
      return;
    }
    await loadInstalled();
    final fresh = await fetchManifest(remoteOnly: true);
    if (fresh == null) return;
    final packs = Map<String, dynamic>.from((rec['packs'] as Map?) ?? const {});
    for (final id in packsNeedingUpdate(
      fresh,
      packs,
      _installed.keys.toList(),
    )) {
      debugPrint('[SetbackPacks] updating $id');
      await ensurePack(id, allowLarge: false, force: true);
    }
    for (final id in _installed.keys) {
      packs.putIfAbsent(id, () => fresh.packs[id]?.sha256 ?? '');
    }
    final now = await _readRecords();
    await _writeRecords({
      'lastCheck': DateTime.now().toIso8601String(),
      'packs': {...packs, ...Map<String, dynamic>.from(now['packs'] as Map)},
    });
  }

  /// Installed packs whose recorded sha256 differs from [m].
  @visibleForTesting
  static List<String> packsNeedingUpdate(
    SetbackManifest m,
    Map<String, dynamic> recorded,
    Iterable<String> installed,
  ) => [
    for (final id in installed)
      if (m.packs[id] != null &&
          m.packs[id]!.sha256.isNotEmpty &&
          recorded[id] is String &&
          recorded[id] != m.packs[id]!.sha256)
        id,
  ];

  /// Downloads [info] to the device. [onProgress] gets 0..1.
  Future<void> download(
    SetbackPackInfo info, {
    void Function(double progress)? onProgress,
  }) async {
    final d = await _packsDir();
    final dest = File('${d.path}/${info.id}.pmtiles');
    final part = File('${dest.path}.part');
    final client = http.Client();
    try {
      final req = http.Request('GET', info.downloadUri(manifestUrl))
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
