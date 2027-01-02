part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// 2D / 3D terrain toggle + elevation exaggeration slider
/// for [_MapScreenState].
extension _MapScreenTerrain on _MapScreenState {
  static const _demSourceId = 'mapbox-dem';
  static const _skyLayerId = 'sky-layer-3d';

  /// Enable 3D terrain: add DEM source, set terrain, add sky, pitch camera.
  /// Returns false when 3D could not be enabled (no map yet, or a style
  /// error), so the toggle can put the 3D state back to off.
  Future<bool> _enable3D() async {
    if (_mapboxMap == null) return false;
    final style = _mapboxMap!.style;

    try {
      // 1. Add raster DEM source (Mapbox Terrain v1)
      final exists = await style.styleSourceExists(_demSourceId);
      if (!exists) {
        await style.addSource(
          RasterDemSource(
            id: _demSourceId,
            url: 'mapbox://mapbox.mapbox-terrain-dem-v1',
            tileSize: 514,
          ),
        );
      }

      // 2. Enable terrain with current exaggeration
      await style.setStyleTerrain(
        '{"source":"$_demSourceId","exaggeration":$_elevationExaggeration}',
      );

      // 3. Add sky layer for atmosphere effect
      final skyExists = await style.styleLayerExists(_skyLayerId);
      if (!skyExists) {
        await style.addLayer(
          SkyLayer(
            id: _skyLayerId,
            skyType: SkyType.ATMOSPHERE,
            skyAtmosphereSun: [0.0, 0.0],
            skyAtmosphereSunIntensity: 15.0,
          ),
        );
      }

      // 4. Animate camera to pitched view
      await _mapboxMap!.flyTo(
        CameraOptions(pitch: 60),
        MapAnimationOptions(duration: 1000),
      );
      return true;
    } catch (e) {
      debugPrint('[Terrain] Failed to enable 3D: $e');
      return false;
    }
  }

  /// Disable 3D terrain: remove terrain, sky, source, un-pitch camera.
  Future<void> _disable3D() async {
    if (_mapboxMap == null) return;
    final style = _mapboxMap!.style;

    // Each step is independent — one failing must not block the others.
    try {
      await style.setStyleTerrain('{}');
    } catch (e) {
      debugPrint('[Terrain] clear terrain: $e');
    }
    try {
      if (await style.styleLayerExists(_skyLayerId)) {
        await style.removeStyleLayer(_skyLayerId);
      }
    } catch (e) {
      debugPrint('[Terrain] remove sky: $e');
    }
    try {
      if (await style.styleSourceExists(_demSourceId)) {
        await style.removeStyleSource(_demSourceId);
      }
    } catch (e) {
      debugPrint('[Terrain] remove DEM: $e');
    }
    try {
      await _mapboxMap!.flyTo(
        CameraOptions(pitch: 0),
        MapAnimationOptions(duration: 1000),
      );
    } catch (e) {
      debugPrint('[Terrain] reset pitch: $e');
    }
  }

  /// Update terrain exaggeration in real time (slider callback).
  Future<void> _updateExaggeration(double value) async {
    if (_mapboxMap == null) return;
    try {
      await _mapboxMap!.style.setStyleTerrainProperty('exaggeration', value);
      if (_drapedFlowActive && _thermalsEnabled) {
        _scheduleThermalProjectionRefresh();
      }
    } catch (e) {
      debugPrint('[Terrain] Failed to update exaggeration: $e');
    }
  }

  /// Exits 3D mode immediately (no-op if already in 2D).
  Future<void> _exit3D() async {
    if (!_is3DEnabled) return;
    await _toggle3D();
  }

  /// Toggle 3D mode on/off.
  ///
  /// Taps are applied one at a time: while a toggle is running, further taps
  /// flip the desired state ([_is3DEnabled]) and the running toggle then makes
  /// the map match it, so overlapping taps can't leave the map out of sync.
  Future<void> _toggle3D() async {
    // Flip the 3D state first so the exaggeration slider (showing the 3.0x
    // default the first time) appears right away, then apply the map style.
    final enable = !_is3DEnabled;
    setState(() => _is3DEnabled = enable);
    _syncDrapedFlowMode();
    if (_terrainBusy) {
      // The running toggle reconciles the map with _is3DEnabled when done.
      _terrainRetoggle = true;
      return;
    }
    _terrainBusy = true;
    try {
      var want = enable;
      while (true) {
        _terrainRetoggle = false;
        if (want) {
          final ok = await _enable3D();
          if (!ok && mounted) {
            // Could not enable (e.g. the map isn't ready): show 3D as off.
            setState(() => _is3DEnabled = false);
            _syncDrapedFlowMode();
            _terrainRetoggle = false;
            await _disable3D();
            break;
          }
        } else {
          await _disable3D();
        }
        if (!mounted) break;
        // Taps arrived while the map was changing: match the latest state.
        if (_terrainRetoggle && _is3DEnabled != want) {
          want = _is3DEnabled;
          continue;
        }
        break;
      }
    } finally {
      _terrainBusy = false;
      _terrainRetoggle = false;
      // Lift shot lines into the air in 3D, or put them back flat in 2D.
      unawaited(_syncShotLines3d());
    }
  }

  /// 2D/3D toggle button (matches existing 44×44 FAB pattern).
  Widget _terrainButton() {
    return SizedBox(
      width: 44,
      height: 44,
      child: FloatingActionButton(
        heroTag: 'terrain_3d',
        mini: true,
        backgroundColor: _is3DEnabled ? Colors.orangeAccent : Colors.black87,
        onPressed: _toggle3D,
        child: Icon(
          Icons.terrain,
          color: _is3DEnabled ? Colors.black : Colors.white,
          size: 20,
        ),
      ),
    );
  }

  /// Vertical elevation exaggeration slider + one-tap 2D exit button
  /// (visible in 3D mode only).
  Widget _exaggerationSlider() {
    return Container(
      key: const Key('terrain-exaggeration-control'),
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      decoration: BoxDecoration(
        color: Colors.black87,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: 'Exit 3D',
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: const Key('terrain-exit-3d-button'),
                onTap: _exit3D,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  constraints: const BoxConstraints(
                    minWidth: 34,
                    minHeight: 24,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.orangeAccent.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Colors.orangeAccent.withValues(alpha: 0.7),
                      width: 1,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: const Text(
                    '2D',
                    style: TextStyle(
                      color: Colors.orangeAccent,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          const Icon(Icons.landscape, color: Colors.white54, size: 14),
          const SizedBox(height: 2),
          RotatedBox(
            quarterTurns: -1,
            child: SliderTheme(
              data: SliderThemeData(
                activeTrackColor: Colors.orangeAccent,
                inactiveTrackColor: Colors.white24,
                thumbColor: Colors.orangeAccent,
                overlayColor: Colors.orangeAccent.withValues(alpha: 0.2),
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              ),
              child: SizedBox(
                width: 92,
                child: Slider(
                  value: _elevationExaggeration,
                  min: 1.0,
                  max: 10.0,
                  onChanged: (v) {
                    setState(() => _elevationExaggeration = v);
                    _updateExaggeration(v);
                  },
                ),
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${_elevationExaggeration.toStringAsFixed(1)}×',
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
