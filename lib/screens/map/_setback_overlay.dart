part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Hunting setback (no-hunt zone) overlay methods for [_MapScreenState].
///
/// Data: per-state / per-province PMTiles packs built monthly from Overture
/// Maps buildings (see [SetbackPackService]), downloaded for the area in view,
/// kept on device for offline use and served by the shared loopback tile
/// server. Each pack's `setback_zone` layer holds concentric rings tagged
/// with `band_m` (metres); which rings are drawn, and in what colour, comes
/// from the jurisdiction's rules in [SetbackRules], so a law change never
/// needs a tile rebuild.
///
/// Fallback: while no pack is installed for the area, the legacy Mapbox
/// tileset (`SETBACK_TILESET_ID`, Nova Scotia only, `zone_type` property) is
/// shown if configured.
extension _MapScreenSetbackOverlay on _MapScreenState {
  // ── Source / layer IDs ──────────────────────────────────────────────
  static const _legacySourceId = 'setback-overlay-source';
  static const _legacyLayers = <(String, String)>[
    ('setback-fill-all-weapons', 'all_weapons'),
    ('setback-line-all-weapons', 'all_weapons'),
    ('setback-fill-rifle-slug', 'rifle_slug'),
    ('setback-line-rifle-slug', 'rifle_slug'),
  ];

  /// Max zones per jurisdiction we ever create layers for (removal sweep).
  static const _maxZones = 6;

  /// Hive key: data vintage the user last acknowledged in the warning.
  static const _disclaimerVintageKey = 'setback_disclaimer_vintage';

  static String _packSourceId(String id) => 'setback-pack-$id-src';
  static String _packFillId(String id, int i) => 'setback-pack-$id-fill-$i';
  static String _packLineId(String id, int i) => 'setback-pack-$id-line-$i';

  /// Rules region for a pack id (split packs such as `ca-on2` -> `ca-on`).
  static String _ruleRegionFor(String packId) =>
      packId.replaceAll(RegExp(r'\d+$'), '');

  String? get _setbackVintageLabel => _setbackManifest?.vintageLabel;

  // ── Pack layers ───────────────────────────────────────────────────
  Future<void> _addSetbackPackLayer(InstalledSetbackPack pack) async {
    if (_mapboxMap == null || _setbackPackIds.contains(pack.id)) return;
    if (!await LandPackService.instance.ensureServer()) {
      debugPrint('[SetbackOverlay] tile server unavailable');
      return;
    }
    final h = pack.archive.header;
    final rule = SetbackRules.forRegion(_ruleRegionFor(pack.id));
    final src = _packSourceId(pack.id);
    try {
      await _mapboxMap!.style.addSource(
        VectorSource(
          id: src,
          tiles: [SetbackPackService.instance.tileUrlTemplate(pack.id)],
          bounds: h.bounds,
          minzoom: h.minZoom.toDouble(),
          maxzoom: h.maxZoom.toDouble(),
        ),
      );
      _setbackPackIds.add(pack.id);
      final ranges = rule.bandRanges();
      for (var i = 0; i < ranges.length && i < _maxZones; i++) {
        final r = ranges[i];
        final filter = setbackBandFilter(r.lo, r.hi);
        await _mapboxMap!.style.addLayer(
          FillLayer(
            id: _packFillId(pack.id, i),
            sourceId: src,
            sourceLayer: kSetbackSourceLayer,
            fillColor: r.zone.color,
            fillOpacity: i == 0 ? 0.25 : 0.20,
          ),
        );
        await _mapboxMap!.style.setStyleLayerProperty(
          _packFillId(pack.id, i),
          'filter',
          filter,
        );
        await _mapboxMap!.style.addLayer(
          LineLayer(
            id: _packLineId(pack.id, i),
            sourceId: src,
            sourceLayer: kSetbackSourceLayer,
            lineColor: r.zone.color,
            lineWidth: 1.0,
            lineOpacity: i == 0 ? 0.6 : 0.5,
          ),
        );
        await _mapboxMap!.style.setStyleLayerProperty(
          _packLineId(pack.id, i),
          'filter',
          filter,
        );
      }
      // A real pack supersedes the legacy NS tileset.
      if (_setbackLegacyOn && _ruleRegionFor(pack.id) == 'ca-ns') {
        await _removeSetbackLegacyLayers();
      }
      debugPrint('[SetbackOverlay] pack ${pack.id} added (${rule.name})');
    } catch (e) {
      debugPrint('[SetbackOverlay] ERROR adding pack ${pack.id}: $e');
    }
  }

