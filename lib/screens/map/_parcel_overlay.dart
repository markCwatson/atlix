part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Offline private-property parcel boundary overlay methods for
/// [_MapScreenState].
///
/// Data: regional PMTiles v3 packs built by `tools/build_parcel_tiles.py` and
/// hosted on the atlix-land-data GitHub Releases (`parcels-v1`), downloaded
/// on-demand for the viewport or saved offline regions and served from the
/// phone by [LandPackService]'s shared `127.0.0.1` loopback tile server.
///
/// Rendering:
///   * Crisp red `LineLayer` (`#EF4444`, `minZoom: 12`) visible over
///     satellite imagery.
///   * Nearly transparent `FillLayer` (`fillOpacity: 0.01`, `minZoom: 12`)
///     underneath so tapping anywhere inside a parcel hits cleanly via
///     Mapbox's local `queryRenderedFeatures` — 100% offline.
extension _MapScreenParcelOverlay on _MapScreenState {
  static const int _parcelRedColor = 0xFFEF4444;
  static const double _parcelMinZoom = 12.0;

  static String _parcelSourceId(String id) => 'parcel-pack-$id-src';
  static String _parcelFillId(String id) => 'parcel-pack-$id-fill';
  static String _parcelLineId(String id) => 'parcel-pack-$id-line';

  List<String> get _parcelFillLayerIds => [
    for (final id in _parcelPackIds) _parcelFillId(id),
  ];

  // ── Add / remove pack layers ──────────────────────────────────────
  Future<void> _addParcelOverlayLayers() async {
    if (_mapboxMap == null) return;
    final svc = ParcelPackService.instance;
    await svc.loadInstalled();
    for (final pack in svc.installed) {
      await _addParcelPackLayer(pack);
    }
  }

  Future<void> _addParcelPackLayer(InstalledParcelPack pack) async {
    if (_mapboxMap == null || _parcelPackIds.contains(pack.id)) return;
    if (!await LandPackService.instance.ensureServer()) {
      debugPrint('[ParcelOverlay] tile server unavailable');
      return;
    }
    final h = pack.archive.header;
    final src = _parcelSourceId(pack.id);
    try {
      await _mapboxMap!.style.addSource(
        VectorSource(
          id: src,
          tiles: [ParcelPackService.instance.tileUrlTemplate(pack.id)],
          bounds: h.bounds,
          minzoom: h.minZoom.toDouble(),
          maxzoom: h.maxZoom.toDouble(),
        ),
      );
      _parcelPackIds.add(pack.id);
      await _mapboxMap!.style.addLayer(
        FillLayer(
          id: _parcelFillId(pack.id),
          sourceId: src,
          sourceLayer: kParcelSourceLayer,
          minZoom: _parcelMinZoom,
          fillColor: _parcelRedColor,
          fillOpacity: 0.01,
        ),
      );
      await _mapboxMap!.style.addLayer(
        LineLayer(
          id: _parcelLineId(pack.id),
          sourceId: src,
          sourceLayer: kParcelSourceLayer,
          minZoom: _parcelMinZoom,
          lineColor: _parcelRedColor,
          lineWidth: 1.4,
          lineOpacity: 0.9,
        ),
      );
      try {
        await _mapboxMap!.style.addLayer(
          ParcelLabels.layer(packId: pack.id, sourceId: src),
        );
      } catch (e) {
        // Keep the parcel outlines usable if labels cannot be added.
        debugPrint('[ParcelOverlay] labels for ${pack.id} failed: $e');
      }
      debugPrint('[ParcelOverlay] pack ${pack.id} added');
    } catch (e) {
      debugPrint('[ParcelOverlay] ERROR adding pack ${pack.id}: $e');
    }
  }

  /// Style reloads drop offline parcel sources and layers. Re-add every
  /// previously shown pack before deciding whether the live fallback is needed.
  Future<void> _restoreParcelPacksAfterStyleReload() async {
    final previous = _parcelPackIds.toList();
    _parcelPackIds.clear();
    for (final id in previous) {
      if (!mounted || !_parcelOverlayEnabled) return;
      final pack = ParcelPackService.instance.pack(id);
      if (pack != null) await _addParcelPackLayer(pack);
    }
    if (mounted && _parcelOverlayEnabled) await _ensureParcelsForView();
  }

