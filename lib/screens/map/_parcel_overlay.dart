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
      debugPrint('[ParcelOverlay] pack ${pack.id} added');
    } catch (e) {
      debugPrint('[ParcelOverlay] ERROR adding pack ${pack.id}: $e');
    }
  }

  Future<void> _removeParcelOverlayLayers() async {
    if (_mapboxMap == null) return;
    for (final id in _parcelPackIds.toList()) {
      for (final layer in [_parcelLineId(id), _parcelFillId(id)]) {
        try {
          await _mapboxMap!.style.removeStyleLayer(layer);
        } catch (_) {}
      }
      try {
        await _mapboxMap!.style.removeStyleSource(_parcelSourceId(id));
      } catch (_) {}
    }
    _parcelPackIds.clear();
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

    final svc = ParcelPackService.instance;
    final res = await svc.ensurePacksForPoint(lat, lon);
    if (!mounted || !_parcelOverlayEnabled) return;

    if (res.result == LandEnsureResult.offline && !svc.offlineNoticeShown) {
      svc.offlineNoticeShown = true;
      AppNotification.info(
        context,
        "Property lines for this area will download next time you're online.",
        duration: const Duration(seconds: 4),
      );
    } else if (res.result == LandEnsureResult.noCoverage &&
        !_parcelNoCoverageNotified) {
      _parcelNoCoverageNotified = true;
      AppNotification.info(
        context,
        'No offline property line pack published for this area yet.',
        duration: const Duration(seconds: 4),
      );
    }
    for (final pack in res.packs) {
      await _addParcelPackLayer(pack);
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
      await _removeParcelOverlayLayers();
      setState(() => _parcelOverlayEnabled = false);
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
    if (!_parcelOverlayEnabled ||
        _mapboxMap == null ||
        _parcelPackIds.isEmpty) {
      return false;
    }
    final layerIds = _parcelFillLayerIds;
    if (layerIds.isEmpty) return false;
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
        final info = ParcelFeatureInfo.fromProperties(
          props,
          index: ParcelPackService.instance.cachedIndex,
        );
        _showParcelInfoSheet(info, lat: lat, lon: lon);
        return true;
      }
    } catch (e) {
      debugPrint('[ParcelOverlay] queryRenderedFeatures failed: $e');
    }
    return false;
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

  // ── Sidebar button ────────────────────────────────────────────────
  Widget _parcelOverlayButton({required bool isPro}) {
    return SizedBox(
      width: 44,
      height: 44,
      child: Tooltip(
        message: 'Property Lines',
        child: FloatingActionButton(
          heroTag: 'parcel_overlay',
          mini: true,
          backgroundColor: _parcelOverlayEnabled
              ? const Color(0xFFEF4444)
              : (isPro ? Colors.black87 : Colors.grey[800]!),
          onPressed: isPro
              ? _toggleParcelOverlay
              : () => _showUpgradeSheet(context),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Icon(
                Icons.grid_on,
                color: _parcelOverlayEnabled
                    ? Colors.white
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
              _row('Owner', info.owner!, emphasize: true)
            else if (info.regionHasOwner == false)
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
            const Text(
              'Approximate boundary for reference only — not a legal survey.',
              style: TextStyle(color: Colors.white38, fontSize: 11),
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
