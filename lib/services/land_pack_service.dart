import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../config.dart';
import 'pmtiles_reader.dart';
import 'region_lookup.dart';

/// One downloadable public-land region (e.g. `us-CO`, `ca-NS`, or a band of
/// a split province such as `ca-ON2`), as listed in the pack manifest
/// (`index.json`) built by `tools/build_land_tiles.py`.
class LandPackRegion {
  final String id;
  final String name;
  final String country;

  /// Province/state code this pack belongs to (Canadian manifests; split
  /// provinces share one code across several packs).
  final String province;

  /// For split provinces, the [west, south, east, north] box this pack
  /// serves. Null when the pack covers the whole province.
  final List<double>? cover;
  final String file;
  final int bytes;
  final String sha256;
  final int minZoom;
  final int maxZoom;

  /// [west, south, east, north]
  final List<double> bounds;

  const LandPackRegion({
    required this.id,
    required this.name,
    required this.country,
    this.province = '',
    this.cover,
    required this.file,
    required this.bytes,
    this.sha256 = '',
    required this.minZoom,
    required this.maxZoom,
    required this.bounds,
  });

  factory LandPackRegion.fromJson(Map<String, dynamic> j) => LandPackRegion(
    id: j['id'] as String,
    name: j['name'] as String,
    country: (j['country'] as String?) ?? '',
    province: (j['province'] as String?) ?? '',
    cover: (j['cover'] as List?)?.map((e) => (e as num).toDouble()).toList(),
    file: j['file'] as String,
    bytes: (j['bytes'] as num?)?.toInt() ?? 0,
    sha256: (j['sha256'] as String?) ?? '',
    minZoom: (j['minzoom'] as num?)?.toInt() ?? 0,
    maxZoom: (j['maxzoom'] as num?)?.toInt() ?? 14,
    bounds: ((j['bounds'] as List?) ?? const [-180, -85, 180, 85])
        .map((e) => (e as num).toDouble())
        .toList(),
  );
}

/// Outcome of a silent background fetch.
enum LandEnsureResult {
  present,
  installed,
  noCoverage,
  deferred,
  offline,
  failed,
}

/// An installed pack, opened and ready to serve tiles.
class InstalledLandPack {
  final String id;
  final String name;
  final int bytes;
  final PmtilesArchive archive;
  const InstalledLandPack(this.id, this.name, this.bytes, this.archive);
}

/// Downloads per-region public-land tile packs (PMTiles) on demand, keeps
/// them on device for offline use, and serves them to Mapbox through a
/// loopback-only HTTP tile server (Mapbox cannot read PMTiles/MBTiles
/// directly, but accepts any `{z}/{x}/{y}` URL template).
class LandPackService {
  LandPackService._();
  static final LandPackService instance = LandPackService._();

  /// Preferred loopback port; a stable port keeps Mapbox's tile cache keys
  /// stable across launches. Falls back to any free port.
  static const int preferredPort = 47823;
  static final RegExp _idPattern = RegExp(r'^[a-z]{2}-[A-Za-z0-9]{2,4}$');

  /// Bumps whenever packs are installed or removed.
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  final Map<String, InstalledLandPack> _installed = {};

  /// Extra archives served by the loopback server, keyed by the first URL
  /// path segment (setback packs register as `setback-ca-ns`, ...).
  final Map<String, PmtilesArchive> externalArchives = {};
  final Set<String> _inFlight = {};
  final Map<String, DateTime> _lastFailure = {};
  List<LandPackRegion>? _regions;
  DateTime? _regionsFailedAt;
  static const Duration _retryAfter = Duration(minutes: 2);

  /// Canadian province/territory codes from [RegionLookup]; their packs are
  /// `ca-XX` (or `ca-XX1`, `ca-XX2`, ... when a province is split).
  static const Set<String> _caCodes = {
    'AB',
    'BC',
    'MB',
    'NB',
    'NL',
    'NS',
    'NT',
    'NU',
    'ON',
    'PE',
    'QC',
    'SK',
    'YT',
  };
  bool _loaded = false;
  HttpServer? _server;
  Directory? _dir;

  String get baseUrl {
    final b = AppConfig.landPacksBaseUrl.trim();
    return b.endsWith('/') ? b.substring(0, b.length - 1) : b;
  }