  Future<void> _removeParcelOverlayLayers() async {
    if (_mapboxMap == null) return;
    for (final id in _parcelPackIds.toList()) {
      for (final layer in [
          ParcelLabels.layerId(id),
          _parcelLineId(id),
          _parcelFillId(id),
        ]) {
        try {
          await _mapboxMap!.style.removeStyleLayer(layer);
        } catch (_) {}
      }
      try {
        await _mapboxMap!.style.removeStyleSource(_parcelSourceId(id));
      } catch (_) {}
    }
    _parcelPackIds.clear();
    await _removeLiveParcelLayers();
  }

  Future<void> _ensureLiveParcelLayersForPoint(double lat, double lon) async {
    final map = _mapboxMap;
    if (map == null || !_parcelOverlayEnabled) return;
    // Live government rasters are only a fallback: skip (and remove) a live
    // source once an offline parcel pack covering this point is installed.
    final offlineRegions = _installedParcelRegionsAt(lat, lon);
    final want = [
      for (final s in LiveLandLayers.propertyLineSourcesForPoint(lat, lon))
        if (s.region == null || !offlineRegions.contains(s.region!.regionTag))
          s,
    ];
    final wantIds = {for (final s in want) s.id};
    // Remove live parcel layers for other regions or covered by offline packs.
    for (final existingId in _liveParcelSourceIds.toList()) {
      if (!wantIds.contains(existingId)) {
        await _removeSingleLiveSource(map.style, existingId);
        _liveParcelSourceIds.remove(existingId);
      }
    }
    for (final src in want) {
      if (_liveParcelSourceIds.contains(src.id)) continue;
      try {
        if (!await map.style.styleSourceExists(src.sourceId)) {
          await map.style.addSource(
            RasterSource(
              id: src.sourceId,
              tiles: [src.tileUrlTemplate],
              tileSize: src.tileSize.toDouble(),
              minzoom: src.minZoom,
              maxzoom: src.maxZoom,
              bounds: src.bounds,
              attribution: src.attribution,
            ),
          );
        }
        if (!await map.style.styleLayerExists(src.layerId)) {
          await map.style.addLayer(
            RasterLayer(
              id: src.layerId,
              sourceId: src.sourceId,
              minZoom: src.minZoom,
              rasterOpacity: src.opacity,
              rasterFadeDuration: 150,
            ),
          );
        }
        _liveParcelSourceIds.add(src.id);
      } catch (e) {
        debugPrint('[ParcelOverlay] live source ${src.id} failed: $e');
      }
    }
  }

  /// Region tags (e.g. 'ca-ns') of installed offline parcel packs whose
  /// bounds contain [lat]/[lon].
  Set<String> _installedParcelRegionsAt(double lat, double lon) {
    final out = <String>{};
    for (final pack in ParcelPackService.instance.installed) {
      if (!_parcelPackIds.contains(pack.id)) continue;
      final b = pack.archive.header.bounds;
      if (b.length < 4) continue;
      if (lon < b[0] || lon > b[2] || lat < b[1] || lat > b[3]) continue;
      final parts = pack.id.split('-');
      if (parts.length >= 2) out.add('${parts[0]}-${parts[1]}');
    }
    // Neighbouring chunks have overlapping bounding boxes. Keep the live
    // fallback if any chunk that should cover this point is missing.
    final idx = ParcelPackService.instance.cachedIndex;
    if (idx != null) {
      for (final info in idx.packsForPoint(lat, lon)) {
        if (!_parcelPackIds.contains(info.id) ||
            !ParcelPackService.instance.isInstalled(info.id)) {
          out.remove(info.region);
        }
      }
    }
    return out;
  }

  Future<void> _removeLiveParcelLayers() async {
    final map = _mapboxMap;
    if (map == null) return;
    for (final id in _liveParcelSourceIds.toList()) {
      await _removeSingleLiveSource(map.style, id);
    }
    _liveParcelSourceIds.clear();
  }

  Future<void> _removeSingleLiveSource(StyleManager style, String id) async {
    final layerId = 'atlix-live-land-$id';
    final sourceId = 'atlix-live-land-$id-src';
    try {
      if (await style.styleLayerExists(layerId)) {
        await style.removeStyleLayer(layerId);
      }
    } catch (_) {}
    try {
      if (await style.styleSourceExists(sourceId)) {
        await style.removeStyleSource(sourceId);
      }
    } catch (_) {}
  }

