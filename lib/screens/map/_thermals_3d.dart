part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Thermals and the wind overlay drawn as Mapbox style layers, which Mapbox
/// drapes on 3D terrain and clips at the horizon. Used whenever the map is
/// pitched or 3D terrain is on; the flat 2D Canvas overlays are used
/// otherwise (see [thermalUsesTerrainLayers]).
extension _MapScreenThermals3D on _MapScreenState {
  static const _t3dSource = 'atlix-thermal3d-src';
  static const _w3dSource = 'atlix-wind3d-src';
  static const _t3dKinds = ['rising', 'falling', 'switching', 'wind'];
  static const _t3dBuckets = 3;

  static String _t3dFlowLayer(String kind, int bucket) =>
      'atlix-thermal3d-flow-$kind-$bucket';
  static String _t3dArrowLayer(String kind) => 'atlix-thermal3d-arrow-$kind';
  static String _w3dLayer(int bucket) => 'atlix-wind3d-flow-$bucket';

  static const Map<String, List<int>> _t3dRgb = {
    'rising': [255, 152, 0],
    'falling': [56, 189, 248],
    'switching': [192, 132, 252],
    'wind': [248, 250, 252],
  };

  static const List<double> _t3dBucketOpacity = [0.7, 0.88, 1.0];

  bool get _windOverlayOn => _windEnabled && _windField != null;

  /// Recomputes whether the draped (3D) rendering should be used and
  /// adds, updates or removes the style layers to match.
  void _syncDrapedFlowMode() {
    if (!mounted) return;
    final want = thermalUsesTerrainLayers(
      pitchDeg: _thermalCamera.value.pitchDeg,
      terrain3d: _is3DEnabled,
      currentlyDraped: _drapedFlowActive,
    );
    if (want != _drapedFlowActive) {
      setState(() => _drapedFlowActive = want);
      // The thermal field is sized for the view it was built in: the flat
      // view's field only covers the middle of a pitched view, and the
      // pitched field spreads 2D streaks thin. Rebuild it for the new mode.
      _rebuildThermalFieldForDrapedSwitch();
      if (want) _scheduleDrapedVisibleGroundCheck();
    }
    unawaited(_syncDrapedFlowLayers());
  }

  /// Rebuilds the thermal field after switching between the flat Canvas
  /// overlay and the terrain-draped layers.
  void _rebuildThermalFieldForDrapedSwitch() {
    if (!_thermalsEnabled || !mounted || _mapboxMap == null) return;
    _thermalVisibleMissKey = null;
    _thermalRebuildPending = true;
    _scheduleThermalRebuild(immediate: true);
  }

  /// Ground the current camera shows, as [minMx, maxMx, minMy, maxMy] in
  /// normalized Mercator, or null if it cannot be read.
  Future<List<double>?> _drapedVisibleGroundBounds() async {
    final map = _mapboxMap;
    if (map == null) return null;
    try {
      final cam = await map.getCameraState();
      final vb = await map.coordinateBoundsForCamera(
        CameraOptions(
          center: cam.center,
          zoom: cam.zoom,
          bearing: cam.bearing,
          pitch: cam.pitch,
          padding: cam.padding,
        ),
      );
      final sw = vb.southwest.coordinates;
      final ne = vb.northeast.coordinates;
      final x0 = lonToMercatorX(sw.lng.toDouble());
      final x1 = lonToMercatorX(ne.lng.toDouble());
      final y0 = latToMercatorY(ne.lat.toDouble());
      final y1 = latToMercatorY(sw.lat.toDouble());
      if (![x0, x1, y0, y1].every((v) => v.isFinite)) return null;
      return [math.min(x0, x1), math.max(x0, x1), math.min(y0, y1), math.max(y0, y1)];
    } catch (e) {
      debugPrint('[Thermals3D] visible bounds failed: $e');
      return null;
    }
  }

  /// Camera moves (including a programmatic tilt) do not always end in a
  /// map-idle event, so while draped, check shortly after the camera stops
  /// changing whether the visible ground still fits in the thermal field.
  void _scheduleDrapedVisibleGroundCheck() {
    if (!_drapedFlowActive || !_thermalsEnabled) return;
    _drapedVisibleCheckTimer?.cancel();
    _drapedVisibleCheckTimer = Timer(const Duration(milliseconds: 700), () {
      _drapedVisibleCheckTimer = null;
      unawaited(_rebuildThermalFieldIfVisibleGroundMissed());
    });
  }

