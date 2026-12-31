part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Shaded relief (hillshade), lidar slope-angle, and US NAIP high-res aerial
/// overlays for [_MapScreenState].
extension _MapScreenTerrainOverlays on _MapScreenState {
  Future<void> _queueTerrainOverlayOp(Future<void> Function() op) {
    final run = _terrainOverlayQueue.then((_) => op());
    _terrainOverlayQueue = run.catchError((Object e) {
      debugPrint('[TerrainOverlays] layer op failed: $e');
    });
    return run;
  }

  /// Restores saved on/off choices for Shaded Relief (free), Slope Angle
  /// (Pro), and High-Res Aerial (Pro), then syncs them to the active style.
  Future<void> _restoreTerrainOverlayPreferences() {
    return () async {
      await (_terrainOverlayPrefRestore ??= () async {
        final results = await Future.wait<bool>([
          ReliefLayer.loadEnabled(),
          SlopeLayer.loadEnabled(),
          NaipImageryLayer.loadEnabled(),
        ]);
        if (!mounted) return;
        final isPro = context.read<SubscriptionCubit>().isPro;
        final wantRelief = results[0];
        final wantSlope = isPro && results[1];
        final wantNaip = isPro && results[2];
        var changed = false;
        if (wantRelief && !_reliefOverlayEnabled && !_reliefToggledByUser) {
          _reliefOverlayEnabled = true;
          changed = true;
        }
        if (wantSlope && !_slopeOverlayEnabled && !_slopeToggledByUser) {
          _slopeOverlayEnabled = true;
          changed = true;
        }
        if (wantNaip && !_naipOverlayEnabled && !_naipToggledByUser) {
          _naipOverlayEnabled = true;
          changed = true;
        }
        if (changed) setState(() {});
      }());
      await _syncAllTerrainOverlays();
    }();
  }

  Future<void> _syncAllTerrainOverlays() {
    return _queueTerrainOverlayOp(() async {
      final map = _mapboxMap;
      if (map == null || !mounted) return;
      await _applyNaipLayer(map.style);
      await _applyReliefLayer(map.style);
      await _applySlopeLayers(map.style);
    });
  }

  Future<void> _toggleReliefOverlay() async {
    _reliefToggledByUser = true;
    final enable = !_reliefOverlayEnabled;
    setState(() => _reliefOverlayEnabled = enable);
    unawaited(ReliefLayer.saveEnabled(enable));
    await _queueTerrainOverlayOp(() async {
      final map = _mapboxMap;
      if (map == null || !mounted) return;
      await _applyReliefLayer(map.style);
    });
  }

  Future<void> _toggleSlopeOverlay() async {
    _slopeToggledByUser = true;
    final enable = !_slopeOverlayEnabled;
    setState(() => _slopeOverlayEnabled = enable);
    unawaited(SlopeLayer.saveEnabled(enable));
    await _queueTerrainOverlayOp(() async {
      final map = _mapboxMap;
      if (map == null || !mounted) return;
      await _applySlopeLayers(map.style);
    });
  }

  Future<void> _toggleNaipOverlay() async {
    _naipToggledByUser = true;
    final enable = !_naipOverlayEnabled;
    setState(() => _naipOverlayEnabled = enable);
    unawaited(NaipImageryLayer.saveEnabled(enable));
    await _queueTerrainOverlayOp(() async {
      final map = _mapboxMap;
      if (map == null || !mounted) return;
      await _applyNaipLayer(map.style);
    });
  }

  Future<List<({String id, String type})>> _styleLayerOrder(
    StyleManager style,
  ) async {
    try {
      final infos = await style.getStyleLayers();
      return [
        for (final i in infos)
          if (i != null) (id: i.id, type: i.type),
      ];
    } catch (e) {
      debugPrint('[TerrainOverlays] could not list style layers: $e');
      return const [];
    }
  }

  Future<void> _addLayerBelow(
    StyleManager style,
    Layer layer,
    String? below,
  ) async {
    if (below != null && await style.styleLayerExists(below)) {
      await style.addLayerAt(layer, LayerPosition(below: below));
    } else {
      await style.addLayer(layer);
    }
  }

  // ── Shaded Relief (Hillshade) ───────────────────────────────────────────