  // ── Viewport pack lookup ──────────────────────────────────────────
  Future<void> _ensureParcelsForView() async {
    if (!_parcelOverlayEnabled || _mapboxMap == null) return;
    double? lat, lon;
    try {
      final cam = await _mapboxMap!.getCameraState();
      lat = cam.center.coordinates.lat.toDouble();
      lon = cam.center.coordinates.lng.toDouble();
    } catch (_) {}
    lat ??= _effectiveLat;
    lon ??= _effectiveLon;
    if (lat == null || lon == null) return;

    final liveSources = LiveLandLayers.propertyLineSourcesForPoint(lat, lon);
    final hasLiveCoverage = liveSources.isNotEmpty;

    // Show the live fallback right away and drop other provinces' layers
    // instead of waiting for a large offline pack to download.
    await _ensureLiveParcelLayersForPoint(lat, lon);
    if (!mounted || !_parcelOverlayEnabled) return;

    final svc = ParcelPackService.instance;
    final res = await svc.ensurePacksForPoint(lat, lon);
    if (!mounted || !_parcelOverlayEnabled) return;
    for (final pack in res.packs) {
      await _addParcelPackLayer(pack);
    }
    if (!mounted || !_parcelOverlayEnabled) return;

    // Always reconcile so live layers from a previous province are removed
    // once the map centre leaves that province's live coverage, and so the
    // live fallback turns off once the offline pack for this area is shown.
    await _ensureLiveParcelLayersForPoint(lat, lon);
    if (!mounted || !_parcelOverlayEnabled) return;

    if (res.result == LandEnsureResult.offline && !svc.offlineNoticeShown) {
      svc.offlineNoticeShown = true;
      AppNotification.info(
        context,
        hasLiveCoverage
            ? 'Live property lines for this area require an internet connection.'
            : "Property lines for this area will download next time you're online.",
        duration: const Duration(seconds: 4),
      );
    } else if (res.result == LandEnsureResult.noCoverage &&
        !hasLiveCoverage &&
        !_parcelNoCoverageNotified) {
      _parcelNoCoverageNotified = true;
      AppNotification.info(
        context,
        'No property line data published for this area yet.',
        duration: const Duration(seconds: 4),
      );
    }
  }

  void _onParcelMapIdle() {
    if (!_parcelOverlayEnabled) return;
    _parcelViewTimer?.cancel();
    _parcelViewTimer = Timer(
      const Duration(milliseconds: 1200),
      _ensureParcelsForView,
    );
  }

  // ── Toggle overlay on/off ─────────────────────────────────────────
  Future<void> _toggleParcelOverlay() async {
    if (_parcelOverlayEnabled) {
      _parcelViewTimer?.cancel();
      // Off right away, so a load still in flight won't add it back.
      setState(() => _parcelOverlayEnabled = false);
      await _removeParcelOverlayLayers();
    } else {
      _parcelNoCoverageNotified = false;
      await _addParcelOverlayLayers();
      if (!mounted) return;
      setState(() => _parcelOverlayEnabled = true);
      _ensureParcelsForView();
    }
  }

  // ── Tap inspection (100% offline via queryRenderedFeatures) ───────
  Future<bool> _tryInspectParcel(
    MapContentGestureContext gesture,
    double lat,
    double lon,
  ) async {
    if (!_parcelOverlayEnabled || _mapboxMap == null) {
      return false;
    }
    final layerIds = _parcelFillLayerIds;
    if (layerIds.isEmpty) {
      if (_liveParcelSourceIds.isNotEmpty) {
        return _inspectLiveParcelAt(lat, lon, quiet: true);
      }
      return false;
    }
    try {
      final features = await _mapboxMap!.queryRenderedFeatures(
        RenderedQueryGeometry.fromScreenCoordinate(gesture.touchPosition),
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
        var info = ParcelFeatureInfo.fromProperties(
          props,
          index: ParcelPackService.instance.cachedIndex,
        );
        if (info.region == 'ca-ns') {
          var land = await OfflineCrownLand.novaScotiaAt(lat, lon);
          if (!mounted) return false;
          land ??= await _loadedNovaScotiaLandAt(gesture);
          if (!mounted) return false;
          if (!_parcelOverlayEnabled) return true;
          info = ParcelFeatureInfo(
            pid: info.pid,
            acres: info.acres,
            owner: info.owner,
            ownerType: info.ownerType,
            address: info.address,
            county: info.county,
            region: info.region,
            source: info.source,
            license: info.license,
            regionHasOwner: info.regionHasOwner,
            isCrownLand: land == null || land.isOtherPublicLand
                ? null
                : land.isCrownLand,
            crownLandName: land?.isCrownLand == true ? land!.name : null,
            landStatusLabel: land?.isOtherPublicLand == true
                ? 'Public Land (${land!.name})'
                : null,
            ownerLookupHint: land?.isCrownLand == true
                ? null
                : LiveLandLayers.ownerLookupHint(
                    LiveLandRegion.ns,
                    pid: info.pid,
                  ),
            updatedDate: info.updatedDate,
          );
        } else if (info.region == 'ca-pe') {
          info = ParcelFeatureInfo(
            pid: info.pid,
            acres: info.acres,
            owner: info.owner,
            ownerType: info.ownerType,
            address: info.address,
            county: info.county,
            region: info.region,
            source: info.source,
            license: info.license,
            regionHasOwner: info.regionHasOwner,
            ownerLookupHint: LiveLandLayers.ownerLookupHint(
              LiveLandRegion.pe,
              pid: info.pid,
            ),
            updatedDate: info.updatedDate,
          );
        }
        _showParcelInfoSheet(info, lat: lat, lon: lon);
        return true;
      }
    } catch (e) {
      debugPrint('[ParcelOverlay] queryRenderedFeatures failed: $e');
    }
    if (_liveParcelSourceIds.isNotEmpty) {
      return _inspectLiveParcelAt(lat, lon, quiet: true);
    }
    return false;
  }

