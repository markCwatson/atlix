part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Offline trail & woods-track overlay methods for [_MapScreenState].
///
/// Data: per-state / per-province PMTiles v3 packs built by
/// `tools/build_trail_tiles.py` from OpenStreetMap (ODbL), US Forest Service
/// trails via USGS The National Map (Public Domain / CC0), and Nova Scotia
/// topographic trails/tracks (OGL-NS).
///
/// Rendering:
///   * Solid emerald `LineLayer` (`#10B981`, `minZoom: 7`) for trails.
///   * Dashed warm amber `LineLayer` (`#D97706`, `minZoom: 9`) for woods tracks.
///   * `SymbolLayer` trail name labels along the line (`minZoom: 12`).
extension _MapScreenTrailOverlay on _MapScreenState {
  static const int _trailColor = 0xFF10B981;
  static const int _trackColor = 0xFFD97706;
  static const double _trailMinZoom = 7.0;
  static const double _trackMinZoom = 9.0;
  static const double _trailLabelMinZoom = 12.0;

  static String _trailSourceId(String id) => 'trail-pack-$id-src';
  static String _trailLineId(String id) => 'trail-pack-$id-trail';
  static String _trackLineId(String id) => 'trail-pack-$id-track';
  static String _trailLabelId(String id) => 'trail-pack-$id-label';

  List<String> get _trailQueryLayerIds => [
    for (final id in _trailPackIds) ...[_trailLineId(id), _trackLineId(id)],
  ];

  Future<void> _addTrailOverlayLayers() async {
    if (_mapboxMap == null) return;
    final svc = TrailPackService.instance;
    await svc.loadInstalled();
    for (final pack in svc.installed) {
      await _addTrailPackLayer(pack);
    }
  }

  Future<void> _addTrailPackLayer(InstalledTrailPack pack) async {
    if (_mapboxMap == null || _trailPackIds.contains(pack.id)) return;
    if (!await LandPackService.instance.ensureServer()) {
      debugPrint('[TrailOverlay] tile server unavailable');
      return;
    }
    final h = pack.archive.header;
    final src = _trailSourceId(pack.id);
    try {
      await _mapboxMap!.style.addSource(
        VectorSource(
          id: src,
          tiles: [TrailPackService.instance.tileUrlTemplate(pack.id)],
          bounds: h.bounds,
          minzoom: h.minZoom.toDouble(),
          maxzoom: h.maxZoom.toDouble(),
          attribution: await TrailPackService.instance.mapAttributionForPack(
            pack.id,
          ),
        ),
      );
      _trailPackIds.add(pack.id);
      await _mapboxMap!.style.addLayer(
        LineLayer(
          id: _trackLineId(pack.id),
          sourceId: src,
          sourceLayer: kTrailSourceLayer,
          minZoom: _trackMinZoom,
          lineColor: _trackColor,
          lineWidth: 1.6,
          lineOpacity: 0.85,
          lineDasharray: [3.0, 2.0],
        ),
      );
      await _mapboxMap!.style.setStyleLayerProperty(
        _trackLineId(pack.id),
        'filter',
        [
          '==',
          ['get', 'kind'],
          'track',
        ],
      );
      await _mapboxMap!.style.addLayer(
        LineLayer(
          id: _trailLineId(pack.id),
          sourceId: src,
          sourceLayer: kTrailSourceLayer,
          minZoom: _trailMinZoom,
          lineColor: _trailColor,
          lineWidth: 2.2,
          lineOpacity: 0.92,
        ),
      );
      await _mapboxMap!.style.setStyleLayerProperty(
        _trailLineId(pack.id),
        'filter',
        [
          '!=',
          ['get', 'kind'],
          'track',
        ],
      );
      await _mapboxMap!.style.addLayer(
        SymbolLayer(
          id: _trailLabelId(pack.id),
          sourceId: src,
          sourceLayer: kTrailSourceLayer,
          minZoom: _trailLabelMinZoom,
          symbolPlacement: SymbolPlacement.LINE,
          textFieldExpression: ['get', 'name'],
          textSize: 11.5,
          textColor: 0xFFECFDF5,
          textHaloColor: 0xFF000000,
          textHaloWidth: 1.4,
          textAllowOverlap: false,
        ),
      );
      debugPrint('[TrailOverlay] pack ${pack.id} added');
    } catch (e) {
      debugPrint('[TrailOverlay] ERROR adding pack ${pack.id}: $e');
    }
  }