  /// On camera idle while draped: if the ground the pitched camera shows
  /// reaches past the current thermal field (for example the switch to 3D
  /// happened before the tilt finished), rebuild the field for this view.
  Future<void> _rebuildThermalFieldIfVisibleGroundMissed() async {
    final map = _mapboxMap;
    if (map == null || !_drapedFlowActive || !_thermalsEnabled || !mounted) {
      return;
    }
    final field = _thermalField;
    if (field == null) return;
    if (_thermalRebuildPending || (_thermalRebuildTimer?.isActive ?? false)) {
      return;
    }
    try {
      final cam = await map.getCameraState();
      final vb = await map.coordinateBoundsForCamera(
        CameraOptions(
          center: cam.center,
          zoom: cam.zoom,
          bearing: cam.bearing,
          pitch: cam.pitch,
          padding: cam.padding,
        ),
      );
      if (!mounted || !_drapedFlowActive || !_thermalsEnabled) return;
      final current = _thermalField;
      if (current == null || !identical(current, field)) return;
      final sw = vb.southwest.coordinates;
      final ne = vb.northeast.coordinates;
      final misses = thermalFieldMissesVisibleGround(
        fieldMinMx: field.minMx,
        fieldMaxMx: field.minMx + field.stepMx * (field.nx - 1),
        fieldMinMy: field.minMy,
        fieldMaxMy: field.minMy + field.stepMy * (field.ny - 1),
        visMinMx: lonToMercatorX(sw.lng.toDouble()),
        visMaxMx: lonToMercatorX(ne.lng.toDouble()),
        visMinMy: latToMercatorY(ne.lat.toDouble()),
        visMaxMy: latToMercatorY(sw.lat.toDouble()),
      );
      if (!misses) return;
      // Only try once per camera position, so a view whose visible ground
      // stays larger than any field we can build does not rebuild forever.
      final key =
          '${cam.center.coordinates.lat.toStringAsFixed(5)},'
          '${cam.center.coordinates.lng.toStringAsFixed(5)},'
          '${cam.zoom.toStringAsFixed(3)},'
          '${cam.bearing.toStringAsFixed(1)},'
          '${cam.pitch.toStringAsFixed(1)},$_is3DEnabled';
      if (_thermalVisibleMissKey == key) return;
      _thermalVisibleMissKey = key;
      _thermalRebuildPending = true;
      _scheduleThermalRebuild(immediate: true);
    } catch (e) {
      debugPrint('[Thermals3D] visible ground check failed: $e');
    }
  }

  Future<void> _syncDrapedFlowLayers() async {
    if (_drapedSyncRunning) {
      _drapedSyncAgain = true;
      return;
    }
    _drapedSyncRunning = true;
    try {
      do {
        _drapedSyncAgain = false;
        await _applyDrapedFlowLayers();
      } while (_drapedSyncAgain);
    } finally {
      _drapedSyncRunning = false;
    }
  }

  Future<void> _applyDrapedFlowLayers() async {
    final map = _mapboxMap;
    if (map == null) return;
    final style = map.style;
    final plan = drapedLayerPlan(
      drapedActive: _drapedFlowActive,
      mode: _thermalDisplayMode,
      hasThermalField: _thermalField != null,
      zoom: _thermalCamera.value.zoom,
      windOverlayOn: _windOverlayOn,
    );
    final thermalsWanted = plan.thermals;
    final windWanted = plan.wind;
    try {
      if (thermalsWanted || windWanted) {
        await _refreshDrapedVisibleGround(map);
      }
      if (thermalsWanted) {
        await _ensureThermal3dLayers(style);
        await _pushThermal3dData(style);
      } else {
        await _removeLayersAndSource(style, _thermal3dLayerIds, _t3dSource);
      }
      if (windWanted) {
        await _ensureWind3dLayers(style);
        await _pushWind3dData(style, resetBounds: true);
      } else {
        await _removeLayersAndSource(style, _wind3dLayerIds, _w3dSource);
      }
    } catch (e) {
      debugPrint('[Thermals3D] sync failed: $e');
    }
    _syncDrapedFlowTimer();
  }

  List<String> get _thermal3dLayerIds => [
    for (final k in _t3dKinds)
      for (int b = 0; b < _t3dBuckets; b++) _t3dFlowLayer(k, b),
    for (final k in _t3dKinds) _t3dArrowLayer(k),
  ];

  List<String> get _wind3dLayerIds => [
    for (int b = 0; b < _t3dBuckets; b++) _w3dLayer(b),
  ];