  /// Fallback when the offline land pack cannot be read: use the Crown land
  /// layer currently drawn on the map. A miss stays unknown because the
  /// overlay may be hidden or filtered.
  Future<OfflineCrownLandResult?> _loadedNovaScotiaLandAt(
    MapContentGestureContext gesture,
  ) async {
    final map = _mapboxMap;
    if (map == null || !_landOverlayEnabled) return null;
    final ids = [
      for (final id in _landPackIds)
        if (id.toLowerCase() == 'ca-ns') 'land-pack-$id-fill',
    ];
    if (ids.isEmpty) return null;
    try {
      final hits = await map.queryRenderedFeatures(
        RenderedQueryGeometry.fromScreenCoordinate(gesture.touchPosition),
        RenderedQueryOptions(layerIds: ids, filter: null),
      );
      for (final hit in hits) {
        final props = hit?.queriedFeature.feature['properties'];
        if (props is Map && props['manager'] == 'crown_land') {
          return const OfflineCrownLandResult(
            isCrownLand: true,
            name: 'Nova Scotia',
          );
        }
      }
    } catch (e) {
      debugPrint('[ParcelOverlay] land lookup failed: $e');
    }
    return null;
  }

  /// Queries live provincial ArcGIS parcel & Crown land services at [lat]/[lon]
  /// and opens [ParcelInfoSheet] with the result.
  /// Returns true when the parcel info sheet was opened.
  Future<bool> _inspectLiveParcelAt(
    double lat,
    double lon, {
    bool quiet = false,
  }) async {
    if (!mounted) return false;
    if (!quiet) {
      AppNotification.info(
        context,
        'Looking up parcel & land info...',
        duration: const Duration(seconds: 2),
      );
    }
    final res = await LiveLandIdentifyService.instance.identifyAt(lat, lon);
    if (!mounted) return false;
    if (res.errorMessage != null) {
      // A plain map tap falls through to the usual tap action instead.
      if (!quiet) {
        AppNotification.info(
          context,
          res.errorMessage!,
          duration: const Duration(seconds: 4),
        );
      }
      return false;
    }
    if (!res.hasHit) {
      if (!quiet) {
        AppNotification.info(
          context,
          'No parcel found at this spot (it may be on a road, water, or outside coverage).',
          duration: const Duration(seconds: 3),
        );
      }
      return false;
    }
    final info = ParcelFeatureInfo(
      pid: res.pid,
      acres: res.acres,
      region: res.region.regionTag,
      source: res.parcelSource,
      regionHasOwner: false,
      isCrownLand: res.isCrownLand,
      crownLandName: res.crownLandName,
      ownerLookupHint: res.ownerLookupHint,
      updatedDate: res.updatedDate,
    );
    _showParcelInfoSheet(info, lat: lat, lon: lon);
    return true;
  }

  void _showParcelInfoSheet(
    ParcelFeatureInfo info, {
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
      builder: (ctx) => ParcelInfoSheet(
        info: info,
        onDropWaypoint: () {
          Navigator.of(ctx).pop();
          _showPoiTypePicker(lat, lon);
        },
      ),
    );
  }
}

/// Decoded parcel attributes read directly from an offline vector tile.
class ParcelFeatureInfo {
  final String? pid;
  final double? acres;
  final String? owner;
  final String? ownerType;
  final String? address;
  final String? county;
  final String? region;
  final String? source;
  final String? license;
  final bool? regionHasOwner;
  final bool? isCrownLand;
  final String? crownLandName;
  final String? landStatusLabel;
  final String? ownerLookupHint;
  final String? updatedDate;

