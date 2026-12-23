part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Offline wildlife management unit / hunting zone overlay methods for
/// [_MapScreenState].
///
/// Data: regional PMTiles v3 packs built by `tools/build_hunting_units.py` and
/// hosted on the atlix-land-data GitHub Releases (`hunting-units-v1`),
/// downloaded on-demand for the viewport or saved offline regions and served
/// from the phone by [LandPackService]'s shared `127.0.0.1` loopback tile
/// server.
///
/// Rendering:
///   * Subtle amber `FillLayer` (`#F59E0B`, `fillOpacity: 0.08`, `minZoom: 4`)
///     so tapping inside any unit hits cleanly via `queryRenderedFeatures`.
///   * Crisp amber `LineLayer` (`#F59E0B`, `lineWidth: 2.0`, `minZoom: 4`)
///     visible over satellite imagery.
///   * `SymbolLayer` unit labels (`['get', 'unit']`, `minZoom: 6`) in bold
///     amber-white with dark halo for legibility.
extension _MapScreenHuntingUnitOverlay on _MapScreenState {
  static const int _huntingUnitColor = 0xFFF59E0B;
  static const double _huntingUnitMinZoom = 4.0;
  static const double _huntingUnitLabelMinZoom = 6.0;

  static String _huntingUnitSourceId(String id) => 'hunt-pack-$id-src';
  static String _huntingUnitFillId(String id) => 'hunt-pack-$id-fill';
  static String _huntingUnitLineId(String id) => 'hunt-pack-$id-line';
  static String _huntingUnitLabelId(String id) => 'hunt-pack-$id-label';

  List<String> get _huntingUnitFillLayerIds => [
    for (final id in _huntingUnitPackIds) _huntingUnitFillId(id),
  ];

  // ── Add / remove pack layers ──────────────────────────────────────
  Future<void> _addHuntingUnitOverlayLayers() async {
    if (_mapboxMap == null) return;
    final svc = HuntingUnitPackService.instance;
    await svc.loadInstalled();
    for (final pack in svc.installed) {
      await _addHuntingUnitPackLayer(pack);
    }
  }

  Future<void> _addHuntingUnitPackLayer(InstalledHuntingUnitPack pack) async {
    if (_mapboxMap == null || _huntingUnitPackIds.contains(pack.id)) return;
    if (!await LandPackService.instance.ensureServer()) {
      debugPrint('[HuntingUnitOverlay] tile server unavailable');
      return;
    }
    final h = pack.archive.header;
    final src = _huntingUnitSourceId(pack.id);
    try {
      await _mapboxMap!.style.addSource(
        VectorSource(
          id: src,
          tiles: [HuntingUnitPackService.instance.tileUrlTemplate(pack.id)],
          bounds: h.bounds,
          minzoom: h.minZoom.toDouble(),
          maxzoom: h.maxZoom.toDouble(),
        ),
      );
      _huntingUnitPackIds.add(pack.id);
      await _mapboxMap!.style.addLayer(
        FillLayer(
          id: _huntingUnitFillId(pack.id),
          sourceId: src,
          sourceLayer: kHuntingUnitSourceLayer,
          minZoom: _huntingUnitMinZoom,
          fillColor: _huntingUnitColor,
          fillOpacity: 0.08,
        ),
      );
      await _mapboxMap!.style.addLayer(
        LineLayer(
          id: _huntingUnitLineId(pack.id),
          sourceId: src,
          sourceLayer: kHuntingUnitSourceLayer,
          minZoom: _huntingUnitMinZoom,
          lineColor: _huntingUnitColor,
          lineWidth: 2.0,
          lineOpacity: 0.9,
        ),
      );
      await _mapboxMap!.style.addLayer(
        SymbolLayer(
          id: _huntingUnitLabelId(pack.id),
          sourceId: src,
          sourceLayer: kHuntingUnitSourceLayer,
          minZoom: _huntingUnitLabelMinZoom,
          textFieldExpression: ['get', 'unit'],
          textSize: 13,
          textColor: 0xFFFEF3C7,
          textHaloColor: 0xFF000000,
          textHaloWidth: 1.6,
          textAllowOverlap: false,
        ),
      );
      debugPrint('[HuntingUnitOverlay] pack ${pack.id} added');
    } catch (e) {
      debugPrint('[HuntingUnitOverlay] ERROR adding pack ${pack.id}: $e');
    }
  }

