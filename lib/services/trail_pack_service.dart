import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../ballistics/conversions.dart' show haversineMeters;
import '../config.dart';
import '../models/gpx_route.dart';
import '../models/hike_track.dart';
import 'land_pack_service.dart';
import 'pack_bounds.dart';
import 'pmtiles_reader.dart';
import 'region_lookup.dart';

/// Vector tile layer name inside every trail PMTiles pack (matches
/// `LAYER = "trails"` in `tools/build_trail_tiles.py`).
const String kTrailSourceLayer = 'trails';

/// Converts a saved [HikeTrack] into a followable personal trail [GpxRoute]
/// with elevation preserved so route following, off-route alerts, and
/// elevation profile charts work out of the box.
GpxRoute hikeTrackToPersonalTrail(HikeTrack track) => GpxRoute(
  id: 'hike-${track.id}',
  name: track.name,
  importedAt: track.startTime,
  segments: [
    [
      for (final p in track.points)
        GpxPoint(
          lat: p.lat,
          lon: p.lon,
          elevationMeters: p.altitudeMeters,
          time: p.timestamp,
        ),
    ],
  ],
);

/// One named trail entry from a pack's companion `<id>-names.json` file,
/// used for instant 100% offline trail name search inside downloaded areas.
class NamedTrailEntry {
  final String name;
  final String kind; // 'trail' | 'track'
  final String source; // 'osm' | 'usfs' | 'ns'
  final String ref;
  final double lengthMeters;
  final double lat;
  final double lon;
  final String packId;

  const NamedTrailEntry({
    required this.name,
    required this.kind,
    required this.source,
    this.ref = '',
    required this.lengthMeters,
    required this.lat,
    required this.lon,
    required this.packId,
  });

  factory NamedTrailEntry.fromJson(Map<String, dynamic> j, String packId) =>
      NamedTrailEntry(
        name: ((j['n'] as String?) ?? '').trim(),
        kind: (j['t'] as String?) ?? 'trail',
        source: (j['s'] as String?) ?? 'osm',
        ref: ((j['r'] as String?) ?? '').trim(),
        lengthMeters: ((j['m'] as num?) ?? 0).toDouble(),
        lat: ((j['lat'] as num?) ?? 0).toDouble(),
        lon: ((j['lon'] as num?) ?? 0).toDouble(),
        packId: packId,
      );

  String get sourceLabel => switch (source) {
    'usfs' => 'USDA Forest Service',
    'ns' => 'Province of Nova Scotia',
    _ => 'OpenStreetMap',
  };
}

/// One downloadable trail pack listed in `trails-index.json`.
class TrailPackInfo {
  final String id;
  final String region;
  final String name;
  final String file;
  final String namesFile;
  final String url;
  final String namesUrl;
  final int sizeBytes;
  final int namesSizeBytes;
  final String sha256;
  final String namesSha256;

  /// Geographic bounding box as `[west, south, east, north]`.
  final List<double> bounds;
  final int trails;
  final int namedTrails;
  final String source;
  final String license;
  final String notice;

  const TrailPackInfo({
    required this.id,
    required this.region,
    required this.name,
    required this.file,
    this.namesFile = '',
    this.url = '',
    this.namesUrl = '',
    this.sizeBytes = 0,
    this.namesSizeBytes = 0,
    this.sha256 = '',
    this.namesSha256 = '',
    this.bounds = const [],
    this.trails = 0,
    this.namedTrails = 0,
    this.source = '',
    this.license = '',
    this.notice = '',
  });

  factory TrailPackInfo.fromJson(Map<String, dynamic> j) {
    final id = ((j['id'] as String?) ?? '').toLowerCase();
    final rawBounds = j['bounds'];
    final bounds = rawBounds is List && rawBounds.length == 4
        ? rawBounds.map((e) => (e as num).toDouble()).toList(growable: false)
        : const <double>[];
    return TrailPackInfo(
      id: id,
      region: ((j['region'] as String?) ?? id).toLowerCase(),
      name: (j['name'] as String?) ?? id,
      file: (j['file'] as String?) ?? '$id.pmtiles',
      namesFile: (j['names_file'] as String?) ?? '$id-names.json',
      url: (j['url'] as String?) ?? '',
      namesUrl: (j['names_url'] as String?) ?? '',
      sizeBytes: ((j['size'] ?? j['size_bytes']) as num?)?.toInt() ?? 0,
      namesSizeBytes: (j['names_size'] as num?)?.toInt() ?? 0,
      sha256: (j['sha256'] as String?) ?? '',
      namesSha256: (j['names_sha256'] as String?) ?? '',
      bounds: bounds,
      trails: (j['trails'] as num?)?.toInt() ?? 0,
      namedTrails: (j['named_trails'] as num?)?.toInt() ?? 0,
      source: (j['source'] as String?) ?? '',
      license: (j['license'] as String?) ?? '',
      notice: (j['notice'] as String?) ?? '',
    );
  }