  Future<void> _removeLayersAndSource(
    StyleManager style,
    List<String> layerIds,
    String sourceId,
  ) async {
    for (final id in layerIds) {
      if (await style.styleLayerExists(id)) {
        await style.removeStyleLayer(id);
      }
    }
    if (await style.styleSourceExists(sourceId)) {
      await style.removeStyleSource(sourceId);
    }
  }

  List<Object> _bucketFilter(String? kind, int bucket) {
    final f = <Object>['all'];
    if (kind != null) {
      f.add(['==', ['get', 'k'], kind]);
    }
    if (bucket == 0) {
      f.add(['<', ['get', 'a'], 0.35]);
    } else if (bucket == 1) {
      f.add(['all', ['>=', ['get', 'a'], 0.35], ['<', ['get', 'a'], 0.7]]);
    } else {
      f.add(['>=', ['get', 'a'], 0.7]);
    }
    return f;
  }

  /// Line width in px, about [base] at zoom 13, growing to ~5 px zoomed in.
  static List<Object> _t3dWidth(double base) => [
    'interpolate',
    ['linear'],
    ['zoom'],
    11,
    base * 0.75,
    13,
    base,
    16,
    base * 1.5,
  ];


  Future<void> _ensureThermal3dLayers(StyleManager style) async {
    if (!await style.styleSourceExists(_t3dSource)) {
      await style.addSource(
        GeoJsonSource(
          id: _t3dSource,
          data: kEmptyFeatureCollection,
          lineMetrics: true,
        ),
      );
    }
    for (final k in _t3dKinds) {
      final rgb = _t3dRgb[k]!;
      for (int b = 0; b < _t3dBuckets; b++) {
        final id = _t3dFlowLayer(k, b);
        if (await style.styleLayerExists(id)) continue;
        final op = _t3dBucketOpacity[b];
        await style.addLayer(
          LineLayer(
            id: id,
            sourceId: _t3dSource,
            filter: _bucketFilter(k, b),
            lineCap: LineCap.ROUND,
            lineJoin: LineJoin.ROUND,
            lineWidthExpression: _t3dWidth(k == 'wind' ? 2.6 : 3.2),
            // Solid colour: always renders, unlike line-gradient when the
            // source has no line metrics. Per-streak fading comes from the
            // opacity buckets.
            lineColor: (0xFF << 24) | (rgb[0] << 16) | (rgb[1] << 8) | rgb[2],
            lineOpacity: op,
          ),
        );
      }
      final aid = _t3dArrowLayer(k);
      if (!await style.styleLayerExists(aid)) {
        await style.addLayer(
          LineLayer(
            id: aid,
            sourceId: _t3dSource,
            filter: ['==', ['get', 'k'], k],
            lineCap: LineCap.ROUND,
            lineJoin: LineJoin.ROUND,
            lineWidthExpression: _t3dWidth(2.6),
            lineColor: (0xFF << 24) | (rgb[0] << 16) | (rgb[1] << 8) | rgb[2],
            lineOpacity: 0.9,
          ),
        );
      }
    }
  }

  Future<void> _ensureWind3dLayers(StyleManager style) async {
    if (!await style.styleSourceExists(_w3dSource)) {
      await style.addSource(
        GeoJsonSource(
          id: _w3dSource,
          data: kEmptyFeatureCollection,
          lineMetrics: true,
        ),
      );
    }
    const rgb = [248, 250, 252];
    for (int b = 0; b < _t3dBuckets; b++) {
      final id = _w3dLayer(b);
      if (await style.styleLayerExists(id)) continue;
      final op = _t3dBucketOpacity[b];
      await style.addLayer(
        LineLayer(
          id: id,
          sourceId: _w3dSource,
          filter: _bucketFilter(null, b),
          lineCap: LineCap.ROUND,
          lineJoin: LineJoin.ROUND,
          lineWidthExpression: _t3dWidth(3.0),
          lineColor: (0xFF << 24) | (rgb[0] << 16) | (rgb[1] << 8) | rgb[2],
          lineOpacity: op,
        ),
      );
    }
  }