  Future<void> _removeHuntingUnitOverlayLayers() async {
    if (_mapboxMap == null) return;
    for (final id in _huntingUnitPackIds.toList()) {
      for (final layer in [
        _huntingUnitLabelId(id),
        _huntingUnitLineId(id),
        _huntingUnitFillId(id),
      ]) {
        try {
          await _mapboxMap!.style.removeStyleLayer(layer);
        } catch (_) {}
      }
      try {
        await _mapboxMap!.style.removeStyleSource(_huntingUnitSourceId(id));
      } catch (_) {}
    }
    _huntingUnitPackIds.clear();
  }

  // ── Viewport pack lookup ──────────────────────────────────────────
  Future<void> _ensureHuntingUnitsForView() async {
    if (!_huntingUnitOverlayEnabled || _mapboxMap == null) return;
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
    // packs that the viewport reaches.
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
    if (!mounted || !_huntingUnitOverlayEnabled) return;

    final svc = HuntingUnitPackService.instance;
    final res = await svc.ensurePacksForPoint(lat, lon, viewBounds: viewBounds);
    if (!mounted || !_huntingUnitOverlayEnabled) return;

    if (res.result == LandEnsureResult.offline && !svc.offlineNoticeShown) {
      svc.offlineNoticeShown = true;
      AppNotification.info(
        context,
        "Hunting units for this area will download next time you're online.",
        duration: const Duration(seconds: 4),
      );
    } else if (res.result == LandEnsureResult.noCoverage &&
        !_huntingUnitNoCoverageNotified) {
      _huntingUnitNoCoverageNotified = true;
      AppNotification.info(
        context,
        'No offline hunting unit pack published for this area yet.',
        duration: const Duration(seconds: 4),
      );
    }
    for (final pack in res.packs) {
      await _addHuntingUnitPackLayer(pack);
    }
  }

  void _onHuntingUnitMapIdle() {
    if (!_huntingUnitOverlayEnabled) return;
    _huntingUnitViewTimer?.cancel();
    _huntingUnitViewTimer = Timer(
      const Duration(milliseconds: 1200),
      _ensureHuntingUnitsForView,
    );
  }

  // ── Toggle overlay on/off ─────────────────────────────────────────
  Future<void> _toggleHuntingUnitOverlay() async {
    if (_huntingUnitOverlayEnabled) {
      _huntingUnitViewTimer?.cancel();
      await _removeHuntingUnitOverlayLayers();
      setState(() => _huntingUnitOverlayEnabled = false);
    } else {
      _huntingUnitNoCoverageNotified = false;
      await _addHuntingUnitOverlayLayers();
      if (!mounted) return;
      setState(() => _huntingUnitOverlayEnabled = true);
      _ensureHuntingUnitsForView();
    }
  }

