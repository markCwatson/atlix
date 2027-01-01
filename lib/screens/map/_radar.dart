part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Animated North American Rain Radar overlay (Pro) for [_MapScreenState].
extension _MapScreenRadar on _MapScreenState {
  Future<void> _queueRadarOp(Future<void> Function() op) {
    final run = _radarLayerQueue.then((_) => op());
    _radarLayerQueue = run.catchError((Object e) {
      debugPrint('[Radar] layer op failed: $e');
    });
    return run;
  }

  Future<void> _restoreRadarPreference() {
    return () async {
      await (_radarPrefRestore ??= () async {
        final enabled = await RadarLayer.loadEnabled();
        if (!mounted) return;
        final isPro = context.read<SubscriptionCubit>().isPro;
        if (isPro && enabled && !_radarOverlayEnabled && !_radarToggledByUser) {
          setState(() => _radarOverlayEnabled = true);
        }
      }());
      await _syncRadarLayers();
    }();
  }

  Future<void> _toggleRadarOverlay() async {
    _radarToggledByUser = true;
    final enable = !_radarOverlayEnabled;
    if (!enable) {
      _stopRadarAnimation();
      _radarSourceCheckTimer?.cancel();
      _radarSourceCheckTimer = null;
      _radarSourceCheckAt = null;
    }
    setState(() => _radarOverlayEnabled = enable);
    unawaited(RadarLayer.saveEnabled(enable));
    await _syncRadarLayers();
  }

  Future<void> _setRadarOverlayEnabled(bool enable) async {
    if (_radarOverlayEnabled == enable) return;
    await _toggleRadarOverlay();
  }

  Future<void> _syncRadarLayers() {
    return _queueRadarOp(() async {
      final map = _mapboxMap;
      if (map == null || !mounted) return;
      try {
        if (_radarOverlayEnabled) {
          await _addRadarLayers(map.style);
        } else {
          await _removeRadarLayers(map.style);
        }
      } catch (e) {
        debugPrint('[Radar] sync failed: $e');
      }
    });
  }

  Future<void> _addRadarLayers(StyleManager style) async {
    final noaaTimesFuture = RadarLayer.fetchNoaaFrameTimes();
    final latest = await RadarLayer.fetchLatestFrameTime();
    final noaaTimes = await noaaTimesFuture;
    if (!mounted || !_radarOverlayEnabled) return;
    final frames = RadarLayer.buildFrameTimes(latest);
    final activeIdx = frames.length - 1;
    setState(() {
      _radarFrames = frames;
      _radarFrameIndex = activeIdx;
    });

    await _removeRadarLayers(style);
    if (!_radarOverlayEnabled) return;

    final order = await _styleLayerOrder(style);
    final below = RadarLayer.insertBelowLayerId(order);
    _radarUseUsSource = await _radarUsSourceForCurrentCenter(hysteresis: false);

    for (var i = 0; i < frames.length; i++) {
      if (!_radarOverlayEnabled) {
        await _removeRadarLayers(style);
        return;
      }
      final srcId = RadarLayer.sourceIdFor(i);
      final layerId = RadarLayer.layerIdFor(i);
      await style.addSource(
        RasterSource(
          id: srcId,
          tiles: [RadarLayer.tileUrlForTime(frames[i])],
          tileSize: 256,
          minzoom: RadarLayer.minZoom,
          maxzoom: RadarLayer.maxZoom,
          bounds: RadarLayer.bounds,
          attribution: RadarLayer.attribution,
        ),
      );
      // NOAA nowCOAST US source for the same frame time, underneath.
      final usSrcId = RadarLayer.usSourceIdFor(i);
      final usLayerId = RadarLayer.usLayerIdFor(i);
      await style.addSource(
        RasterSource(
          id: usSrcId,
          tiles: [
            RadarLayer.noaaTileUrlForTime(
              RadarLayer.matchNoaaFrameTime(frames[i], noaaTimes),
            ),
          ],
          tileSize: 256,
          minzoom: RadarLayer.minZoom,
          maxzoom: RadarLayer.maxZoom,
          bounds: RadarLayer.noaaBounds,
          attribution: RadarLayer.attribution,
        ),
      );
      await _addLayerBelow(
        style,
        RasterLayer(
          id: usLayerId,
          sourceId: usSrcId,
          minZoom: RadarLayer.minZoom,
          rasterOpacity: i == activeIdx && _radarUseUsSource
              ? RadarLayer.opacity
              : 0.0,
          rasterFadeDuration: 0,
        ),
        below,
      );
      await _addLayerBelow(
        style,
        RasterLayer(
          id: layerId,
          sourceId: srcId,
          minZoom: RadarLayer.minZoom,
          rasterOpacity: i == activeIdx && !_radarUseUsSource
              ? RadarLayer.opacity
              : 0.0,
          rasterFadeDuration: 0,
        ),
        below,
      );
    }
    // The camera may have moved while the layers were being added, including
    // before the first frames existed and camera checks were ignored.
    _radarOpacityDirty = false;
    await _reconcileRadarSource();
  }