  const ParcelFeatureInfo({
    this.pid,
    this.acres,
    this.owner,
    this.ownerType,
    this.address,
    this.county,
    this.region,
    this.source,
    this.license,
    this.regionHasOwner,
    this.isCrownLand,
    this.crownLandName,
    this.landStatusLabel,
    this.ownerLookupHint,
    this.updatedDate,
  });

  factory ParcelFeatureInfo.fromProperties(
    Map<String, Object?> props, {
    ParcelIndex? index,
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

    final region = str('region');
    final meta = region != null ? index?.firstPackForRegion(region) : null;
    return ParcelFeatureInfo(
      pid: str('pid'),
      acres: numVal('acres'),
      owner: str('owner'),
      ownerType: str('owner_type'),
      address: str('address'),
      county: str('county'),
      region: region,
      source: meta?.source,
      license: meta?.license,
      regionHasOwner: meta?.hasOwner,
    );
  }

  /// Formatted acreage with metric equivalent (e.g. "42.50 ac (17.20 ha)").
  String? get acreageLabel {
    final a = acres;
    if (a == null || a <= 0) return null;
    final ha = a * 0.40468564224;
    return '${a.toStringAsFixed(2)} ac (${ha.toStringAsFixed(2)} ha)';
  }
}

/// Offline parcel detail sheet displayed when a user taps inside a parcel.
class ParcelInfoSheet extends StatelessWidget {
  final ParcelFeatureInfo info;
  final VoidCallback onDropWaypoint;

  const ParcelInfoSheet({
    super.key,
    required this.info,
    required this.onDropWaypoint,
  });

  @override
  Widget build(BuildContext context) {
    final regionBadge = info.region?.toUpperCase();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.grid_on,
                  color: Color(0xFFEF4444),
                  size: 20,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Property Parcel',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (regionBadge != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEF4444).withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: const Color(0xFFEF4444).withValues(alpha: 0.5),
                      ),
                    ),
                    child: Text(
                      regionBadge,
                      style: const TextStyle(
                        color: Color(0xFFFCA5A5),
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            if (info.owner != null)
              _row('Owner', info.owner!, emphasize: true),
            // PEI parcels carry only PID and area. The PEI land overlays are
            // protected and wildlife areas, not a complete ownership dataset.
            if (info.region == 'ca-pe')
              _row('Ownership', 'check GeoLinc Plus', emphasize: true)
            else if (info.landStatusLabel != null)
              _row('Land Status', info.landStatusLabel!, emphasize: true)
            else if (info.isCrownLand != null)
              _row(
                'Land Status',
                info.isCrownLand!
                    ? (info.crownLandName != null && info.crownLandName!.isNotEmpty
                          ? 'Crown Land (${info.crownLandName})'
                          : 'Crown / Public Land')
                    : 'Private Property (not Crown land)',
                emphasize: true,
              ),
            if (info.owner == null && info.ownerLookupHint != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  info.ownerLookupHint!,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              )
            else if (info.owner == null && info.regionHasOwner == false && info.isCrownLand != true)
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Text(
                  'Owner name is not published in open parcel data for this region.',
                  style: TextStyle(
                    color: Colors.white54,
                    fontSize: 12,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ),
            if (info.pid != null) _row('Parcel ID', info.pid!),
            if (info.acreageLabel != null)
              _row('Acreage', info.acreageLabel!),
            if (info.address != null) _row('Address', info.address!),
            if (info.ownerType != null) _row('Type', info.ownerType!),
            if (info.county != null) _row('County / Town', info.county!),
            if (info.source != null && info.source!.isNotEmpty) ...[
              const Divider(color: Colors.white12, height: 22),
              Text(
                'Source: ${info.source}${info.license != null && info.license!.isNotEmpty ? ' (${info.license})' : ''}',
                style: const TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ],
            const SizedBox(height: 6),
            if (info.updatedDate != null)
              _row('Updated', info.updatedDate!),
            const Text(
              'Approximate boundary for reference only — not a legal survey. Always verify boundaries on the ground and get landowner permission before entering private property.',
              style: TextStyle(color: Colors.white38, fontSize: 11, height: 1.35),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white24),
                  padding: const EdgeInsets.symmetric(vertical: 11),
                ),
                onPressed: onDropWaypoint,
                icon: const Icon(Icons.add_location_alt_outlined, size: 18),
                label: const Text('Drop Waypoint Here'),
              ),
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
            width: 110,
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