  Future<void> _removeTrailOverlayLayers() async {
    if (_mapboxMap == null) return;
    for (final id in _trailPackIds.toList()) {
      for (final layer in [
        _trailLabelId(id),
        _trailLineId(id),
        _trackLineId(id),
      ]) {
        try {
          await _mapboxMap!.style.removeStyleLayer(layer);
        } catch (_) {}
      }
      try {
        await _mapboxMap!.style.removeStyleSource(_trailSourceId(id));
      } catch (_) {}
    }
    _trailPackIds.clear();
  }

  Future<void> _ensureTrailsForView() async {
    if (!_trailOverlayEnabled || _mapboxMap == null) return;
    double? lat, lon;
    try {
      final cam = await _mapboxMap!.getCameraState();
      lat = cam.center.coordinates.lat.toDouble();
      lon = cam.center.coordinates.lng.toDouble();
    } catch (_) {}
    lat ??= _effectiveLat;
    lon ??= _effectiveLon;
    if (lat == null || lon == null) return;

    // Visible area, so zoomed-out views also load neighbouring regions'
    // packs that the viewport reaches (centre-point matching otherwise).
    List<double>? viewBounds;
    try {
      final cam = await _mapboxMap!.getCameraState();
      final vb = await _mapboxMap!.coordinateBoundsForCamera(
        CameraOptions(
          center: cam.center,
          zoom: cam.zoom,
          bearing: cam.bearing,
          pitch: cam.pitch,
        ),
      );
      final sw = vb.southwest.coordinates;
      final ne = vb.northeast.coordinates;
      viewBounds = [
        sw.lat.toDouble(),
        sw.lng.toDouble(),
        ne.lat.toDouble(),
        ne.lng.toDouble(),
      ];
    } catch (_) {}
    if (!mounted || !_trailOverlayEnabled) return;

    final svc = TrailPackService.instance;
    final res = await svc.ensurePacksForPoint(lat, lon, viewBounds: viewBounds);
    if (!mounted || !_trailOverlayEnabled) return;

    if (res.result == LandEnsureResult.offline && !svc.offlineNoticeShown) {
      svc.offlineNoticeShown = true;
      AppNotification.info(
        context,
        "Trails for this area will download next time you're online.",
        duration: const Duration(seconds: 4),
      );
    } else if (res.result == LandEnsureResult.noCoverage &&
        !_trailNoCoverageNotified) {
      _trailNoCoverageNotified = true;
      AppNotification.info(
        context,
        'No offline trail pack published for this area yet.',
        duration: const Duration(seconds: 4),
      );
    }
    for (final pack in res.packs) {
      await _addTrailPackLayer(pack);
    }
  }

  void _onTrailMapIdle() {
    if (!_trailOverlayEnabled) return;
    _trailViewTimer?.cancel();
    _trailViewTimer = Timer(
      const Duration(milliseconds: 1200),
      _ensureTrailsForView,
    );
  }

  Future<void> _toggleTrailOverlay() async {
    if (_trailOverlayEnabled) {
      _trailViewTimer?.cancel();
      await _removeTrailOverlayLayers();
      setState(() => _trailOverlayEnabled = false);
    } else {
      _trailNoCoverageNotified = false;
      await _addTrailOverlayLayers();
      if (!mounted) return;
      setState(() => _trailOverlayEnabled = true);
      _ensureTrailsForView();
    }
  }