  bool get isConfigured => baseUrl.isNotEmpty;
  int? get port => _server?.port;
  List<InstalledLandPack> get installed =>
      _installed.values.toList()..sort((a, b) => a.name.compareTo(b.name));

  /// Ids of installed land packs that the manifest no longer lists because
  /// their province was split into several packs, e.g. the old `ca-QC`
  /// replaced by `ca-QC1`, `ca-QC2` and `ca-QC3`. Such a pack is superseded
  /// only once every replacement pack is installed, so a phone that is
  /// offline (or has not downloaded the new packs yet) keeps drawing the old
  /// file and does not lose coverage. Once superseded, drawing it as well
  /// would paint the protected areas twice.
  static Set<String> supersededPackIds(
    Iterable<String> installedIds,
    Iterable<String> manifestIds,
  ) {
    final installed = installedIds.toSet();
    final listed = manifestIds.toSet();
    if (listed.isEmpty) return const {};
    final out = <String>{};
    for (final id in installed) {
      if (listed.contains(id)) continue;
      final replacements = [
        for (final m in listed)
          if (m.length > id.length &&
              m.startsWith(id) &&
              int.tryParse(m.substring(id.length)) != null)
            m,
      ];
      if (replacements.isNotEmpty && replacements.every(installed.contains)) {
        out.add(id);
      }
    }
    return out;
  }

  /// Installed packs to draw on the map (see [supersededPackIds]).
  Future<List<InstalledLandPack>> installedForDisplay() async {
    await loadInstalled();
    final regions = await _regionList();
    final skip = supersededPackIds(_installed.keys, [
      for (final r in regions) r.id,
    ]);
    return [
      for (final p in installed)
        if (!skip.contains(p.id)) p,
    ];
  }

  Future<Directory> _packsDir() async {
    if (_dir != null) return _dir!;
    final support = await getApplicationSupportDirectory();
    final d = Directory('${support.path}/land_packs');
    if (!await d.exists()) await d.create(recursive: true);
    return _dir = d;
  }

  File _manifestCache(Directory d) => File('${d.path}/index.json');

  /// Opens every downloaded pack. Safe to call repeatedly.
  Future<void> loadInstalled() async {
    if (_loaded) return;
    final d = await _packsDir();
    final names = await _cachedNames(d);
    await for (final f in d.list()) {
      if (f is! File || !f.path.endsWith('.pmtiles')) continue;
      final id = f.uri.pathSegments.last.replaceAll('.pmtiles', '');
      if (!_idPattern.hasMatch(id) || _installed.containsKey(id)) continue;
      try {
        final archive = await PmtilesArchive.open(f.path);
        _installed[id] = InstalledLandPack(
          id,
          names[id] ?? id,
          await f.length(),
          archive,
        );
      } catch (e) {
        debugPrint('[LandPacks] skipping unreadable pack $id: $e');
      }
    }
    _loaded = true;
  }

  Future<Map<String, String>> _cachedNames(Directory d) async {
    try {
      final j = jsonDecode(await _manifestCache(d).readAsString());
      return {
        for (final r in (j['regions'] as List))
          r['id'] as String: r['name'] as String,
      };
    } catch (_) {
      return {};
    }
  }

  /// Fetches the region list from [baseUrl]; falls back to the last cached
  /// copy when offline.
  Future<List<LandPackRegion>> fetchRegions({bool remoteOnly = false}) async {
    final d = await _packsDir();
    String? body;
    if (isConfigured) {
      try {
        // http.get follows redirects (GitHub Releases -> CDN).
        final r = await http
            .get(Uri.parse('$baseUrl/index.json'))
            .timeout(const Duration(seconds: 15));
        if (r.statusCode == 200) {
          body = r.body;
          await _manifestCache(d).writeAsString(body);
        }
      } catch (e) {
        debugPrint('[LandPacks] manifest fetch failed: $e');
      }
    }
    if (body == null && remoteOnly) return const [];
    body ??= await _manifestCache(d).exists()
        ? await _manifestCache(d).readAsString()
        : null;
    if (body == null) return const [];
    final j = jsonDecode(body) as Map<String, dynamic>;
    return (j['regions'] as List)
        .map((e) => LandPackRegion.fromJson(e as Map<String, dynamic>))
        .where((r) => _idPattern.hasMatch(r.id))
        .toList();
  }