  /// Adds the opacity bucket to each feature (property b is not needed;
  /// the bucket is derived from a in the filter).
  Future<void> _pushThermal3dData(StyleManager style) async {
    final field = _thermalField;
    if (field == null) return;
    final cam = _thermalCamera.value;
    final arrows = _thermalDisplayMode == ThermalDisplayMode.arrows;
    final String data;
    if (arrows) {
      data = _thermal3dFlow.arrowsGeoJson(field, cam.zoom);
    } else {
      // Flow is anchored to the Arrows grid, not free particles, so the
      // streaks cover the same ground Arrows does from near to the horizon.
      data = _thermal3dFlow.gridFlowGeoJson(
        field,
        cam.zoom,
        zoomAlpha: ThermalModel.zoomOpacity(cam.zoom),
      );
    }
    if (!await style.styleSourceExists(_t3dSource)) return;
    await style.setStyleSourceProperty(_t3dSource, 'data', data);
    // Show only the layers for the current mode.
    for (final k in _t3dKinds) {
      for (int b = 0; b < _t3dBuckets; b++) {
        final id = _t3dFlowLayer(k, b);
        if (await style.styleLayerExists(id)) {
          await style.setStyleLayerProperty(
            id,
            'visibility',
            arrows ? 'none' : 'visible',
          );
        }
      }
      final aid = _t3dArrowLayer(k);
      if (await style.styleLayerExists(aid)) {
        await style.setStyleLayerProperty(
          aid,
          'visibility',
          arrows ? 'visible' : 'none',
        );
      }
    }
  }

  void _updateDrapedWindBounds() {
    final cam = _thermalCamera.value;
    final size = MediaQuery.maybeOf(context)?.size ?? const Size(390, 844);
    final scale = thermalCoverageScale(cam.pitchDeg, _is3DEnabled);
    final wp = cam.worldPx;
    final halfW = size.width / 2 / wp * scale;
    final halfH = size.height / 2 / wp * scale;
    _wind3dFlow.setBounds(
      (cam.centerMx - halfW).clamp(0.0, 1.0),
      (cam.centerMx + halfW).clamp(0.0, 1.0),
      (cam.centerMy - halfH).clamp(0.0, 1.0),
      (cam.centerMy + halfH).clamp(0.0, 1.0),
    );
  }

  Future<void> _pushWind3dData(
    StyleManager style, {
    bool resetBounds = false,
  }) async {
    final field = _windField;
    if (field == null) return;
    final cam = _thermalCamera.value;
    if (resetBounds) _updateDrapedWindBounds();
    final windBase = LowPowerPrefs.instance.enabled ? 260 : 520;
    _wind3dFlow.ensure(
      drapedParticleCount(
        baseCount: windBase,
        areaRatio: _drapedVisibleAreaRatio,
        maxCount: LowPowerPrefs.instance.enabled ? 500 : 1000,
      ),
    );
    final w = field.getWind(cam.centerLat, cam.centerLon);
    final data = _wind3dFlow.geoJson(
      zoom: cam.zoom,
      speedKmh: w.speedKmh,
      towardsDeg: w.towardsDeg,
      opacity: _savedWindOpacity,
    );
    if (!await style.styleSourceExists(_w3dSource)) return;
    await style.setStyleSourceProperty(_w3dSource, 'data', data);
  }

  bool get _drapedAnimating {
    if (!_drapedFlowActive || !_appResumed) return false;
    final thermalsFlow =
        _thermalsEnabled &&
        _thermalDisplayMode == ThermalDisplayMode.animated &&
        _thermalField != null;
    return thermalsFlow || _windOverlayOn;
  }

  void _syncDrapedFlowTimer() {
    if (_drapedAnimating) {
      _drapedFlowTimer ??= Timer.periodic(
        const Duration(milliseconds: 110), // ~9 fps
        (_) => unawaited(_tickDrapedFlow()),
      );
    } else {
      _drapedFlowTimer?.cancel();
      _drapedFlowTimer = null;
      _drapedLastTick = null;
    }
  }

  Future<void> _tickDrapedFlow() async {
    final map = _mapboxMap;
    if (map == null || !_drapedAnimating) {
      _syncDrapedFlowTimer();
      return;
    }
    if (_drapedTickBusy) return;
    _drapedTickBusy = true;
    try {
      final now = DateTime.now();
      final last = _drapedLastTick;
      final dt = last == null
          ? 0.08
          : (now.difference(last).inMicroseconds / 1e6).clamp(0.0, 0.3);
      _drapedLastTick = now;
      final style = map.style;
      final cam = _thermalCamera.value;
      final field = _thermalField;
      if (_thermalsEnabled &&
          _thermalDisplayMode == ThermalDisplayMode.animated &&
          field != null) {
        _thermal3dFlow.stepGridFlow(dt);
        final data = _thermal3dFlow.gridFlowGeoJson(
          field,
          cam.zoom,
          zoomAlpha: ThermalModel.zoomOpacity(cam.zoom),
        );
        if (await style.styleSourceExists(_t3dSource)) {
          await style.setStyleSourceProperty(_t3dSource, 'data', data);
        }
      }
      final wf = _windField;
      if (_windOverlayOn && wf != null) {
        _updateDrapedWindBounds();
        final w = wf.getWind(cam.centerLat, cam.centerLon);
        _wind3dFlow.step(dt, cam.zoom, w.speedKmh, w.towardsDeg);
        await _pushWind3dData(style);
      }
    } catch (e) {
      debugPrint('[Thermals3D] tick failed: $e');
    } finally {
      _drapedTickBusy = false;
    }
  }