  Uri downloadUri(String indexUrl) =>
      url.isNotEmpty ? Uri.parse(url) : Uri.parse(indexUrl).resolve(file);

  Uri namesDownloadUri(String indexUrl) => namesUrl.isNotEmpty
      ? Uri.parse(namesUrl)
      : Uri.parse(indexUrl).resolve(namesFile);

  /// Handles bounding boxes that cross the antimeridian (Alaska).
  bool containsPoint(double lat, double lon) =>
      PackBounds.packBoundsContainPoint(bounds, lat, lon);

  bool intersectsBounds(double south, double west, double north, double east) =>
      PackBounds.packBoundsIntersectArea(bounds, south, west, north, east);
}

/// The hosted trail index built by `tools/build_trail_tiles.py`.
class TrailIndex {
  final int version;
  final String generated;
  final String releaseTag;
  final int minZoom;
  final int maxZoom;
  final String sourceLayer;
  final String attribution;
  final List<TrailPackInfo> packs;

  const TrailIndex({
    this.version = 1,
    this.generated = '',
    this.releaseTag = '',
    this.minZoom = 7,
    this.maxZoom = 14,
    this.sourceLayer = kTrailSourceLayer,
    this.attribution = '© OpenStreetMap contributors',
    this.packs = const [],
  });

  factory TrailIndex.fromJson(Map<String, dynamic> j) {
    final parsed = <TrailPackInfo>[];
    final raw = j['packs'];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          final info = TrailPackInfo.fromJson(item.cast<String, dynamic>());
          if (TrailPackService.idPattern.hasMatch(info.id)) {
            parsed.add(info);
          }
        }
      }
    }
    return TrailIndex(
      version: (j['version'] as num?)?.toInt() ?? 1,
      generated: (j['generated'] as String?) ?? '',
      releaseTag: (j['release_tag'] as String?) ?? '',
      minZoom: (j['min_zoom'] as num?)?.toInt() ?? 7,
      maxZoom: (j['max_zoom'] as num?)?.toInt() ?? 14,
      sourceLayer: (j['source_layer'] as String?) ?? kTrailSourceLayer,
      attribution:
          (j['attribution'] as String?) ?? '© OpenStreetMap contributors',
      packs: parsed,
    );
  }

  static TrailIndex parse(String body) =>
      TrailIndex.fromJson(jsonDecode(body) as Map<String, dynamic>);

  TrailPackInfo? packById(String id) {
    for (final p in packs) {
      if (p.id == id) return p;
    }
    return null;
  }

  List<TrailPackInfo> packsForPoint(double lat, double lon) => [
    for (final p in packs)
      if (p.containsPoint(lat, lon)) p,
  ];

  List<TrailPackInfo> packsIntersectingBounds(
    double south,
    double west,
    double north,
    double east,
  ) => [
    for (final p in packs)
      if (p.intersectsBounds(south, west, north, east)) p,
  ];
}

/// An installed trail pack, opened and ready to serve tiles.
class InstalledTrailPack {
  final String id;
  final int bytes;
  final PmtilesArchive archive;
  const InstalledTrailPack(this.id, this.bytes, this.archive);
}

/// Downloads per-region trail & woods-track PMTiles packs and companion
/// offline named-trail search indexes from the atlix-land-data GitHub
/// Releases, serves tiles through [LandPackService]'s shared loopback tile
/// server, and provides offline trail-name search across downloaded packs.
class TrailPackService {
  TrailPackService._();
  static final TrailPackService instance = TrailPackService._();

  static final RegExp idPattern = RegExp(r'^[a-z]{2}-[a-z0-9-]{2,24}$');
  static const String serverPrefix = 'trail-';

  static const Duration _retryAfter = Duration(minutes: 2);
  final Map<String, DateTime> _namesFailure = {};
  final Set<String> _namesInFlight = {};
  static const Duration _updateCheckEvery = Duration(days: 7);
  static const int largePackBytes = 25 * 1000 * 1000;