  /// Packs bigger than this are only fetched in the background on Wi-Fi
  /// (or when the overlay is on in that area).
  static const int largePackBytes = 15 * 1000 * 1000;
  static const Duration _updateCheckEvery = Duration(days: 7);

  /// Whether the one-per-session offline notice has been shown.
  bool offlineNoticeShown = false;

  /// Pack id (e.g. `us-CO`, `ca-BC`) covering [lat]/[lon], or null if the
  /// point is outside the US and Canada.
  Future<String?> packIdFor(double lat, double lon) async {
    await RegionLookup.init();
    final code = RegionLookup.lookup(lat, lon);
    if (code == null) return null;
    if (!_caCodes.contains(code)) return 'us-$code';
    // Split provinces need the manifest to pick the band; fall back to
    // installed packs, then to the plain id, when it is unavailable.
    var regions = await _regionList();
    if (regions.isEmpty) {
      regions = [
        for (final p in _installed.values)
          LandPackRegion(
            id: p.id,
            name: p.name,
            country: 'CA',
            province: p.id.length > 5 ? p.id.substring(3, 5) : '',
            cover: p.archive.header.bounds,
            file: '${p.id}.pmtiles',
            bytes: p.bytes,
            minZoom: p.archive.header.minZoom,
            maxZoom: p.archive.header.maxZoom,
            bounds: p.archive.header.bounds,
          ),
      ];
    }
    return resolveCaPackId(code, lon, regions);
  }

  /// Picks the Canadian pack for province [code] at longitude [lon]. Split
  /// provinces are west-to-east bands, each with a `cover` box.
  @visibleForTesting
  static String resolveCaPackId(
    String code,
    double lon,
    List<LandPackRegion> regions,
  ) {
    final plain = 'ca-$code';
    final parts = regions
        .where(
          (r) =>
              r.id == plain ||
              (r.id.startsWith(plain) &&
                  (r.province == code || r.province.isEmpty)),
        )
        .toList();
    if (parts.isEmpty) return plain;
    if (parts.length == 1) return parts.first.id;
    for (final r in parts) {
      final c = r.cover;
      if (c != null && c.length == 4 && lon >= c[0] && lon < c[2]) return r.id;
    }
    return parts.first.id;
  }

  bool isInstalled(String id) => _installed.containsKey(id);

  /// Silently makes sure the pack covering [lat]/[lon] is on the device.
  /// Never throws; failures are logged in debug and retried after
  /// [_retryAfter].
  Future<({LandEnsureResult result, InstalledLandPack? pack})> ensurePackFor(
    double lat,
    double lon, {
    bool allowLarge = true,
  }) async {
    final id = await packIdFor(lat, lon);
    if (id == null) return (result: LandEnsureResult.noCoverage, pack: null);
    final r = await ensurePack(id, allowLarge: allowLarge);
    return (result: r, pack: _installed[id]);
  }

  Future<LandEnsureResult> ensurePack(
    String id, {
    bool allowLarge = true,
    bool force = false,
  }) async {
    if (!isConfigured) return LandEnsureResult.noCoverage;
    await loadInstalled();
    if (!force && _installed.containsKey(id)) return LandEnsureResult.present;
    if (_inFlight.contains(id)) return LandEnsureResult.deferred;
    final failedAt = _lastFailure[id];
    if (failedAt != null && DateTime.now().difference(failedAt) < _retryAfter) {
      return LandEnsureResult.offline;
    }
    _inFlight.add(id);
    try {
      final regions = await _regionList();
      if (regions.isEmpty) {
        _lastFailure[id] = DateTime.now();
        return LandEnsureResult.offline; // manifest unreachable
      }
      LandPackRegion? region;
      for (final r in regions) {
        if (r.id == id) region = r;
      }
      if (region == null) return LandEnsureResult.noCoverage;
      if (!allowLarge && region.bytes > largePackBytes && !await onWifi()) {
        debugPrint('[LandPacks] $id deferred to Wi-Fi (${region.bytes} B)');
        return LandEnsureResult.deferred;
      }
      await download(region);
      _lastFailure.remove(id);
      debugPrint('[LandPacks] installed $id');
      return LandEnsureResult.installed;
    } catch (e) {
      _lastFailure[id] = DateTime.now();
      debugPrint('[LandPacks] background download of $id failed: $e');
      return (e is SocketException ||
              e is TimeoutException ||
              e is http.ClientException)
          ? LandEnsureResult.offline
          : LandEnsureResult.failed;
    } finally {
      _inFlight.remove(id);
    }
  }