  Future<void> _removeRadarLayers(StyleManager style) async {
    for (final id in RadarLayer.allRadarLayerIds.reversed) {
      try {
        if (await style.styleLayerExists(id)) {
          await style.removeStyleLayer(id);
        }
      } catch (e) {
        debugPrint('[Radar] remove layer $id: $e');
      }
    }
    for (final id in [
      ...RadarLayer.allSourceIds,
      ...RadarLayer.allUsSourceIds,
    ]) {
      try {
        if (await style.styleSourceExists(id)) {
          await style.removeStyleSource(id);
        }
      } catch (e) {
        debugPrint('[Radar] remove source $id: $e');
      }
    }
  }

  void _selectRadarFrame(int index) {
    if (_radarFrames.isEmpty) return;
    final clamped = index.clamp(0, _radarFrames.length - 1);
    if (clamped == _radarFrameIndex) return;
    final prev = _radarFrameIndex;
    setState(() => _radarFrameIndex = clamped);
    unawaited(_applyRadarFrameOpacity(prev, clamped));
  }

  /// Sets opacity on both sources of frame [index]; only the active source
  /// (NOAA over the continental US, ECCC elsewhere) becomes visible.
  Future<void> _setRadarFrameOpacity(
    StyleManager style,
    int index,
    bool visible,
  ) async {
    final targets = <String, double>{
      RadarLayer.layerIdFor(index): visible && !_radarUseUsSource
          ? RadarLayer.opacity
          : 0.0,
      RadarLayer.usLayerIdFor(index): visible && _radarUseUsSource
          ? RadarLayer.opacity
          : 0.0,
    };
    for (final entry in targets.entries) {
      if (await style.styleLayerExists(entry.key)) {
        await style.setStyleLayerProperty(
          entry.key,
          'raster-opacity',
          entry.value,
        );
      }
    }
  }

  Future<void> _applyRadarFrameOpacity(int prev, int next) {
    return _queueRadarOp(() async {
      final style = _mapboxMap?.style;
      if (style == null || !mounted || !_radarOverlayEnabled) return;
      try {
        await _setRadarFrameOpacity(style, next, true);
        if (prev != next) {
          await _setRadarFrameOpacity(style, prev, false);
        }
      } catch (e) {
        debugPrint('[Radar] frame switch failed: $e');
      }
    });
  }

  /// Whether the current map centre is over the continental US. Keeps the
  /// previous choice if the camera cannot be read.
  Future<bool> _radarUsSourceForCurrentCenter({bool hysteresis = true}) async {
    final map = _mapboxMap;
    if (map == null) return _radarUseUsSource;
    try {
      final cam = await map.getCameraState();
      final c = cam.center.coordinates;
      return RadarLayer.useUsSourceForCenter(
        c.lat.toDouble(),
        c.lng.toDouble(),
        currentlyUs: hysteresis ? _radarUseUsSource : null,
      );
    } catch (e) {
      debugPrint('[Radar] camera read failed: $e');
      return _radarUseUsSource;
    }
  }

  /// Called on camera changes: swaps between the ECCC and NOAA sources when
  /// the map centre crosses the US border while Rain Radar is on.
  void _onRadarCameraChanged() {
    if (!_radarOverlayEnabled || _radarFrames.isEmpty) return;
    final now = DateTime.now();
    final last = _radarSourceCheckAt;
    if (last != null &&
        now.difference(last) < const Duration(milliseconds: 400)) {
      // Throttled: make sure the final camera position is still checked.
      _radarSourceCheckTimer?.cancel();
      _radarSourceCheckTimer = Timer(const Duration(milliseconds: 450), () {
        _radarSourceCheckAt = null;
        _onRadarCameraChanged();
      });
      return;
    }
    _radarSourceCheckTimer?.cancel();
    _radarSourceCheckAt = now;
    // Always queue the check. Comparing against the current source here,
    // outside the queue, can discard the final camera position when an earlier
    // switch or the initial layer mount has not finished yet.
    unawaited(
      _queueRadarOp(_reconcileRadarSource).catchError((Object e) {
        debugPrint('[Radar] source switch failed: $e');
      }),
    );
  }