  // ── Tap inspection (100% offline via queryRenderedFeatures) ───────
  Future<bool> _tryInspectHuntingUnit(
    MapContentGestureContext gesture,
    double lat,
    double lon,
  ) async {
    if (!_huntingUnitOverlayEnabled ||
        _mapboxMap == null ||
        _huntingUnitPackIds.isEmpty) {
      return false;
    }
    final layerIds = _huntingUnitFillLayerIds;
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
        final info = HuntingUnitFeatureInfo.fromProperties(
          props,
          index: HuntingUnitPackService.instance.cachedIndex,
        );
        _showHuntingUnitInfoSheet(info, lat: lat, lon: lon);
        return true;
      }
    } catch (e) {
      debugPrint('[HuntingUnitOverlay] queryRenderedFeatures failed: $e');
    }
    return false;
  }

  void _showHuntingUnitInfoSheet(
    HuntingUnitFeatureInfo info, {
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
      builder: (ctx) => HuntingUnitInfoSheet(
        info: info,
        onDropWaypoint: () {
          Navigator.of(ctx).pop();
          _showPoiTypePicker(lat, lon);
        },
      ),
    );
  }

  // ── Sidebar button ────────────────────────────────────────────────
  Widget _huntingUnitOverlayButton({required bool isPro}) {
    return SizedBox(
      width: 44,
      height: 44,
      child: Tooltip(
        message: 'Hunting Units',
        child: FloatingActionButton(
          heroTag: 'hunting_unit_overlay',
          mini: true,
          backgroundColor: _huntingUnitOverlayEnabled
              ? const Color(0xFFF59E0B)
              : (isPro ? Colors.black87 : Colors.grey[800]!),
          onPressed: isPro
              ? _toggleHuntingUnitOverlay
              : () => _showUpgradeSheet(context),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Icon(
                Icons.map_outlined,
                color: _huntingUnitOverlayEnabled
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
    );
  }
}

/// Parsed hunting-unit attributes from a vector tile feature's properties map.
class HuntingUnitFeatureInfo {
  final String? unit;
  final String? name;
  final String? kind;
  final String? agency;
  final String? province;
  final String? source;
  final String? license;
  final String? notice;

  const HuntingUnitFeatureInfo({
    this.unit,
    this.name,
    this.kind,
    this.agency,
    this.province,
    this.source,
    this.license,
    this.notice,
  });

  factory HuntingUnitFeatureInfo.fromProperties(
    Map<String, Object?> props, {
    HuntingUnitIndex? index,
  }) {
    String? str(String k) {
      final v = props[k];
      if (v == null) return null;
      final s = v.toString().trim();
      return s.isEmpty ? null : s;
    }

    final prov = str('prov');
    // Packs from before US states were added have no 'country' property and
    // are Canadian.
    final country = (str('country') ?? 'ca').toLowerCase();
    final regionKey = prov != null ? '$country-${prov.toLowerCase()}' : null;
    final meta = regionKey != null
        ? index?.firstPackForRegion(regionKey)
        : null;
    return HuntingUnitFeatureInfo(
      unit: str('unit'),
      name: str('name'),
      kind: str('kind'),
      agency: str('agency'),
      province: prov?.toUpperCase(),
      source: meta?.source,
      license: meta?.license,
      notice: meta?.notice,
    );
  }

  /// Display heading combining kind + unit number (e.g. "Wildlife Management Unit 65").
  String get heading {
    final k = kind ?? 'Hunting Unit';
    if (unit != null && unit!.isNotEmpty) return '$k $unit';
    return k;
  }
}

/// Offline hunting-unit detail sheet displayed when a user taps inside a unit.
class HuntingUnitInfoSheet extends StatelessWidget {
  final HuntingUnitFeatureInfo info;
  final VoidCallback onDropWaypoint;

  const HuntingUnitInfoSheet({
    super.key,
    required this.info,
    required this.onDropWaypoint,
  });

  @override
  Widget build(BuildContext context) {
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
                  Icons.map_outlined,
                  color: Color(0xFFF59E0B),
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    info.heading,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (info.province != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF59E0B).withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: const Color(0xFFF59E0B).withValues(alpha: 0.5),
                      ),
                    ),
                    child: Text(
                      info.province!,
                      style: const TextStyle(
                        color: Color(0xFFFDE68A),
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            if (info.unit != null) _row('Unit', info.unit!, emphasize: true),
            if (info.name != null) _row('Name', info.name!),
            if (info.kind != null) _row('Type', info.kind!),
            if (info.agency != null) _row('Agency', info.agency!),
            if ((info.source != null && info.source!.isNotEmpty) ||
                (info.notice != null && info.notice!.isNotEmpty)) ...[
              const Divider(color: Colors.white12, height: 22),
              if (info.source != null && info.source!.isNotEmpty)
                Text(
                  'Source: ${info.source}${info.license != null && info.license!.isNotEmpty ? ' (${info.license})' : ''}',
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
              if (info.notice != null && info.notice!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  info.notice!,
                  style: const TextStyle(color: Colors.white38, fontSize: 10),
                ),
              ],
            ],
            const SizedBox(height: 6),
            const Text(
              'Verify current season dates and boundaries with local wildlife regulations.',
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
            width: 90,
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