  // ── Tap inspection (small hit box around line) ────────────────────
  Future<bool> _tryInspectTrail(
    MapContentGestureContext gesture,
    double lat,
    double lon,
  ) async {
    if (!_trailOverlayEnabled || _mapboxMap == null || _trailPackIds.isEmpty) {
      return false;
    }
    final layerIds = _trailQueryLayerIds;
    if (layerIds.isEmpty) return false;
    try {
      final p = gesture.touchPosition;
      final box = ScreenBox(
        min: ScreenCoordinate(x: p.x - 10, y: p.y - 10),
        max: ScreenCoordinate(x: p.x + 10, y: p.y + 10),
      );
      final features = await _mapboxMap!.queryRenderedFeatures(
        RenderedQueryGeometry.fromScreenBox(box),
        RenderedQueryOptions(layerIds: layerIds, filter: null),
      );
      if (!mounted) return false;
      for (final hit in features) {
        if (hit == null) continue;
        final rawProps = hit.queriedFeature.feature['properties'];
        if (rawProps is! Map) continue;
        final props = <String, Object?>{};
        rawProps.forEach((k, v) {
          if (k != null) props[k.toString()] = v;
        });
        if (props.isEmpty) continue;
        final coords = _extractLineCoords(
          hit.queriedFeature.feature['geometry'],
        );
        var info = TrailFeatureInfo.fromProperties(props, coordinates: coords);
        // The tile feature is one segment; show the whole named trail's
        // length from that pack's offline names index, as trail search does.
        // Only the pack the tapped feature came from; never another pack.
        final whole = TrailPackService.instance.wholeTrailLengthMeters(
          info.name,
          info.source,
          packId: TrailPackService.packIdFromSourceId(
            hit.queriedFeature.source,
          ),
        );
        if (whole != null && whole > (info.lengthMeters ?? 0)) {
          info = info.withLengthMeters(whole);
        }
        _showTrailInfoSheet(info, lat: lat, lon: lon);
        return true;
      }
    } catch (e) {
      debugPrint('[TrailOverlay] queryRenderedFeatures failed: $e');
    }
    return false;
  }

  List<(double, double)> _extractLineCoords(Object? geom) {
    if (geom is! Map) return const [];
    final type = geom['type'];
    final coords = geom['coordinates'];
    if (coords is! List) return const [];
    final out = <(double, double)>[];
    void addRing(List ring) {
      for (final pt in ring) {
        if (pt is List && pt.length >= 2 && pt[0] is num && pt[1] is num) {
          out.add(((pt[1] as num).toDouble(), (pt[0] as num).toDouble()));
        }
      }
    }

    if (type == 'LineString') {
      addRing(coords);
    } else if (type == 'MultiLineString' && coords.isNotEmpty) {
      final first = coords.first;
      if (first is List) addRing(first);
    }
    return out;
  }