  /// Must run inside the radar operation queue.
  Future<void> _reconcileRadarSource() async {
    final style = _mapboxMap?.style;
    if (style == null || !mounted || !_radarOverlayEnabled) return;
    try {
      final latestUs = await _radarUsSourceForCurrentCenter();
      if (!mounted || !_radarOverlayEnabled) return;
      if (latestUs == _radarUseUsSource && !_radarOpacityDirty) return;
      _radarUseUsSource = latestUs;
      setState(() {});
      if (_radarFrames.isNotEmpty) {
        _radarOpacityDirty = true;
        await _setRadarFrameOpacity(style, _radarFrameIndex, true);
        _radarOpacityDirty = false;
      }
    } catch (e) {
      debugPrint('[Radar] source switch failed: $e');
    }
  }

  void _toggleRadarPlayback() {
    if (_radarPlaying) {
      _stopRadarAnimation();
      return;
    }
    if (_radarFrames.length < 2) return;
    _radarHoldTicks = 0;
    setState(() => _radarPlaying = true);
    _radarAnimTimer?.cancel();
    _radarAnimTimer = Timer.periodic(const Duration(milliseconds: 750), (_) {
      if (!mounted || !_radarOverlayEnabled || _radarFrames.isEmpty) {
        _stopRadarAnimation();
        return;
      }
      if (_radarFrameIndex >= _radarFrames.length - 1) {
        if (_radarHoldTicks < 2) {
          _radarHoldTicks++;
          return;
        }
        _radarHoldTicks = 0;
        _selectRadarFrame(0);
      } else {
        _selectRadarFrame(_radarFrameIndex + 1);
      }
    });
  }

  void _stopRadarAnimation() {
    _radarAnimTimer?.cancel();
    _radarAnimTimer = null;
    _radarHoldTicks = 0;
    if (_radarPlaying && mounted) {
      setState(() => _radarPlaying = false);
    } else {
      _radarPlaying = false;
    }
  }

  /// Compact radar animation bar shown while Rain Radar is active.
  Widget _radarControlBar(BuildContext context) {
    final hasFrames = _radarFrames.isNotEmpty;
    final idx = hasFrames
        ? _radarFrameIndex.clamp(0, _radarFrames.length - 1)
        : 0;
    final isLatest = hasFrames && idx == _radarFrames.length - 1;
    final timeText = hasFrames
        ? MaterialLocalizations.of(
            context,
          ).formatTimeOfDay(TimeOfDay.fromDateTime(_radarFrames[idx].toLocal()))
        : 'Loading...';
    return Container(
      key: const Key('radar-control-bar'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.84),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Colors.white24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: const Key('radar-play-pause'),
            onPressed: hasFrames ? _toggleRadarPlayback : null,
            icon: Icon(
              _radarPlaying ? Icons.pause : Icons.play_arrow,
              color: Colors.lightBlueAccent,
              size: 20,
            ),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            tooltip: _radarPlaying ? 'Pause radar' : 'Play radar',
          ),
          Flexible(child: SizedBox(
            width: 112,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2.5,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                activeTrackColor: Colors.lightBlueAccent,
                inactiveTrackColor: Colors.white24,
                thumbColor: Colors.lightBlueAccent,
              ),
              child: Slider(
                key: const Key('radar-slider'),
                value: idx.toDouble(),
                min: 0,
                max: hasFrames ? (_radarFrames.length - 1).toDouble() : 1,
                divisions: hasFrames && _radarFrames.length > 1
                    ? _radarFrames.length - 1
                    : null,
                onChanged: hasFrames
                    ? (v) {
                        if (_radarPlaying) _stopRadarAnimation();
                        _selectRadarFrame(v.round());
                      }
                    : null,
              ),
            ),
          ),
          ),
          const SizedBox(width: 4),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isLatest ? '$timeText · Live' : timeText,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                _radarUseUsSource ? 'NOAA/NWS (US)' : 'ECCC',
                style: TextStyle(color: Colors.white54, fontSize: 9),
              ),
            ],
          ),
          const SizedBox(width: 4),
          IconButton(
            key: const Key('radar-close'),
            onPressed: () => unawaited(_toggleRadarOverlay()),
            icon: const Icon(Icons.close, color: Colors.white60, size: 16),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            tooltip: 'Hide rain radar',
          ),
        ],
      ),
    );
  }
}