  /// Background prefetch for the given points (GPS position, map centre).
  /// Large packs wait for Wi-Fi. Also runs the weekly update check.
  Future<void> prefetch(List<(double, double)> points) async {
    if (!isConfigured) return;
    try {
      final ids = <String>{};
      for (final (lat, lon) in points) {
        final id = await packIdFor(lat, lon);
        if (id != null) ids.add(id);
      }
      for (final id in ids) {
        await ensurePack(id, allowLarge: false);
      }
      await checkForUpdates();
    } catch (e) {
      debugPrint('[LandPacks] prefetch failed: $e');
    }
  }

  /// Fetches every pack intersecting [south, west, north, east] (used when
  /// the user saves an offline map region). Samples a 5x5 grid of points.
  Future<void> prefetchBounds(List<double> bounds) async {
    if (!isConfigured || bounds.length != 4) return;
    final pts = <(double, double)>[];
    for (var i = 0; i <= 4; i++) {
      for (var j = 0; j <= 4; j++) {
        pts.add((
          bounds[0] + (bounds[2] - bounds[0]) * i / 4,
          bounds[1] + (bounds[3] - bounds[1]) * j / 4,
        ));
      }
    }
    final ids = <String>{};
    for (final (lat, lon) in pts) {
      final id = await packIdFor(lat, lon);
      if (id != null) ids.add(id);
    }
    for (final id in ids) {
      await ensurePack(id);
    }
  }

  /// Heuristic Wi-Fi check without a plugin: on iOS the Wi-Fi interface is
  /// `en0`; cellular is `pdp_ip*`.
  Future<bool> onWifi() async {
    try {
      final ifs = await NetworkInterface.list(type: InternetAddressType.IPv4);
      return ifs.any(
        (i) =>
            i.name == 'en0' &&
            i.addresses.any((a) => !a.address.startsWith('169.254.')),
      );
    } catch (_) {
      return false;
    }
  }

  Future<List<LandPackRegion>> _regionList() async {
    if (_regions != null && _regions!.isNotEmpty) return _regions!;
    final f = _regionsFailedAt;
    if (f != null && DateTime.now().difference(f) < _retryAfter) {
      return const [];
    }
    // Prefer the live manifest; fall back to the cached copy when offline.
    final r = await fetchRegions();
    if (r.isEmpty) {
      _regionsFailedAt = DateTime.now();
    } else {
      _regions = r;
    }
    return r;
  }

  // ── Install records + weekly update check ─────────────────────────

  File _recordsFile(Directory d) => File('${d.path}/installed.json');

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

  /// At most once a week (and only when online), re-downloads installed
  /// packs whose sha256 in `index.json` changed. Packs are otherwise kept
  /// for good.
  Future<void> checkForUpdates() async {
    if (!isConfigured) return;
    final rec = await _readRecords();
    final last = DateTime.tryParse(rec['lastCheck'] as String? ?? '');
    if (last != null && DateTime.now().difference(last) < _updateCheckEvery) {
      return;
    }
    await loadInstalled();
    final fresh = await fetchRegions(remoteOnly: true);
    if (fresh.isEmpty) return; // offline: try again next time
    _regions = fresh;
    final packs = Map<String, dynamic>.from((rec['packs'] as Map?) ?? const {});
    for (final r in fresh) {
      if (!_installed.containsKey(r.id)) continue;
      final have = packs[r.id] as String?;
      if (have == null) {
        packs[r.id] = r.sha256; // installed before records existed
      } else if (r.sha256.isNotEmpty && have != r.sha256) {
        debugPrint('[LandPacks] updating ${r.id}');
        await ensurePack(r.id, allowLarge: false, force: true);
      }
    }
    final now = await _readRecords(); // download() may have added entries
    final merged = {
      ...packs,
      ...Map<String, dynamic>.from(now['packs'] as Map),
    };
    await _writeRecords({
      'lastCheck': DateTime.now().toIso8601String(),
      'packs': merged,
    });
  }