  // ── Legacy Mapbox tileset fallback ────────────────────────────────
  Future<void> _addSetbackLegacyLayers() async {
    final tilesetId = SetbackPackService.instance.legacyTilesetId;
    if (_mapboxMap == null || tilesetId.isEmpty || _setbackLegacyOn) return;
    try {
      await _mapboxMap!.style.addSource(
        VectorSource(id: _legacySourceId, url: 'mapbox://$tilesetId'),
      );
      _setbackLegacyOn = true;
      for (final (id, zone) in _legacyLayers) {
        final color = zone == 'all_weapons' ? kSetbackRed : kSetbackAmber;
        if (id.contains('-fill-')) {
          await _mapboxMap!.style.addLayer(
            FillLayer(
              id: id,
              sourceId: _legacySourceId,
              sourceLayer: kSetbackSourceLayer,
              fillColor: color,
              fillOpacity: zone == 'all_weapons' ? 0.25 : 0.20,
            ),
          );
        } else {
          await _mapboxMap!.style.addLayer(
            LineLayer(
              id: id,
              sourceId: _legacySourceId,
              sourceLayer: kSetbackSourceLayer,
              lineColor: color,
              lineWidth: 1.0,
              lineOpacity: 0.5,
            ),
          );
        }
        await _mapboxMap!.style.setStyleLayerProperty(id, 'filter', [
          '==',
          ['get', 'zone_type'],
          zone,
        ]);
      }
      debugPrint('[SetbackOverlay] legacy tileset mapbox://$tilesetId added');
    } catch (e) {
      debugPrint('[SetbackOverlay] ERROR adding legacy tileset: $e');
    }
  }

  Future<void> _removeSetbackLegacyLayers() async {
    if (_mapboxMap == null) return;
    for (final (id, _) in _legacyLayers) {
      try {
        await _mapboxMap!.style.removeStyleLayer(id);
      } catch (_) {}
    }
    try {
      await _mapboxMap!.style.removeStyleSource(_legacySourceId);
    } catch (_) {}
    _setbackLegacyOn = false;
  }

  // ── Add / remove everything ───────────────────────────────────────
  Future<void> _addSetbackOverlayLayers() async {
    if (_mapboxMap == null) return;
    final svc = SetbackPackService.instance;
    await svc.loadInstalled();
    for (final p in svc.installed) {
      await _addSetbackPackLayer(p);
    }
  }

  Future<void> _removeSetbackOverlayLayers() async {
    if (_mapboxMap == null) return;
    for (final id in _setbackPackIds.toList()) {
      for (var i = 0; i < _maxZones; i++) {
        for (final layer in [_packFillId(id, i), _packLineId(id, i)]) {
          try {
            await _mapboxMap!.style.removeStyleLayer(layer);
          } catch (_) {}
        }
      }
      try {
        await _mapboxMap!.style.removeStyleSource(_packSourceId(id));
      } catch (_) {}
    }
    _setbackPackIds.clear();
    await _removeSetbackLegacyLayers();
  }

  /// Fetches the pack for the area in view (camera centre, else GPS),
  /// shows it once ready, and updates the active region for the legend.
  Future<void> _ensureSetbackForView() async {
    if (!_setbackOverlayEnabled || _mapboxMap == null) return;
    double? lat, lon;
    try {
      final cam = await _mapboxMap!.getCameraState();
      lat = cam.center.coordinates.lat.toDouble();
      lon = cam.center.coordinates.lng.toDouble();
    } catch (_) {}
    lat ??= _effectiveLat;
    lon ??= _effectiveLon;
    if (lat == null || lon == null) return;
    final svc = SetbackPackService.instance;
    final res = await svc.ensurePackFor(lat, lon);
    if (!mounted || !_setbackOverlayEnabled) return;
    final pack = res.pack;
    if (pack != null) {
      await _addSetbackPackLayer(pack);
    } else if (res.id == 'ca-ns' || res.id == null) {
      // No pack (not published yet, or offline): legacy NS tileset if set.
      await _addSetbackLegacyLayers();
    }
    if (!mounted) return;
    final hasData = pack != null || (_setbackLegacyOn && res.id == 'ca-ns');
    setState(() {
      _setbackRegionId = res.id;
      _setbackManifest = svc.cachedManifest ?? _setbackManifest;
      _setbackNoData = res.id != null && !hasData;
    });
    if (res.result == LandEnsureResult.offline &&
        pack == null &&
        !svc.offlineNoticeShown) {
      svc.offlineNoticeShown = true;
      AppNotification.info(
        context,
        "Setback zones for this area will appear next time you're online.",
        duration: const Duration(seconds: 4),
      );
    }
  }

  void _onSetbackMapIdle() {
    if (!_setbackOverlayEnabled) return;
    _setbackViewTimer?.cancel();
    _setbackViewTimer = Timer(
      const Duration(milliseconds: 1200),
      _ensureSetbackForView,
    );
  }

