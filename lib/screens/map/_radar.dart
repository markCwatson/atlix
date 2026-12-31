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
    if (!enable) _stopRadarAnimation();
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
    final latest = await RadarLayer.fetchLatestFrameTime();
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
      await _addLayerBelow(
        style,
        RasterLayer(
          id: layerId,
          sourceId: srcId,
          minZoom: RadarLayer.minZoom,
          rasterOpacity: i == activeIdx ? RadarLayer.opacity : 0.0,
          rasterFadeDuration: 0,
        ),
        below,
      );
    }
  }

  Future<void> _removeRadarLayers(StyleManager style) async {
    for (final id in RadarLayer.allLayerIds.reversed) {
      try {
        if (await style.styleLayerExists(id)) {
          await style.removeStyleLayer(id);
        }
      } catch (e) {
        debugPrint('[Radar] remove layer $id: $e');
      }
    }
    for (final id in RadarLayer.allSourceIds) {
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

  Future<void> _applyRadarFrameOpacity(int prev, int next) {
    return _queueRadarOp(() async {
      final style = _mapboxMap?.style;
      if (style == null || !mounted || !_radarOverlayEnabled) return;
      try {
        final nextId = RadarLayer.layerIdFor(next);
        if (await style.styleLayerExists(nextId)) {
          await style.setStyleLayerProperty(
            nextId,
            'raster-opacity',
            RadarLayer.opacity,
          );
        }
        if (prev != next) {
          final prevId = RadarLayer.layerIdFor(prev);
          if (await style.styleLayerExists(prevId)) {
            await style.setStyleLayerProperty(prevId, 'raster-opacity', 0.0);
          }
        }
      } catch (e) {
        debugPrint('[Radar] frame switch failed: $e');
      }
    });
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
        ? MaterialLocalizations.of(context).formatTimeOfDay(
            TimeOfDay.fromDateTime(_radarFrames[idx].toLocal()),
          )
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
          SizedBox(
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
              const Text(
                'ECCC / NOAA',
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