  /// Downloads [region] to the device. [onProgress] gets 0..1.
  Future<void> download(
    LandPackRegion region, {
    void Function(double progress)? onProgress,
  }) async {
    if (!isConfigured) throw StateError('LAND_PACKS_BASE_URL is not set');
    final d = await _packsDir();
    final dest = File('${d.path}/${region.id}.pmtiles');
    final part = File('${dest.path}.part');
    final client = http.Client();
    try {
      // GitHub Release asset URLs 302-redirect to a CDN; follow them.
      final req = http.Request('GET', Uri.parse('$baseUrl/${region.file}'))
        ..followRedirects = true
        ..maxRedirects = 10;
      final resp = await client.send(req).timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200) {
        throw HttpException('HTTP ${resp.statusCode} for ${region.file}');
      }
      final total = resp.contentLength ?? region.bytes;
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
      if (region.bytes > 0 && got != region.bytes) {
        throw HttpException(
          'Incomplete download ($got of ${region.bytes} bytes)',
        );
      }
      // Validate before swapping in.
      final probe = await PmtilesArchive.open(part.path);
      await probe.close();
      await _closePack(region.id);
      await part.rename(dest.path);
      _installed[region.id] = InstalledLandPack(
        region.id,
        region.name,
        got,
        await PmtilesArchive.open(dest.path),
      );
      final rec = await _readRecords();
      final packs = Map<String, dynamic>.from((rec['packs'] as Map?) ?? {});
      packs[region.id] = region.sha256;
      rec['packs'] = packs;
      await _writeRecords(rec);
      revision.value++;
    } finally {
      client.close();
      if (await part.exists()) await part.delete();
    }
  }

  Future<void> _closePack(String id) async {
    final old = _installed.remove(id);
    if (old != null) await old.archive.close();
  }

  Future<void> delete(String id) async {
    await _closePack(id);
    final d = await _packsDir();
    final f = File('${d.path}/$id.pmtiles');
    if (await f.exists()) await f.delete();
    revision.value++;
  }

  // ── Loopback tile server ─────────────────────────────────────────

  /// Starts (or revives) the loopback tile server. Returns false on failure.
  Future<bool> ensureServer() async {
    if (_server != null && await _healthy()) return true;
    await _server?.close(force: true);
    _server = null;
    for (final p in [preferredPort, 0]) {
      try {
        final s = await HttpServer.bind(InternetAddress.loopbackIPv4, p);
        s.listen(
          _handle,
          onError: (Object e) {
            debugPrint('[LandPacks] server error: $e');
          },
        );
        _server = s;
        debugPrint('[LandPacks] tile server on 127.0.0.1:${s.port}');
        return true;
      } catch (e) {
        debugPrint('[LandPacks] bind $p failed: $e');
      }
    }
    return false;
  }

  Future<bool> _healthy() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 1);
    try {
      final req = await client.get('127.0.0.1', _server!.port, '/health');
      final resp = await req.close().timeout(const Duration(seconds: 1));
      await resp.drain<void>();
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// `{z}/{x}/{y}` URL template Mapbox should use for pack [id].
  String tileUrlTemplate(String id) =>
      'http://127.0.0.1:${_server?.port ?? preferredPort}/$id/{z}/{x}/{y}.pbf';

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final seg = req.uri.pathSegments;
      if (seg.length == 1 && seg[0] == 'health') {
        res.statusCode = 200;
        res.write('ok');
        return;
      }
      if (seg.length != 4 || !seg[3].endsWith('.pbf')) {
        res.statusCode = HttpStatus.notFound;
        return;
      }
      final archive = _installed[seg[0]]?.archive ?? externalArchives[seg[0]];
      final z = int.tryParse(seg[1]);
      final x = int.tryParse(seg[2]);
      final y = int.tryParse(seg[3].substring(0, seg[3].length - 4));
      if (archive == null || z == null || x == null || y == null) {
        res.statusCode = HttpStatus.notFound;
        return;
      }
      final n = 1 << z;
      final tile = (x < 0 || y < 0 || x >= n || y >= n)
          ? null
          : await archive.getTile(z, x, y);
      if (tile == null) {
        res.statusCode = HttpStatus.noContent; // empty tile
        return;
      }
      res.statusCode = 200;
      res.headers.contentType = ContentType('application', 'x-protobuf');
      res.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      res.contentLength = tile.length;
      res.add(tile);
    } catch (e) {
      debugPrint('[LandPacks] tile error ${req.uri}: $e');
      res.statusCode = HttpStatus.internalServerError;
    } finally {
      await res.close();
    }
  }
}
