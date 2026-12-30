part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Topographic contour-lines overlay for [_MapScreenState].
///
/// Data: Mapbox Terrain v2 vector tiles, source-layer `contour` (`ele` in
/// metres, `index`: 5 / 10 for index lines, -1 for the coastline).
///
/// Rendering (bottom to top):
///   * dark casing under every contour, so the lines read over bright
///     satellite imagery (snow, rock, sand);
///   * thin light lines for intermediate contours;
///   * bolder light lines for index contours (index 5 or 10);
///   * elevation labels along index contours, in the user's units.
///
/// The layers are inserted below the app's own layers and annotations so
/// waypoints, routes, tracks and overlays stay on top.
extension _MapScreenContours on _MapScreenState {
  static const int _contourLineColor = 0xFFFFF8E7; // warm white
  static const int _contourCasingColor = 0xFF1A1208; // dark brown-black

  Future<void> _queueContourOp(Future<void> Function() op) {
    final run = _contourLayerQueue.then((_) => op());
    _contourLayerQueue = run.catchError((Object e) {
      debugPrint('[Contours] layer op failed: $e');
    });
    return run;
  }

  Units _contourUnits() {
    try {
      return context.read<UnitsCubit>().state;
    } catch (_) {
      return Units.imperial;
    }
  }

  /// Loads the saved on/off choice and draws the contours if it was on.
  ///
  /// Also called from [_onStyleLoaded]: on a cold start the style can finish
  /// loading before the saved choice has been read, so the style-load pass
  /// waits for (or starts) this restore instead of checking the flag early.
  Future<void> _restoreContourPreference() {
    return () async {
      await (_contourPrefRestore ??= () async {
        final enabled = await ContourLayer.loadEnabled();
        if (!mounted) return;
        // Don't override a choice the user already made from the Layers menu.
        if (enabled && !_contourOverlayEnabled && !_contourToggledByUser) {
          setState(() => _contourOverlayEnabled = true);
        }
      }());
      // Every call (cold start, each style reload) re-applies the state.
      await _syncContourLayers();
    }();
  }

  /// Layers menu toggle.
  Future<void> _toggleContourOverlay() async {
    _contourToggledByUser = true;
    final enable = !_contourOverlayEnabled;
    setState(() => _contourOverlayEnabled = enable);
    unawaited(ContourLayer.saveEnabled(enable));
    await _syncContourLayers();
  }

  /// Makes the style match [_contourOverlayEnabled]. Safe to call from
  /// [_onStyleLoaded]; a style reload drops the source and layers.
  Future<void> _syncContourLayers() {
    return _queueContourOp(() async {
      final map = _mapboxMap;
      if (map == null || !mounted) return;
      try {
        if (_contourOverlayEnabled) {
          await _addContourLayers(map.style);
        } else {
          await _removeContourLayers(map.style);
        }
      } catch (e) {
        debugPrint('[Contours] sync failed: $e');
      }
    });
  }

  /// Units changed: relabel the index contours if they are on the map.
  Future<void> _refreshContourLabels() {
    return _queueContourOp(() async {
      final map = _mapboxMap;
      if (map == null || !mounted || !_contourOverlayEnabled) return;
      try {
        final style = map.style;
        if (!await style.styleLayerExists(ContourLayer.labelLayerId)) return;
        await style.setStyleLayerProperty(
          ContourLayer.labelLayerId,
          'text-field',
          ContourLayer.labelExpression(_contourUnits()),
        );
      } catch (e) {
        debugPrint('[Contours] relabel failed: $e');
      }
    });
  }