  // ── Toggle overlay on/off ─────────────────────────────────────────
  Future<void> _toggleSetbackOverlay() async {
    if (_setbackOverlayEnabled) {
      _setbackViewTimer?.cancel();
      await _removeSetbackOverlayLayers();
      setState(() => _setbackOverlayEnabled = false);
      return;
    }
    // Building-data vintage from the hosted manifest (cached copy offline).
    SetbackManifest? manifest;
    try {
      manifest = await SetbackPackService.instance.manifest().timeout(
        const Duration(seconds: 6),
      );
    } catch (_) {
      manifest = SetbackPackService.instance.cachedManifest;
    }
    if (!mounted) return;
    _setbackManifest = manifest ?? _setbackManifest;
    final vintage = _setbackVintageLabel;
    final attribution =
        _setbackManifest?.attribution ?? SetbackManifest.defaultAttribution;

    // Full warning the first time and again whenever the data is refreshed;
    // a short reminder otherwise.
    final box = await Hive.openBox('settings');
    final ackKey = _setbackManifest?.dataVintage ?? 'none';
    final acked = box.get(_disclaimerVintageKey) as String?;
    if (!mounted) return;
    if (acked != ackKey) {
      final confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => SetbackWarningDialog(
          vintageLabel: vintage,
          attribution: attribution,
        ),
      );
      if (confirmed != true) return;
      await box.put(_disclaimerVintageKey, ackKey);
    } else if (mounted) {
      AppNotification.info(
        context,
        'Building data: ${vintage ?? 'date unknown'}. New or unmapped '
        'buildings may be missing; verify your surroundings.',
        duration: const Duration(seconds: 4),
      );
    }

    await _addSetbackOverlayLayers();
    if (!mounted) return;
    setState(() => _setbackOverlayEnabled = true);
    _ensureSetbackForView();
  }

  // ── Sidebar button ────────────────────────────────────────────────
  Widget _setbackOverlayButton({required bool isPro}) {
    return SizedBox(
      width: 44,
      height: 44,
      child: FloatingActionButton(
        heroTag: 'setback_overlay',
        mini: true,
        backgroundColor: _setbackOverlayEnabled
            ? Colors.redAccent
            : (isPro ? Colors.black87 : Colors.grey[800]!),
        onPressed: isPro
            ? _toggleSetbackOverlay
            : () => _showUpgradeSheet(context),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(
              Icons.shield,
              color: _setbackOverlayEnabled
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
    );
  }

  // ── Map legend (visible when overlay is active) ───────────────────
  Widget _setbackLegend() {
    final regionId = _setbackRegionId;
    final usingLegacy = _setbackLegacyOn && !_setbackPackIds.contains('ca-ns');
    return SetbackLegend(
      rule: SetbackRules.forRegion(regionId),
      vintageLabel: usingLegacy ? '2019 (legacy)' : _setbackVintageLabel,
      noData: _setbackNoData,
    );
  }
}

/// Warning shown when the setback overlay is turned on.
class SetbackWarningDialog extends StatelessWidget {
  final String? vintageLabel;
  final String attribution;

  const SetbackWarningDialog({
    super.key,
    required this.vintageLabel,
    this.attribution = SetbackManifest.defaultAttribution,
  });

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Colors.grey[900],
      title: const Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: Colors.orangeAccent),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Setback zones are a guide',
              style: TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Building data: ${vintageLabel ?? 'date unknown'}',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Newly built or unmapped dwellings and other structures may not '
              'appear, and zones are approximate. You are always responsible '
              'for verifying your surroundings and following local, '
              'provincial and state hunting regulations.',
              style: TextStyle(color: Colors.white70, height: 1.4),
            ),
            const SizedBox(height: 10),
            Text(
              attribution,
              style: const TextStyle(color: Colors.white38, fontSize: 11),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel', style: TextStyle(color: Colors.white54)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text(
            'I Understand',
            style: TextStyle(color: Colors.orangeAccent),
          ),
        ),
      ],
    );
  }
}

/// Legend for the active region's setback rules.
class SetbackLegend extends StatelessWidget {
  final SetbackRule rule;
  final String? vintageLabel;
  final bool noData;

  const SetbackLegend({
    super.key,
    required this.rule,
    this.vintageLabel,
    this.noData = false,
  });

  @override
  Widget build(BuildContext context) {
    final note = rule.verified
        ? null
        : rule.isFallback
        ? 'General guide: check local regulations'
        : 'Unverified: check local regulations';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      constraints: const BoxConstraints(maxWidth: 240),
      decoration: BoxDecoration(
        color: Colors.black87,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Setback Zones · ${rule.name}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          for (final row in rule.legendRows()) ...[
            _row(Color(row.color), row.label),
            const SizedBox(height: 4),
          ],
          if (note != null)
            Text(
              note,
              style: const TextStyle(color: Colors.orangeAccent, fontSize: 10),
            ),
          if (noData)
            const Text(
              'No setback data for this area yet',
              style: TextStyle(color: Colors.white54, fontSize: 10),
            ),
          if (vintageLabel != null)
            Text(
              'Building data: $vintageLabel',
              style: const TextStyle(color: Colors.white38, fontSize: 10),
            ),
        ],
      ),
    );
  }

  Widget _row(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.5),
            border: Border.all(color: color, width: 1.5),
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            style: const TextStyle(color: Colors.white70, fontSize: 11),
          ),
        ),
      ],
    );
  }
}