  void _showTrailInfoSheet(
    TrailFeatureInfo info, {
    required double lat,
    required double lon,
  }) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.grey[900],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => TrailInfoSheet(
        info: info,
        onSearchTrails: () {
          Navigator.of(ctx).pop();
          _showTrailSearchSheet();
        },
        onDropWaypoint: () {
          Navigator.of(ctx).pop();
          _showPoiTypePicker(lat, lon);
        },
      ),
    );
  }

  Future<void> _showTrailSearchSheet() async {
    final hikesCubit = context.read<HikeTrackCubit>();
    await TrailPackService.instance.loadInstalled();
    // Fill in any trail-name index that failed to download earlier.
    unawaited(TrailPackService.instance.ensureAllNamesIndexes());
    if (!mounted) return;
    double? nearLat = _effectiveLat;
    double? nearLon = _effectiveLon;
    try {
      final cam = await _mapboxMap?.getCameraState();
      if (cam != null) {
        nearLat = cam.center.coordinates.lat.toDouble();
        nearLon = cam.center.coordinates.lng.toDouble();
      }
    } catch (_) {}
    final savedHikes = await hikesCubit.loadSaved();
    if (!mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.grey[900],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => TrailSearchSheet(
        nearLat: nearLat,
        nearLon: nearLon,
        savedHikes: savedHikes,
        onSelectTrail: (entry) async {
          Navigator.of(ctx).pop();
          if (!_trailOverlayEnabled) {
            await _toggleTrailOverlay();
          }
          _noteStartupExplicitTarget();
          await _mapboxMap?.flyTo(
            CameraOptions(
              center: Point(coordinates: Position(entry.lon, entry.lat)),
              zoom: 14.0,
            ),
            MapAnimationOptions(duration: 700),
          );
        },
        onFollowSavedHike: (track) async {
          Navigator.of(ctx).pop();
          final route = hikeTrackToPersonalTrail(track);
          await context.read<GpxRouteCubit>().saveRoute(route, activate: true);
          if (mounted) {
            AppNotification.success(
              context,
              'Following personal trail "${track.name}"',
            );
          }
        },
      ),
    );
  }

  Widget _trailOverlayButton({required bool isPro}) {
    return SizedBox(
      width: 44,
      height: 44,
      child: Tooltip(
        message: 'Trails & Woods Tracks (long-press to search)',
        child: GestureDetector(
          onLongPress: isPro ? _showTrailSearchSheet : null,
          child: FloatingActionButton(
            heroTag: 'trail_overlay',
            mini: true,
            backgroundColor: _trailOverlayEnabled
                ? const Color(0xFF10B981)
                : (isPro ? Colors.black87 : Colors.grey[800]!),
            onPressed: isPro
                ? _toggleTrailOverlay
                : () => _showUpgradeSheet(context),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(
                  Icons.terrain,
                  color: _trailOverlayEnabled
                      ? Colors.black
                      : (isPro ? Colors.white : Colors.white38),
                  size: 20,
                ),
                if (!isPro)
                  const Positioned(
                    right: -2,
                    bottom: -2,
                    child: Icon(Icons.lock, color: Colors.white54, size: 10),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Parsed trail attributes from a vector tile feature's properties map.
class TrailFeatureInfo {
  final String? name;
  final String? ref;
  final String kind; // 'trail' | 'track'
  final String? highway;
  final String? surface;
  final double? lengthMeters;
  final String source; // 'osm' | 'usfs' | 'ns'
  final List<(double, double)> coordinates;

  const TrailFeatureInfo({
    this.name,
    this.ref,
    this.kind = 'trail',
    this.highway,
    this.surface,
    this.lengthMeters,
    this.source = 'osm',
    this.coordinates = const [],
  });

  factory TrailFeatureInfo.fromProperties(
    Map<String, Object?> props, {
    List<(double, double)> coordinates = const [],
  }) {
    String? str(String k) {
      final v = props[k];
      if (v == null) return null;
      final s = v.toString().trim();
      return s.isEmpty ? null : s;
    }

    double? numVal(String k) {
      final v = props[k];
      if (v is num) return v.toDouble();
      if (v is String) return double.tryParse(v);
      return null;
    }

    return TrailFeatureInfo(
      name: str('name'),
      ref: str('ref'),
      kind: str('kind') ?? 'trail',
      highway: str('highway'),
      surface: str('surface'),
      lengthMeters: numVal('length_m'),
      source: str('source') ?? 'osm',
      coordinates: coordinates,
    );
  }

  /// Copy with [lengthMeters] replaced (whole-trail length from the names
  /// index instead of the tapped segment's length).
  TrailFeatureInfo withLengthMeters(double lengthMeters) => TrailFeatureInfo(
    name: name,
    ref: ref,
    kind: kind,
    highway: highway,
    surface: surface,
    lengthMeters: lengthMeters,
    source: source,
    coordinates: coordinates,
  );

  String get displayTitle {
    if (name != null && name!.isNotEmpty) return name!;
    if (ref != null && ref!.isNotEmpty) return 'Trail $ref';
    return kind == 'track' ? 'Woods Track' : 'Trail';
  }

  String get typeLabel => switch (highway) {
    'usfs_trail' => 'National Forest Trail',
    'ns_trail' => 'Topographic Trail',
    'ns_track' => 'Woods Track',
    'track' => 'Woods Track / Road',
    'footway' => 'Footpath',
    'bridleway' => 'Bridleway',
    'cycleway' => 'Cycleway',
    _ => kind == 'track' ? 'Woods Track' : 'Hiking Trail',
  };

  String get attributionText => switch (source) {
    'usfs' =>
      'Source: USDA Forest Service via USGS The National Map (Public Domain / CC0). Map trails include © OpenStreetMap contributors.',
    'ns' =>
      'Source: Province of Nova Scotia (Open Government Licence – Nova Scotia). Map trails include © OpenStreetMap contributors.',
    _ => 'Source: © OpenStreetMap contributors (ODbL).',
  };
}

/// Trail detail sheet showing name, type, length, elevation climb, and attribution.
class TrailInfoSheet extends StatefulWidget {
  final TrailFeatureInfo info;
  final VoidCallback onSearchTrails;
  final VoidCallback onDropWaypoint;

  const TrailInfoSheet({
    super.key,
    required this.info,
    required this.onSearchTrails,
    required this.onDropWaypoint,
  });

  @override
  State<TrailInfoSheet> createState() => _TrailInfoSheetState();
}

class _TrailInfoSheetState extends State<TrailInfoSheet> {
  RouteProfile? _profile;
  bool _loadingClimb = false;

  @override
  void initState() {
    super.initState();
    _loadClimb();
  }

  Future<void> _loadClimb() async {
    final coords = widget.info.coordinates;
    if (coords.length < 2) return;
    setState(() => _loadingClimb = true);
    final sampled = ElevationService.sampleTrailPoints(coords, maxSamples: 60);
    final elevs = await ElevationService().getElevationsMetersOrNull(
      sampled,
      maxSamples: 60,
    );
    if (!mounted) return;
    if (elevs != null && elevs.length == sampled.length) {
      final pts = [
        for (var i = 0; i < sampled.length; i++)
          GpxPoint(
            lat: sampled[i].$1,
            lon: sampled[i].$2,
            elevationMeters: elevs[i],
          ),
      ];
      setState(() {
        _profile = RouteProfile.fromSegments([pts]);
        _loadingClimb = false;
      });
    } else {
      setState(() => _loadingClimb = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    final units = context.units;
    final lengthM = info.lengthMeters ?? _profile?.totalDistanceMeters;
    // Climb and elevation come from the tapped feature's geometry, which is
    // one segment (and may be cut at tile edges), not the whole trail. The
    // note under the rows says so, rather than a "(tapped segment)" suffix
    // in each label, which wrapped onto two lines on narrower phones.
    final showsSegmentStats =
        _loadingClimb || (_profile != null && _profile!.hasElevation);
    final isTrack = info.kind == 'track';
    final accent = isTrack ? const Color(0xFFD97706) : const Color(0xFF10B981);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.terrain, color: accent, size: 22),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    info.displayTitle,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (info.ref != null && info.ref!.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: accent.withValues(alpha: 0.5)),
                    ),
                    child: Text(
                      '#${info.ref}',
                      style: TextStyle(
                        color: accent,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            _row('Type', info.typeLabel),
            if (lengthM != null && lengthM > 0)
              _row('Length', units.distance(lengthM), emphasize: true),
            if (_loadingClimb)
              _row('Climb', 'Calculating elevation…')
            else if (_profile != null && _profile!.hasElevation) ...[
              _row(
                'Climb',
                '↑ ${units.elevation(_profile!.elevationGainMeters)}   ↓ ${units.elevation(_profile!.elevationLossMeters)}',
              ),
              if (_profile!.minElevationMeters != null &&
                  _profile!.maxElevationMeters != null)
                _row(
                  'Elevation',
                  '${units.elevation(_profile!.minElevationMeters!)} – ${units.elevation(_profile!.maxElevationMeters!)}',
                ),
            ],
            if (info.surface != null) _row('Surface', info.surface!),
            if (showsSegmentStats)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  'Climb and elevation are for the tapped segment only.',
                  style: TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ),
            const Divider(color: Colors.white12, height: 22),
            Text(
              info.attributionText,
              style: const TextStyle(color: Colors.white54, fontSize: 11),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF10B981),
                      side: const BorderSide(color: Color(0xFF10B981)),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                    ),
                    onPressed: widget.onSearchTrails,
                    icon: const Icon(Icons.search, size: 18),
                    label: const Text('Search Trails'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white24),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                    ),
                    onPressed: widget.onDropWaypoint,
                    icon: const Icon(Icons.add_location_alt_outlined, size: 18),
                    label: const Text('Waypoint'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(String label, String value, {bool emphasize = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            // Fits the longest row label, "Elevation", on one line.
            width: 172,
            child: Text(
              label,
              style: const TextStyle(color: Colors.white54, fontSize: 13),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                color: Colors.white,
                fontSize: emphasize ? 15 : 13,
                fontWeight: emphasize ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Offline trail search sheet covering both downloaded trail packs and saved
/// hikes (personal trails).
class TrailSearchSheet extends StatefulWidget {
  final double? nearLat;
  final double? nearLon;
  final List<HikeTrack> savedHikes;
  final ValueChanged<NamedTrailEntry> onSelectTrail;
  final ValueChanged<HikeTrack> onFollowSavedHike;

  const TrailSearchSheet({
    super.key,
    this.nearLat,
    this.nearLon,
    required this.savedHikes,
    required this.onSelectTrail,
    required this.onFollowSavedHike,
  });

  @override
  State<TrailSearchSheet> createState() => _TrailSearchSheetState();
}

class _TrailSearchSheetState extends State<TrailSearchSheet> {
  final _controller = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    TrailPackService.instance.revision.addListener(_onPacksChanged);
  }

  void _onPacksChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    TrailPackService.instance.revision.removeListener(_onPacksChanged);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final units = context.units;
    final q = _query.trim().toLowerCase();
    final matchingHikes = [
      for (final h in widget.savedHikes)
        if (q.isEmpty || h.name.toLowerCase().contains(q)) h,
    ];
    final matchingTrails = TrailPackService.instance.searchInstalledTrails(
      _query,
      nearLat: widget.nearLat,
      nearLon: widget.nearLon,
      limit: 50,
    );

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.72,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: TextField(
                controller: _controller,
                autofocus: true,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  hintText: 'Search downloaded trails & personal hikes…',
                  hintStyle: const TextStyle(color: Colors.white38),
                  prefixIcon: const Icon(Icons.search, color: Colors.white54),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, color: Colors.white54),
                          onPressed: () {
                            _controller.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: Colors.grey[850],
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                children: [
                  if (matchingHikes.isNotEmpty) ...[
                    const Padding(
                      padding: EdgeInsets.fromLTRB(12, 6, 12, 4),
                      child: Text(
                        'PERSONAL TRAILS (SAVED HIKES)',
                        style: TextStyle(
                          color: Colors.tealAccent,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                    for (final h in matchingHikes)
                      ListTile(
                        leading: const Icon(
                          Icons.directions_walk,
                          color: Colors.tealAccent,
                        ),
                        title: Text(
                          h.name,
                          style: const TextStyle(color: Colors.white),
                        ),
                        subtitle: Text(
                          '${units.distance(h.totalDistanceMeters)}  •  ↑${units.elevation(h.elevationGainMeters)}',
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 12,
                          ),
                        ),
                        trailing: TextButton(
                          onPressed: () => widget.onFollowSavedHike(h),
                          child: const Text('Follow'),
                        ),
                        onTap: () => widget.onFollowSavedHike(h),
                      ),
                  ],
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                    child: Text(
                      'DOWNLOADED AREA TRAILS (${matchingTrails.length})',
                      style: const TextStyle(
                        color: Color(0xFF10B981),
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ),
                  if (matchingTrails.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(
                        'No named trails match in downloaded trail packs yet. Pan over an area with Trails enabled to download its pack.',
                        style: TextStyle(color: Colors.white54, fontSize: 13),
                      ),
                    )
                  else
                    for (final t in matchingTrails)
                      ListTile(
                        leading: Icon(
                          Icons.terrain,
                          color: t.kind == 'track'
                              ? const Color(0xFFD97706)
                              : const Color(0xFF10B981),
                        ),
                        title: Text(
                          t.ref.isNotEmpty ? '${t.name} (#${t.ref})' : t.name,
                          style: const TextStyle(color: Colors.white),
                        ),
                        subtitle: Text(
                          '${units.distance(t.lengthMeters)}  •  ${t.sourceLabel}',
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 12,
                          ),
                        ),
                        onTap: () => widget.onSelectTrail(t),
                      ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: Text(
                'Trail data © OpenStreetMap contributors, USDA Forest Service / USGS TNM, and Province of Nova Scotia.',
                style: TextStyle(color: Colors.white38, fontSize: 10),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