  Future<void> _applyReliefLayer(StyleManager style) async {
    try {
      if (!_reliefOverlayEnabled) {
        await _removeReliefLayer(style);
        return;
      }
      if (!await style.styleSourceExists(ReliefLayer.sourceId)) {
        await style.addSource(
          RasterDemSource(
            id: ReliefLayer.sourceId,
            url: ReliefLayer.demTileset,
            tileSize: 514,
          ),
        );
      }
      if (await style.styleLayerExists(ReliefLayer.layerId)) return;
      final order = await _styleLayerOrder(style);
      final below = ReliefLayer.insertBelowLayerId(order);
      if (!_reliefOverlayEnabled) return;
      await _addLayerBelow(
        style,
        HillshadeLayer(
          id: ReliefLayer.layerId,
          sourceId: ReliefLayer.sourceId,
          hillshadeExaggeration: ReliefLayer.exaggeration,
          hillshadeIlluminationDirection: ReliefLayer.illuminationDirection,
          hillshadeIlluminationAnchor: HillshadeIlluminationAnchor.MAP,
          hillshadeShadowColor: ReliefLayer.shadowColor,
          hillshadeHighlightColor: ReliefLayer.highlightColor,
          hillshadeAccentColor: ReliefLayer.accentColor,
        ),
        below,
      );
      if (!_reliefOverlayEnabled) {
        await _removeReliefLayer(style);
      }
    } catch (e) {
      debugPrint('[TerrainOverlays] relief sync failed: $e');
    }
  }

  Future<void> _removeReliefLayer(StyleManager style) async {
    try {
      if (await style.styleLayerExists(ReliefLayer.layerId)) {
        await style.removeStyleLayer(ReliefLayer.layerId);
      }
    } catch (e) {
      debugPrint('[TerrainOverlays] remove relief layer: $e');
    }
    try {
      if (await style.styleSourceExists(ReliefLayer.sourceId)) {
        await style.removeStyleSource(ReliefLayer.sourceId);
      }
    } catch (e) {
      debugPrint('[TerrainOverlays] remove relief source: $e');
    }
  }

  // ── Lidar Slope Angle (USGS 3DEP + NRCan HRDEM) ─────────────────────────

  Future<void> _applySlopeLayers(StyleManager style) async {
    try {
      if (!_slopeOverlayEnabled) {
        await _removeSlopeLayers(style);
        return;
      }
      if (!await style.styleSourceExists(SlopeLayer.usgsSourceId)) {
        await style.addSource(
          RasterSource(
            id: SlopeLayer.usgsSourceId,
            tiles: const [SlopeLayer.usgsTileUrl],
            tileSize: 256,
            minzoom: SlopeLayer.minZoom,
            maxzoom: SlopeLayer.maxZoom,
            bounds: SlopeLayer.usgsBounds,
            attribution: SlopeLayer.attribution,
          ),
        );
      }
      if (!await style.styleSourceExists(SlopeLayer.nrcanSourceId)) {
        await style.addSource(
          RasterSource(
            id: SlopeLayer.nrcanSourceId,
            tiles: const [SlopeLayer.nrcanTileUrl],
            tileSize: 256,
            minzoom: SlopeLayer.minZoom,
            maxzoom: SlopeLayer.maxZoom,
            bounds: SlopeLayer.nrcanBounds,
            attribution: SlopeLayer.attribution,
          ),
        );
      }
      final hasUsgs = await style.styleLayerExists(SlopeLayer.usgsLayerId);
      final hasNrcan = await style.styleLayerExists(SlopeLayer.nrcanLayerId);
      if (hasUsgs && hasNrcan) return;
      if (hasUsgs || hasNrcan) {
        await _removeSlopeLayers(style, keepSources: true);
      }
      final order = await _styleLayerOrder(style);
      final below = SlopeLayer.insertBelowLayerId(order);
      if (!_slopeOverlayEnabled) return;
      await _addLayerBelow(
        style,
        RasterLayer(
          id: SlopeLayer.usgsLayerId,
          sourceId: SlopeLayer.usgsSourceId,
          minZoom: SlopeLayer.minZoom,
          rasterOpacity: SlopeLayer.usgsOpacity,
          rasterFadeDuration: 150,
        ),
        below,
      );
      if (!_slopeOverlayEnabled) {
        await _removeSlopeLayers(style);
        return;
      }
      await _addLayerBelow(
        style,
        RasterLayer(
          id: SlopeLayer.nrcanLayerId,
          sourceId: SlopeLayer.nrcanSourceId,
          minZoom: SlopeLayer.minZoom,
          rasterOpacity: SlopeLayer.nrcanOpacity,
          rasterFadeDuration: 150,
        ),
        below,
      );
      if (!_slopeOverlayEnabled) {
        await _removeSlopeLayers(style);
      }
    } catch (e) {
      debugPrint('[TerrainOverlays] slope sync failed: $e');
    }
  }

