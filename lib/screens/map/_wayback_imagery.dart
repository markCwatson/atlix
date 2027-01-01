part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Esri World Imagery Wayback historical satellite imagery (Pro) with a
/// floating dark-mode date slider bar.
extension _MapScreenWaybackImagery on _MapScreenState {
  Future<void> _toggleWaybackOverlay() async {
    if (_waybackOverlayEnabled) {
      _waybackSliderDebounce?.cancel();
      setState(() {
        _waybackOverlayEnabled = false;
        _waybackLoading = false;
      });
      final map = _mapboxMap;
      if (map != null) {
        await _removeWaybackLayer(map.style);
      }
      return;
    }

    setState(() {
      _waybackOverlayEnabled = true;
      _waybackLoading = _waybackReleases.isEmpty;
    });

    if (_waybackReleases.isEmpty) {
      try {
        final releases = await WaybackImageryService.instance.loadReleases();
        if (!mounted || !_waybackOverlayEnabled) return;
        if (releases.isEmpty) {
          setState(() {
            _waybackOverlayEnabled = false;
            _waybackLoading = false;
          });
          AppNotification.info(
            context,
            'No historical imagery dates available right now.',
            duration: const Duration(seconds: 4),
          );
          return;
        }
        setState(() {
          _waybackReleases = releases;
          _waybackIndex = releases.length - 1;
          _waybackLoading = false;
        });
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _waybackOverlayEnabled = false;
          _waybackLoading = false;
        });
        AppNotification.info(
          context,
          'Historical imagery requires an internet connection to load available dates.',
          duration: const Duration(seconds: 4),
        );
        return;
      }
    }

    await _applyWaybackLayer();
  }

  void _setWaybackIndex(int index, {bool debounce = false}) {
    if (_waybackReleases.isEmpty) return;
    final clamped = index.clamp(0, _waybackReleases.length - 1);
    if (clamped == _waybackIndex) return;
    setState(() => _waybackIndex = clamped);
    _waybackSliderDebounce?.cancel();
    if (debounce) {
      _waybackSliderDebounce = Timer(
        const Duration(milliseconds: 220),
        () => unawaited(_applyWaybackLayer()),
      );
    } else {
      unawaited(_applyWaybackLayer());
    }
  }

  Future<void> _applyWaybackLayer() async {
    final map = _mapboxMap;
    if (map == null || !_waybackOverlayEnabled || _waybackReleases.isEmpty) {
      return;
    }
    final release = _waybackReleases[_waybackIndex.clamp(0, _waybackReleases.length - 1)];
    final style = map.style;
    _waybackLayerQueue = _waybackLayerQueue.then((_) async {
      if (!mounted || !_waybackOverlayEnabled) return;
      try {
        await _removeWaybackLayer(style);
        if (!mounted || !_waybackOverlayEnabled) return;
        await style.addSource(
          RasterSource(
            id: WaybackImageryService.sourceId,
            tiles: [release.tileUrl],
            tileSize: 256,
            minzoom: WaybackImageryService.minZoom,
            maxzoom: WaybackImageryService.maxZoom,
            attribution: WaybackImageryService.attribution,
          ),
        );
        final order = await _styleLayerOrder(style);
        final below = NaipImageryLayer.insertBelowLayerId(order);
        if (!mounted || !_waybackOverlayEnabled) {
          await _removeWaybackLayer(style);
          return;
        }
        await _addLayerBelow(
          style,
          RasterLayer(
            id: WaybackImageryService.layerId,
            sourceId: WaybackImageryService.sourceId,
            minZoom: WaybackImageryService.minZoom,
            rasterOpacity: 1.0,
            rasterFadeDuration: 150,
          ),
          below,
        );
      } catch (e) {
        debugPrint('[Wayback] layer sync failed: $e');
      }
    });
    await _waybackLayerQueue;
  }

  Future<void> _removeWaybackLayer(StyleManager style) async {
    try {
      if (await style.styleLayerExists(WaybackImageryService.layerId)) {
        await style.removeStyleLayer(WaybackImageryService.layerId);
      }
    } catch (_) {}
    try {
      if (await style.styleSourceExists(WaybackImageryService.sourceId)) {
        await style.removeStyleSource(WaybackImageryService.sourceId);
      }
    } catch (_) {}
  }

  Widget _waybackControlBar(BuildContext context) {
    final hasReleases = _waybackReleases.isNotEmpty;
    final current = hasReleases
        ? _waybackReleases[_waybackIndex.clamp(0, _waybackReleases.length - 1)]
        : null;
    return Container(
      key: const Key('wayback-control-bar'),
      constraints: const BoxConstraints(maxWidth: 420),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 6),
      decoration: BoxDecoration(
        color: const Color(0xEE141916),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white24),
        boxShadow: const [
          BoxShadow(
            color: Colors.black54,
            blurRadius: 10,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.history, color: Colors.amberAccent, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _waybackLoading
                      ? 'Loading Esri Wayback dates...'
                      : (current != null
                            ? 'Wayback · ${current.date}'
                            : 'Historical Imagery'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (hasReleases) ...[
                IconButton(
                  key: const Key('wayback-prev'),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  tooltip: 'Older imagery',
                  icon: const Icon(Icons.chevron_left, color: Colors.white70, size: 22),
                  onPressed: _waybackIndex > 0
                      ? () => _setWaybackIndex(_waybackIndex - 1)
                      : null,
                ),
                IconButton(
                  key: const Key('wayback-next'),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  tooltip: 'Newer imagery',
                  icon: const Icon(Icons.chevron_right, color: Colors.white70, size: 22),
                  onPressed: _waybackIndex < _waybackReleases.length - 1
                      ? () => _setWaybackIndex(_waybackIndex + 1)
                      : null,
                ),
              ],
              IconButton(
                key: const Key('wayback-close'),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                tooltip: 'Close historical imagery',
                icon: const Icon(Icons.close, color: Colors.white70, size: 18),
                onPressed: () => unawaited(_toggleWaybackOverlay()),
              ),
            ],
          ),
          if (hasReleases && _waybackReleases.length > 1) ...
            [
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: Colors.amberAccent,
                  inactiveTrackColor: Colors.white24,
                  thumbColor: Colors.amberAccent,
                  trackHeight: 3,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                ),
                child: Slider(
                  key: const Key('wayback-slider'),
                  min: 0,
                  max: (_waybackReleases.length - 1).toDouble(),
                  divisions: _waybackReleases.length - 1,
                  value: _waybackIndex.clamp(0, _waybackReleases.length - 1).toDouble(),
                  onChanged: (v) => _setWaybackIndex(v.round(), debounce: true),
                  onChangeEnd: (v) => _setWaybackIndex(v.round(), debounce: false),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _waybackReleases.first.date.substring(0, 4),
                      style: const TextStyle(color: Colors.white54, fontSize: 10),
                    ),
                    const Text(
                      'Esri World Imagery Wayback',
                      style: TextStyle(color: Colors.white38, fontSize: 10),
                    ),
                    Text(
                      _waybackReleases.last.date.substring(0, 4),
                      style: const TextStyle(color: Colors.white54, fontSize: 10),
                    ),
                  ],
                ),
              ),
            ],
        ],
      ),
    );
  }
}