  Future<void> _addContourLayers(StyleManager style) async {
    if (!await style.styleSourceExists(ContourLayer.sourceId)) {
      await style.addSource(
        VectorSource(
          id: ContourLayer.sourceId,
          url: ContourLayer.contourTileset,
        ),
      );
    }

    // Already drawn (e.g. a units change or a repeated style event): just
    // make sure the labels use the current units.
    if (await style.styleLayerExists(ContourLayer.labelLayerId)) {
      await style.setStyleLayerProperty(
        ContourLayer.labelLayerId,
        'text-field',
        ContourLayer.labelExpression(_contourUnits()),
      );
      return;
    }
    // A partial earlier add: start clean.
    await _removeContourLayers(style, keepSource: true);

    final layers = <Layer>[
      LineLayer(
        id: ContourLayer.casingLayerId,
        sourceId: ContourLayer.sourceId,
        sourceLayer: ContourLayer.sourceLayer,
        minZoom: ContourLayer.minZoom,
        filter: ContourLayer.allContoursFilter,
        lineColor: _contourCasingColor,
        lineOpacity: 0.35,
        lineJoin: LineJoin.ROUND,
        lineWidthExpression: [
          'interpolate',
          ['linear'],
          ['zoom'],
          9,
          1.6,
          14,
          3.0,
        ],
      ),
      LineLayer(
        id: ContourLayer.minorLayerId,
        sourceId: ContourLayer.sourceId,
        sourceLayer: ContourLayer.sourceLayer,
        minZoom: 11.0,
        filter: ContourLayer.allContoursFilter,
        lineColor: _contourLineColor,
        lineOpacity: 0.7,
        lineJoin: LineJoin.ROUND,
        lineWidthExpression: [
          'interpolate',
          ['linear'],
          ['zoom'],
          11,
          0.6,
          15,
          1.0,
        ],
      ),
      LineLayer(
        id: ContourLayer.indexLayerId,
        sourceId: ContourLayer.sourceId,
        sourceLayer: ContourLayer.sourceLayer,
        minZoom: ContourLayer.minZoom,
        filter: ContourLayer.indexFilter,
        lineColor: _contourLineColor,
        lineOpacity: 0.95,
        lineJoin: LineJoin.ROUND,
        lineWidthExpression: [
          'interpolate',
          ['linear'],
          ['zoom'],
          9,
          1.2,
          15,
          2.0,
        ],
      ),
      SymbolLayer(
        id: ContourLayer.labelLayerId,
        sourceId: ContourLayer.sourceId,
        sourceLayer: ContourLayer.sourceLayer,
        minZoom: 10.0,
        filter: ContourLayer.indexFilter,
        symbolPlacement: SymbolPlacement.LINE,
        textFieldExpression: ContourLayer.labelExpression(_contourUnits()),
        textSize: 11.0,
        textColor: _contourLineColor,
        textHaloColor: _contourCasingColor,
        textHaloWidth: 1.5,
        textMaxAngle: 30,
        textAllowOverlap: false,
        symbolSpacing: 300,
      ),
    ];

    final below = await _contourInsertBelow(style);
    for (final layer in layers) {
      if (!_contourOverlayEnabled) break;
      if (below != null && await style.styleLayerExists(below)) {
        await style.addLayerAt(layer, LayerPosition(below: below));
      } else {
        await style.addLayer(layer);
      }
    }
    if (!_contourOverlayEnabled) {
      await _removeContourLayers(style);
    }
  }

  /// Lowest app / annotation layer in the style, or null.
  Future<String?> _contourInsertBelow(StyleManager style) async {
    try {
      final infos = await style.getStyleLayers();
      return ContourLayer.insertBelowLayerId([
        for (final i in infos)
          if (i != null) (id: i.id, type: i.type),
      ]);
    } catch (e) {
      debugPrint('[Contours] could not list style layers: $e');
      return null;
    }
  }

  Future<void> _removeContourLayers(
    StyleManager style, {
    bool keepSource = false,
  }) async {
    for (final id in ContourLayer.layerIds.reversed) {
      try {
        if (await style.styleLayerExists(id)) {
          await style.removeStyleLayer(id);
        }
      } catch (e) {
        debugPrint('[Contours] remove $id: $e');
      }
    }
    if (keepSource) return;
    try {
      if (await style.styleSourceExists(ContourLayer.sourceId)) {
        await style.removeStyleSource(ContourLayer.sourceId);
      }
    } catch (e) {
      debugPrint('[Contours] remove source: $e');
    }
  }
}