  Future<void> _removeSlopeLayers(
    StyleManager style, {
    bool keepSources = false,
  }) async {
    for (final id in SlopeLayer.layerIds.reversed) {
      try {
        if (await style.styleLayerExists(id)) {
          await style.removeStyleLayer(id);
        }
      } catch (e) {
        debugPrint('[TerrainOverlays] remove $id: $e');
      }
    }
    if (keepSources) return;
    for (final id in SlopeLayer.sourceIds) {
      try {
        if (await style.styleSourceExists(id)) {
          await style.removeStyleSource(id);
        }
      } catch (e) {
        debugPrint('[TerrainOverlays] remove source $id: $e');
      }
    }
  }

  // ── High-Res Aerial Imagery (US NAIP) ───────────────────────────────────

  Future<void> _applyNaipLayer(StyleManager style) async {
    try {
      if (!_naipOverlayEnabled) {
        await _removeNaipLayer(style);
        return;
      }
      if (!await style.styleSourceExists(NaipImageryLayer.sourceId)) {
        await style.addSource(
          RasterSource(
            id: NaipImageryLayer.sourceId,
            tiles: const [NaipImageryLayer.tileUrl],
            tileSize: 256,
            minzoom: NaipImageryLayer.minZoom,
            maxzoom: NaipImageryLayer.maxZoom,
            bounds: NaipImageryLayer.bounds,
            attribution: NaipImageryLayer.attribution,
          ),
        );
      }
      if (await style.styleLayerExists(NaipImageryLayer.layerId)) return;
      final order = await _styleLayerOrder(style);
      final below = NaipImageryLayer.insertBelowLayerId(order);
      if (!_naipOverlayEnabled) return;
      await _addLayerBelow(
        style,
        RasterLayer(
          id: NaipImageryLayer.layerId,
          sourceId: NaipImageryLayer.sourceId,
          minZoom: NaipImageryLayer.minZoom,
          rasterOpacity: 1.0,
          rasterFadeDuration: 150,
        ),
        below,
      );
      if (!_naipOverlayEnabled) {
        await _removeNaipLayer(style);
      }
    } catch (e) {
      debugPrint('[TerrainOverlays] NAIP sync failed: $e');
    }
  }

  Future<void> _removeNaipLayer(StyleManager style) async {
    try {
      if (await style.styleLayerExists(NaipImageryLayer.layerId)) {
        await style.removeStyleLayer(NaipImageryLayer.layerId);
      }
    } catch (e) {
      debugPrint('[TerrainOverlays] remove NAIP layer: $e');
    }
    try {
      if (await style.styleSourceExists(NaipImageryLayer.sourceId)) {
        await style.removeStyleSource(NaipImageryLayer.sourceId);
      }
    } catch (e) {
      debugPrint('[TerrainOverlays] remove NAIP source: $e');
    }
  }

  Widget _slopeLegendRow(
    String source,
    List<({String label, int color})> stops,
  ) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 70,
          child: Text(
            source,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        for (final stop in stops) ...[
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: Color(stop.color),
              borderRadius: BorderRadius.circular(2),
              border: Border.all(color: Colors.white24, width: 0.5),
            ),
          ),
          const SizedBox(width: 3),
          Text(
            stop.label,
            style: const TextStyle(color: Colors.white, fontSize: 10),
          ),
          const SizedBox(width: 6),
        ],
      ],
    );
  }

  /// Compact slope-angle legend chip displayed while Slope Angle is active.
  ///
  /// The USGS 3DEP and NRCan HRDEM slope maps use different colour ramps, so
  /// both are shown.
  Widget _slopeLegendChip() {
    return Container(
      key: const Key('slope-legend-chip'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white24),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _slopeLegendRow('USGS', SlopeLayer.usgsLegendStops),
          const SizedBox(height: 3),
          _slopeLegendRow('Canada lidar', SlopeLayer.nrcanLegendStops),
        ],
      ),
    );
  }
}