  final ValueNotifier<int> revision = ValueNotifier<int>(0);
  final Map<String, InstalledTrailPack> _installed = {};
  final Map<String, List<NamedTrailEntry>> _namedByPack = {};
  final Set<String> _inFlight = {};
  final Map<String, DateTime> _lastFailure = {};
  TrailIndex? _index;
  DateTime? _indexFailedAt;
  bool _loaded = false;
  Directory? _dir;
  bool offlineNoticeShown = false;

  String get indexUrl => AppConfig.trailIndexUrl.trim();
  bool get isConfigured => indexUrl.isNotEmpty;

  List<InstalledTrailPack> get installed =>
      _installed.values.toList()..sort((a, b) => a.id.compareTo(b.id));
  bool isInstalled(String id) => _installed.containsKey(id);
  InstalledTrailPack? pack(String id) => _installed[id];
  TrailIndex? get cachedIndex => _index;

  /// All named trails currently loaded from installed packs.
  List<NamedTrailEntry> get allInstalledNamedTrails => [
    for (final list in _namedByPack.values) ...list,
  ];

  /// Pure offline search over [entries] (filtered by case-insensitive substring
  /// on name or ref, ranked by prefix match then distance to [nearLat]/[nearLon]).
  static List<NamedTrailEntry> filterAndRankTrails(
    Iterable<NamedTrailEntry> entries,
    String query, {
    double? nearLat,
    double? nearLon,
    int limit = 40,
  }) {
    final q = query.trim().toLowerCase();
    final matches = <NamedTrailEntry>[];
    for (final e in entries) {
      if (q.isEmpty ||
          e.name.toLowerCase().contains(q) ||
          (e.ref.isNotEmpty && e.ref.toLowerCase().contains(q))) {
        matches.add(e);
      }
    }
    matches.sort((a, b) {
      if (q.isNotEmpty) {
        final aPre = a.name.toLowerCase().startsWith(q) ? 0 : 1;
        final bPre = b.name.toLowerCase().startsWith(q) ? 0 : 1;
        if (aPre != bPre) return aPre.compareTo(bPre);
      }
      if (nearLat != null && nearLon != null) {
        final da = haversineMeters(nearLat, nearLon, a.lat, a.lon);
        final db = haversineMeters(nearLat, nearLon, b.lat, b.lon);
        return da.compareTo(db);
      }
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return matches.length > limit ? matches.sublist(0, limit) : matches;
  }

  /// Searches named trails across all installed trail packs.
  List<NamedTrailEntry> searchInstalledTrails(
    String query, {
    double? nearLat,
    double? nearLon,
    int limit = 40,
  }) => filterAndRankTrails(
    allInstalledNamedTrails,
    query,
    nearLat: nearLat,
    nearLon: nearLon,
    limit: limit,
  );

  /// The trail pack id behind a Mapbox style source id
  /// (`trail-pack-<id>-src`, see the trail overlay), or null if [sourceId]
  /// is not a trail pack source.
  static String? packIdFromSourceId(String? sourceId) {
    const prefix = 'trail-pack-';
    const suffix = '-src';
    final s = sourceId ?? '';
    if (s.length <= prefix.length + suffix.length ||
        !s.startsWith(prefix) ||
        !s.endsWith(suffix)) {
      return null;
    }
    final id = s.substring(prefix.length, s.length - suffix.length);
    return idPattern.hasMatch(id) ? id : null;
  }

  /// Whole-trail length in metres for a tapped trail, from the offline
  /// names index of the pack the tapped feature came from ([packId]).
  ///
  /// Tile features carry `length_m` for one segment only (one OSM way), so a
  /// tapped "Whopper MTB Trails" segment reads 345 m while search, which uses
  /// the names index, lists the whole trail as 10 km. The names index has one
  /// entry per name and source in each pack, holding the summed length.
  ///
  /// Only [packId]'s own index is consulted: the same name in another pack is
  /// a different trail (or only part of this one), so it is never used.
  /// Matches [name] (case-insensitive, trimmed) and [source]. Returns null
  /// when [packId] is unknown, its index is missing, or no entry matches
  /// (unnamed trail), so the caller keeps the tapped segment's length.
  double? wholeTrailLengthMeters(
    String? name,
    String source, {
    required String? packId,
  }) {
    final key = (name ?? '').trim().toLowerCase();
    if (key.isEmpty || packId == null) return null;
    final entries = _namedByPack[packId];
    if (entries == null) return null;
    for (final e in entries) {
      if (e.source != source || e.name.trim().toLowerCase() != key) continue;
      if (e.lengthMeters <= 0) continue;
      return e.lengthMeters;
    }
    return null;
  }

  /// Default map credit for trail packs, matching the published trails
  /// index ("© OpenStreetMap contributors (ODbL)").
  static const String defaultTrailAttribution =
      '© OpenStreetMap contributors (ODbL)';

  static const String _usfsCredit =
      'USDA Forest Service via USGS The National Map (Public Domain / CC0)';
  static const String _nsCredit =
      'Province of Nova Scotia (Open Government Licence – Nova Scotia)';

  /// Credit shown in the map attribution control while trail pack [id] is
  /// drawn.
  ///
  /// Starts from the loaded trails index attribution, or
  /// [defaultTrailAttribution] when no index is loaded. Packs can also hold
  /// US Forest Service or Nova Scotia trails, so their credits (worded as in
  /// the trail sheet) are appended when the pack's index entry or its
  /// offline names index shows those sources.
  String mapAttributionForPack(String id) {
    final fromIndex = _index?.attribution.trim() ?? '';
    final parts = <String>[
      fromIndex.isNotEmpty ? fromIndex : defaultTrailAttribution,
    ];
    final sources = <String>{
      for (final e in _namedByPack[id] ?? const <NamedTrailEntry>[]) e.source,
    };
    final info = _index?.packById(id);
    final meta = info == null
        ? ''
        : '${info.source} ${info.notice}'.toLowerCase();
    final hasUsfs =
        sources.contains('usfs') ||
        meta.contains('forest service') ||
        meta.contains('usfs');
    final hasNs =
        sources.contains('ns') ||
        meta.contains('nova scotia') ||
        RegExp(r'(^|\W)ns(\W|$)').hasMatch(meta);
    if (hasUsfs && !parts.any((p) => p.contains(_usfsCredit))) {
      parts.add(_usfsCredit);
    }
    if (hasNs && !parts.any((p) => p.contains(_nsCredit))) {
      parts.add(_nsCredit);
    }
    return parts.join('; ');
  }

  /// Test hook: use [dir] as the packs directory and forget loaded state.
  @visibleForTesting
  Future<void> debugReset({Directory? dir}) async {
    for (final id in _installed.keys.toList()) {
      await _close(id);
    }
    _namedByPack.clear();
    _namesFailure.clear();
    _namesInFlight.clear();
    _index = null;
    _indexFailedAt = null;
    _loaded = false;
    _dir = dir;
  }

  Future<Directory> _packsDir() async {
    if (_dir != null) return _dir!;
    final support = await getApplicationSupportDirectory();
    final d = Directory('${support.path}/trail_packs');
    if (!await d.exists()) await d.create(recursive: true);
    return _dir = d;
  }

  File _indexCache(Directory d) => File('${d.path}/trails-index.json');
  File _recordsFile(Directory d) => File('${d.path}/trail_packs.json');
  File _namesFile(Directory d, String id) => File('${d.path}/$id-names.json');

  Future<void> loadInstalled() async {
    if (_loaded) return;
    _loaded = true;
    final d = await _packsDir();
    final cached = _indexCache(d);
    if (await cached.exists()) {
      try {
        _index = TrailIndex.parse(await cached.readAsString());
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
        await _loadNamesForPack(d, id);
        if (!_namedByPack.containsKey(id)) {
          // The companion name index never arrived (or is damaged): fetch it
          // again in the background so offline trail search fills in.
          unawaited(ensureNamesIndex(id));
        }
      } catch (e) {
        debugPrint('[TrailPacks] skipping unreadable pack $id: $e');
      }
    }
    revision.value++;
  }

  /// Whether pack [id] has a readable offline trail-name index loaded.
  bool hasNamesIndex(String id) => _namedByPack.containsKey(id);

  Future<void> _loadNamesForPack(Directory d, String id) async {
    final nf = _namesFile(d, id);
    if (!await nf.exists()) return;
    try {
      final raw = jsonDecode(await nf.readAsString());
      if (raw is List && raw.isNotEmpty) {
        _namedByPack[id] = [
          for (final item in raw)
            if (item is Map)
              NamedTrailEntry.fromJson(item.cast<String, dynamic>(), id),
        ];
      }
    } catch (e) {
      debugPrint('[TrailPacks] unreadable names index for $id: $e');
    }
  }

  void _register(String id, int bytes, PmtilesArchive archive) {
    _installed[id] = InstalledTrailPack(id, bytes, archive);
    LandPackService.instance.externalArchives['$serverPrefix$id'] = archive;
  }

  Future<void> _close(String id) async {
    LandPackService.instance.externalArchives.remove('$serverPrefix$id');
    _namedByPack.remove(id);
    final old = _installed.remove(id);
    if (old != null) await old.archive.close();
  }

  Future<TrailIndex?> fetchIndex({bool remoteOnly = false}) async {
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
      debugPrint('[TrailPacks] index fetch failed: $e');
    }
    if (body == null && !remoteOnly) {
      final f = _indexCache(await _packsDir());
      if (await f.exists()) body = await f.readAsString();
    }
    if (body == null) return _index;
    try {
      return _index = TrailIndex.parse(body);
    } catch (e) {
      debugPrint('[TrailPacks] bad index: $e');
      return _index;
    }
  }

  Future<TrailIndex?> index() => fetchIndex();

  Future<({LandEnsureResult result, List<InstalledTrailPack> packs})>
  ensurePacksForPoint(
    double lat,
    double lon, {
    bool allowLarge = true,
    List<double>? viewBounds,
  }) async {
    await loadInstalled();
    if (!isConfigured) {
      return (
        result: LandEnsureResult.noCoverage,
        packs: const <InstalledTrailPack>[],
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
    // With the visible area known, match every pack the viewport touches so
    // zoomed-out views keep neighbouring regions' trails; otherwise match the
    // centre point.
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
      idx,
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
        packs: const <InstalledTrailPack>[],
      );
    }
    return _ensurePackList(matching, allowLarge: allowLarge);
  }

  Future<({LandEnsureResult result, List<InstalledTrailPack> packs})>
  ensurePacksForBounds(List<double> bounds, {bool allowLarge = true}) async {
    await loadInstalled();
    if (!isConfigured || bounds.length != 4) {
      return (
        result: LandEnsureResult.noCoverage,
        packs: const <InstalledTrailPack>[],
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
      idx,
      matching,
      PackRegionFilter.sampleArea(bounds[0], bounds[1], bounds[2], bounds[3]),
      area: bounds,
    );
    if (matching.isEmpty) {
      return (
        result: LandEnsureResult.noCoverage,
        packs: const <InstalledTrailPack>[],
      );
    }
    return _ensurePackList(matching, allowLarge: allowLarge);
  }

  /// Drops bounding-box matches whose own region is far from every sampled
  /// point (see [PackRegionFilter]). Also resolves min/max dateline boxes
  /// (Alaska) exactly when the boundary data is loaded.
  Future<List<TrailPackInfo>> _narrowToNearbyRegions(
    TrailIndex idx,
    List<TrailPackInfo> matching,
    List<(double, double)> samples, {
    List<double>? area,
  }) async {
    if (matching.isEmpty) return matching;
    await RegionLookup.init();
    final keep = PackRegionFilter.filter(
      [for (final p in matching) p.id],
      samples,
      area: area,
    ).toSet();
    final out = [
      for (final p in matching)
        if (keep.contains(p.id)) p,
    ];
    // Without boundary data, a min/max dateline box was already narrowed by
    // the Alaska longitude fallback in [PackBounds.containsLon].
    return out;
  }

  Future<({LandEnsureResult result, List<InstalledTrailPack> packs})>
  _ensurePackList(
    List<TrailPackInfo> matching, {
    required bool allowLarge,
  }) async {
    var overall = LandEnsureResult.present;
    final ready = <InstalledTrailPack>[];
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

  List<InstalledTrailPack> _installedPacksForPoint(double lat, double lon) => [
    for (final p in _installed.values)
      if (_headerContains(p.archive.header.bounds, lat, lon)) p,
  ];

  List<InstalledTrailPack> _installedPacksForBounds(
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
    if (!force && _installed.containsKey(id)) {
      if (!_namedByPack.containsKey(id)) unawaited(ensureNamesIndex(id));
      return LandEnsureResult.present;
    }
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
      debugPrint('[TrailPacks] download of $id failed: $e');
      return (e is SocketException ||
              e is TimeoutException ||
              e is http.ClientException)
          ? LandEnsureResult.offline
          : LandEnsureResult.failed;
    } finally {
      _inFlight.remove(id);
    }
  }

  Future<void> prefetch(List<(double, double)> points) async {
    if (!isConfigured) return;
    try {
      final idx = await index();
      if (idx == null) return;
      final ids = <String>{};
      await RegionLookup.init();
      for (final (lat, lon) in points) {
        final m = await _narrowToNearbyRegions(
          idx,
          idx.packsForPoint(lat, lon),
          [(lat, lon)],
        );
        for (final p in m) {
          ids.add(p.id);
        }
      }
      for (final id in ids) {
        await ensurePack(id, allowLarge: false);
      }
      await checkForUpdates();
    } catch (e) {
      debugPrint('[TrailPacks] prefetch failed: $e');
    }
  }

  Future<void> prefetchBounds(List<double> bounds) async {
    if (!isConfigured || bounds.length != 4) return;
    try {
      await ensurePacksForBounds(bounds, allowLarge: true);
    } catch (e) {
      debugPrint('[TrailPacks] prefetchBounds failed: $e');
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
      debugPrint('[TrailPacks] updating $id');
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
    TrailIndex idx,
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
    TrailPackInfo info, {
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
      final resp = await client.send(req).timeout(const Duration(seconds: 45));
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

      // Companion offline trail-name index. Best effort here; if it fails
      // the pack still installs and [ensureNamesIndex] retries it later.
      if (info.namesFile.isNotEmpty) {
        await _downloadNames(client, d, info);
      }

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

  /// Downloads and stores the `<id>-names.json` trail-name index for [info].
  /// Writes to a temp file and renames so a partial write never leaves a
  /// truncated index behind. Returns true when the index is loaded.
  Future<bool> _downloadNames(
    http.Client client,
    Directory d,
    TrailPackInfo info,
  ) async {
    try {
      final nResp = await client
          .get(info.namesDownloadUri(indexUrl))
          .timeout(const Duration(seconds: 20));
      if (nResp.statusCode != 200) {
        debugPrint(
          '[TrailPacks] names index for ${info.id}: HTTP ${nResp.statusCode}',
        );
        return false;
      }
      final decoded = jsonDecode(utf8.decode(nResp.bodyBytes));
      if (decoded is! List) return false;
      final target = _namesFile(d, info.id);
      final tmp = File('${target.path}.part');
      await tmp.writeAsBytes(nResp.bodyBytes, flush: true);
      await tmp.rename(target.path);
      await _loadNamesForPack(d, info.id);
      return _namedByPack.containsKey(info.id);
    } catch (e) {
      debugPrint('[TrailPacks] names index fetch for ${info.id} failed: $e');
      return false;
    }
  }

  /// Makes sure the offline trail-name index for installed pack [id] is on
  /// the device, downloading it if it is missing or unreadable. Failed
  /// attempts are retried after [_retryAfter]. Safe to call often.
  Future<bool> ensureNamesIndex(String id) async {
    if (_namedByPack.containsKey(id)) return true;
    if (!_installed.containsKey(id) || !isConfigured) return false;
    if (_namesInFlight.contains(id)) return false;
    final failedAt = _namesFailure[id];
    if (failedAt != null && DateTime.now().difference(failedAt) < _retryAfter) {
      return false;
    }
    _namesInFlight.add(id);
    final client = http.Client();
    try {
      final d = await _packsDir();
      // A damaged file on disk: try loading again before downloading.
      await _loadNamesForPack(d, id);
      if (_namedByPack.containsKey(id)) return true;
      final idx = await index();
      final info = idx?.packById(id);
      if (info == null || info.namesFile.isEmpty) return false;
      final ok = await _downloadNames(client, d, info);
      if (ok) {
        _namesFailure.remove(id);
        revision.value++;
      } else {
        _namesFailure[id] = DateTime.now();
      }
      return ok;
    } finally {
      client.close();
      _namesInFlight.remove(id);
    }
  }

  /// Retries missing trail-name indexes for every installed pack.
  Future<void> ensureAllNamesIndexes() async {
    await loadInstalled();
    for (final id in _installed.keys.toList()) {
      if (!_namedByPack.containsKey(id)) await ensureNamesIndex(id);
    }
  }

  Future<void> delete(String id) async {
    await _close(id);
    final d = await _packsDir();
    final f = File('${d.path}/$id.pmtiles');
    if (await f.exists()) await f.delete();
    final nf = _namesFile(d, id);
    if (await nf.exists()) await nf.delete();
    revision.value++;
  }

  String tileUrlTemplate(String id) =>
      LandPackService.instance.tileUrlTemplate('$serverPrefix$id');
}