  /// Camera frames while thermals are off but the wind overlay is on still
  /// need the pitch / centre, which [_onThermalsCameraChanged] skips then.
  void _onDrapedFlowCameraChanged(CameraChangedEventData e) {
    final cam = e.cameraState;
    if (!_thermalsEnabled) {
      _thermalCamera.value = ThermalCamera(
        centerLat: cam.center.coordinates.lat.toDouble(),
        centerLon: cam.center.coordinates.lng.toDouble(),
        zoom: cam.zoom,
        bearingDeg: cam.bearing,
        pitchDeg: cam.pitch,
      );
    }
    if (!_thermalsEnabled && !_windOverlayOn && !_drapedFlowActive) return;
    final draped = thermalUsesTerrainLayers(
      pitchDeg: cam.pitch,
      terrain3d: _is3DEnabled,
      currentlyDraped: _drapedFlowActive,
    );
    if (draped != _drapedFlowActive) _syncDrapedFlowMode();
    if (_drapedFlowActive) _scheduleDrapedVisibleGroundCheck();
  }

  /// Style reloads drop custom sources and layers: re-add them if needed.
  void _restoreDrapedFlowAfterStyleLoad() {
    if (_drapedFlowActive) unawaited(_syncDrapedFlowLayers());
  }

  /// Visible ground rectangle (normalized Mercator) and its area relative
  /// to the flat viewport, from the map's own camera bounds so pitch and
  /// terrain are accounted for.
  Future<void> _refreshDrapedVisibleGround(MapboxMap map) async {
    try {
      final cam = await map.getCameraState();
      final vb = await map.coordinateBoundsForCamera(
        CameraOptions(
          center: cam.center,
          zoom: cam.zoom,
          bearing: cam.bearing,
          pitch: cam.pitch,
          padding: cam.padding,
        ),
      );
      final sw = vb.southwest.coordinates;
      final ne = vb.northeast.coordinates;
      final x0 = lonToMercatorX(sw.lng.toDouble());
      final x1 = lonToMercatorX(ne.lng.toDouble());
      final y0 = latToMercatorY(ne.lat.toDouble());
      final y1 = latToMercatorY(sw.lat.toDouble());
      if (![x0, x1, y0, y1].every((v) => v.isFinite)) return;
      _thermal3dFlow.setSpawnBounds(x0, x1, y0, y1);
      final size = mounted
          ? (MediaQuery.maybeOf(context)?.size ?? const Size(390, 844))
          : const Size(390, 844);
      final flatArea =
          (size.width / _thermalCamera.value.worldPx) *
          (size.height / _thermalCamera.value.worldPx);
      final visArea = (x1 - x0).abs() * (y1 - y0).abs();
      _drapedVisibleAreaRatio = flatArea > 0 ? visArea / flatArea : 1.0;
      // Wind particles live in the visible ground too.
      final scale = thermalCoverageScale(cam.pitch, _is3DEnabled);
      final wp = _thermalCamera.value.worldPx;
      final halfW = size.width / 2 / wp * scale;
      final halfH = size.height / 2 / wp * scale;
      final c = _thermalCamera.value;
      _wind3dFlow.setBounds(
        math.max(c.centerMx - halfW, math.min(x0, x1)).clamp(0.0, 1.0),
        math.min(c.centerMx + halfW, math.max(x0, x1)).clamp(0.0, 1.0),
        math.max(c.centerMy - halfH, math.min(y0, y1)).clamp(0.0, 1.0),
        math.min(c.centerMy + halfH, math.max(y0, y1)).clamp(0.0, 1.0),
      );
    } catch (e) {
      debugPrint('[Thermals3D] visible bounds failed: $e');
    }
  }
}
