part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Public / Crown land overlay methods for [_MapScreenState].
///
/// Adds a semi-transparent fill + boundary line layer per downloaded region
/// pack (layer `public_land`, `manager` categories), built by
/// `tools/build_land_tiles.py`:
///  * US states from USGS PAD-US.
///  * Canadian provinces/territories from CPCAD plus provincial Crown land
///    (Nova Scotia included; it no longer uses a Mapbox-hosted tileset).
/// Packs are downloaded silently for the area in view and served on-device
/// by [LandPackService]. No download UI by design.
///
/// Colour scheme:
///   federal_park   → brown
///   provincial_park → dark green
///   crown_land     → yellow
///   wildlife_mgmt  → olive
///   conservation   → teal
///   military       → red
///   other          → blue
extension _MapScreenLandOverlay on _MapScreenState {
  // ── Source / layer IDs ──────────────────────────────────────────────
  static const _sourceLayerName = 'public_land'; // matches tippecanoe -l

  // ── Colour palette (ARGB integers) ────────────────────────────────
  static final _managerColors = <String, int>{
    'federal_park': const Color(0xFFB5651D).toARGB32(),
    'provincial_park': const Color(0xFF2E7D32).toARGB32(),
    'crown_land': const Color(0xFFFBC02D).toARGB32(),
    // Quebec public land use plan zones (PATP): planned public land, not
    // surveyed ownership.
    'public_land_zone': const Color(0xFFFFE082).toARGB32(),
    'wildlife_mgmt': const Color(0xFF827717).toARGB32(),
    'conservation': const Color(0xFF00897B).toARGB32(),
    'military': const Color(0xFFC62828).toARGB32(),
    // US (Phase 5)
    'blm': const Color(0xFFFBC02D).toARGB32(),
    'usfs': const Color(0xFF388E3C).toARGB32(),
    'nps': const Color(0xFFB5651D).toARGB32(),
    'state_park': const Color(0xFF2E7D32).toARGB32(),
    'state_land': const Color(0xFF42A5F5).toARGB32(),
    'other_federal': const Color(0xFFFF8F00).toARGB32(),
    'local': const Color(0xFFAB47BC).toARGB32(),
  };
  static final _defaultColor = const Color(0xFF1565C0).toARGB32();

  // ── All manager categories (for filter UI) ────────────────────────
  static const allManagerCategories = <String, String>{
    'federal_park': 'Federal Parks',
    'provincial_park': 'Provincial Parks',
    'crown_land': 'Crown Land',
    'public_land_zone': 'Public Land Plan Zones (QC, not ownership)',
    'wildlife_mgmt': 'Wildlife Mgmt Areas',
    'conservation': 'Conservation Areas',
    'military': 'Military / Restricted',
    // US (PAD-US region packs)
    'blm': 'BLM (US)',
    'usfs': 'National Forest (US)',
    'nps': 'National Park Service (US)',
    'state_land': 'State Land (US)',
    'state_park': 'State Parks (US)',
    'other_federal': 'Other Federal (US)',
    'local': 'County / City (US)',
  };

  static String _packSourceId(String id) => 'land-pack-$id-src';
  static String _packFillId(String id) => 'land-pack-$id-fill';
  static String _packLineId(String id) => 'land-pack-$id-line';

  static String _hex(int argb) {
    final c = Color(argb);
    String h(double v) =>
        (v * 255.0).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
    return '#${h(c.r)}${h(c.g)}${h(c.b)}';
  }

  /// ["match", ["get", "manager"], "federal_park", "#rrggbb", …, default]
  static List<Object> _landColorExpr() => <Object>[
    'match',
    ['get', 'manager'],
    for (final e in _managerColors.entries) ...[e.key, _hex(e.value)],
    _hex(_defaultColor),
  ];

  /// All fill/line layer IDs currently owned by the land overlay.
  List<String> get _landLayerIds => [
    for (final id in _landPackIds) ...[_packFillId(id), _packLineId(id)],
  ];

  static Color managerColor(String key) {
    final argb = _managerColors[key] ?? _defaultColor;
    return Color(argb);
  }

  // ── Add overlay layers to the map ─────────────────────────────────
  Future<void> _addLandOverlayLayers() async {
    if (_mapboxMap == null) return;
    await _addLandPackLayers(_landColorExpr());
  }

  /// Semi-transparent fill + boundary line for one source.
  Future<void> _addLandLayerPair(
    String sourceId,
    String fillId,
    String lineId,
    List<Object> matchExpr,
  ) async {
    await _mapboxMap!.style.addLayer(
      FillLayer(
        id: fillId,
        sourceId: sourceId,
        sourceLayer: _sourceLayerName,
        fillOpacity: 0.3,
      ),
    );
    // Data-driven colour via style property (typed API only accepts int)
    await _mapboxMap!.style.setStyleLayerProperty(
      fillId,
      'fill-color',
      matchExpr,
    );
    await _mapboxMap!.style.addLayer(
      LineLayer(
        id: lineId,
        sourceId: sourceId,
        sourceLayer: _sourceLayerName,
        lineWidth: 1.5,
        lineOpacity: 0.7,
      ),
    );
    await _mapboxMap!.style.setStyleLayerProperty(
      lineId,
      'line-color',
      matchExpr,
    );
  }

  /// One vector source + layer pair per downloaded pack, fed by the
  /// on-device loopback tile server.
  Future<void> _addLandPackLayers(List<Object> matchExpr) async {
    final service = LandPackService.instance;
    await service.loadInstalled();
    final shown = await service.installedForDisplay();
    await _dropSupersededLandPackLayers({for (final p in shown) p.id});
    for (final pack in shown) {
      await _addLandPackLayer(pack, matchExpr);
    }
  }

  /// Removes layers of packs that [LandPackService.installedForDisplay] no
  /// longer returns, e.g. an old `ca-QC` once `ca-QC1/2/3` are installed.
  Future<void> _dropSupersededLandPackLayers(Set<String> keep) async {
    if (_mapboxMap == null) return;
    for (final id in _landPackIds.toList()) {
      if (keep.contains(id)) continue;
      for (final layer in [_packFillId(id), _packLineId(id)]) {
        try {
          await _mapboxMap!.style.removeStyleLayer(layer);
        } catch (_) {}
      }
      try {
        await _mapboxMap!.style.removeStyleSource(_packSourceId(id));
      } catch (_) {}
      _landPackIds.remove(id);
    }
  }

  Future<void> _addLandPackLayer(
    InstalledLandPack pack,
    List<Object> matchExpr,
  ) async {
    if (_mapboxMap == null || _landPackIds.contains(pack.id)) return;
    final service = LandPackService.instance;
    if (!await service.ensureServer()) {
      debugPrint('[LandOverlay] tile server unavailable');
      return;
    }
    final h = pack.archive.header;
    try {
      await _mapboxMap!.style.addSource(
        VectorSource(
          id: _packSourceId(pack.id),
          tiles: [service.tileUrlTemplate(pack.id)],
          bounds: h.bounds,
          minzoom: h.minZoom.toDouble(),
          maxzoom: h.maxZoom.toDouble(),
        ),
      );
      _landPackIds.add(pack.id);
      await _addLandLayerPair(
        _packSourceId(pack.id),
        _packFillId(pack.id),
        _packLineId(pack.id),
        matchExpr,
      );
      debugPrint('[LandOverlay] pack ${pack.id} added');
    } catch (e) {
      debugPrint('[LandOverlay] ERROR adding pack ${pack.id}: $e');
    }
  }

  /// Silently fetches land data for the area in view (camera centre, else
  /// GPS) and shows it once ready. Called when the overlay is turned on and,
  /// debounced, whenever the map settles while it is on.
  Future<void> _ensureLandForView() async {
    if (!_landOverlayEnabled || _mapboxMap == null) return;
    double? lat, lon;
    try {
      final cam = await _mapboxMap!.getCameraState();
      lat = cam.center.coordinates.lat.toDouble();
      lon = cam.center.coordinates.lng.toDouble();
    } catch (_) {}
    lat ??= _effectiveLat;
    lon ??= _effectiveLon;
    if (lat == null || lon == null) return;
    await _ensureLivePublicLandLayersForPoint(lat, lon);
    unawaited(_syncNlCrownTitlesForView());
    final svc = LandPackService.instance;
    final res = await svc.ensurePackFor(lat, lon);
    if (!mounted || !_landOverlayEnabled) return;
    if (res.result == LandEnsureResult.offline && !svc.offlineNoticeShown) {
      svc.offlineNoticeShown = true;
      AppNotification.info(
        context,
        "Land boundaries for this area will appear next time you're online.",
        duration: const Duration(seconds: 4),
      );
    }
    final pack = res.pack;
    if (pack == null) return;
    final shown = await svc.installedForDisplay();
    if (!mounted || !_landOverlayEnabled) return;
    await _dropSupersededLandPackLayers({for (final p in shown) p.id});
    if (shown.any((p) => p.id == pack.id)) {
      await _addLandPackLayer(pack, _landColorExpr());
    }
    if (_landOverlayFilters.length < allManagerCategories.length) {
      await _updateLandOverlayFilter(_landOverlayFilters);
    }
  }

  /// Pro only: quietly prefetch land data for the GPS position and the map
  /// centre so it is on the device before the user goes offline. Runs on
  /// launch, on resume and after significant (25 km) location changes.
  Future<void> _landPrefetch() async {
    if (!mounted || !context.read<SubscriptionCubit>().isPro) return;
    final pts = <(double, double)>[];
    if (_userLat != null && _userLon != null) {
      pts.add((_userLat!, _userLon!));
      _landPrefetchAt = (_userLat!, _userLon!);
    }
    try {
      final cam = await _mapboxMap?.getCameraState();
      if (cam != null) {
        pts.add((
          cam.center.coordinates.lat.toDouble(),
          cam.center.coordinates.lng.toDouble(),
        ));
      }
    } catch (_) {}
    if (pts.isEmpty) return;
    if (_activityProfile.showSetback) {
      unawaited(SetbackPackService.instance.prefetch(pts));
      unawaited(HuntingUnitPackService.instance.prefetch(pts));
    }
    unawaited(ParcelPackService.instance.prefetch(pts));
    unawaited(TrailPackService.instance.prefetch(pts));
    await LandPackService.instance.prefetch(pts);
    // Show anything new right away if the overlay is on.
    if (mounted && _landOverlayEnabled) {
      final expr = _landColorExpr();
      final shown = await LandPackService.instance.installedForDisplay();
      await _dropSupersededLandPackLayers({for (final p in shown) p.id});
      for (final p in shown) {
        await _addLandPackLayer(p, expr);
      }
      if (_landOverlayFilters.length < allManagerCategories.length) {
        await _updateLandOverlayFilter(_landOverlayFilters);
      }
    }
  }

  void _maybeLandPrefetchOnMove(double lat, double lon) {
    final last = _landPrefetchAt;
    if (last != null &&
        geo.Geolocator.distanceBetween(last.$1, last.$2, lat, lon) < 25000) {
      return;
    }
    _landPrefetchAt = (lat, lon);
    _landPrefetch();
  }

  void _onLandMapIdle() {
    if (!_landOverlayEnabled) return;
    _landViewTimer?.cancel();
    _landViewTimer = Timer(
      const Duration(milliseconds: 1200),
      _ensureLandForView,
    );
  }

  // ── Remove overlay layers ─────────────────────────────────────────
  Future<void> _removeLandOverlayLayers() async {
    if (_mapboxMap == null) return;
    for (final id in _landPackIds.toList()) {
      for (final layer in [_packFillId(id), _packLineId(id)]) {
        try {
          await _mapboxMap!.style.removeStyleLayer(layer);
        } catch (_) {}
      }
      try {
        await _mapboxMap!.style.removeStyleSource(_packSourceId(id));
      } catch (_) {}
    }
    _landPackIds.clear();
    await _removeLivePublicLandLayers();
    await _removeNlCrownTitles();
  }

  Future<void> _ensureLivePublicLandLayersForPoint(double lat, double lon) async {
    final map = _mapboxMap;
    if (map == null || !_landOverlayEnabled) return;
    final want = LiveLandLayers.publicLandGapSourcesForPoint(lat, lon);
    final wantIds = {for (final s in want) s.id};
    for (final existingId in _livePublicLandSourceIds.toList()) {
      if (!wantIds.contains(existingId)) {
        await _removeSingleLiveSource(map.style, existingId);
        _livePublicLandSourceIds.remove(existingId);
      }
    }
    for (final src in want) {
      if (_livePublicLandSourceIds.contains(src.id)) continue;
      try {
        if (!await map.style.styleSourceExists(src.sourceId)) {
          await map.style.addSource(
            RasterSource(
              id: src.sourceId,
              tiles: [src.tileUrlTemplate],
              tileSize: src.tileSize.toDouble(),
              minzoom: src.minZoom,
              maxzoom: src.maxZoom,
              bounds: src.bounds,
              attribution: src.attribution,
            ),
          );
        }
        if (!await map.style.styleLayerExists(src.layerId)) {
          await map.style.addLayer(
            RasterLayer(
              id: src.layerId,
              sourceId: src.sourceId,
              minZoom: src.minZoom,
              rasterOpacity: src.opacity,
              rasterFadeDuration: 150,
            ),
          );
        }
        _livePublicLandSourceIds.add(src.id);
      } catch (e) {
        debugPrint('[LandOverlay] live source ${src.id} failed: $e');
      }
    }
  }

  Future<void> _removeLivePublicLandLayers() async {
    final map = _mapboxMap;
    if (map == null) return;
    for (final id in _livePublicLandSourceIds.toList()) {
      await _removeSingleLiveSource(map.style, id);
    }
    _livePublicLandSourceIds.clear();
  }

  // ── Update filter (show/hide manager categories) ──────────────────
  Future<void> _updateLandOverlayFilter(Set<String> enabledManagers) async {
    if (_mapboxMap == null) return;

    // Mapbox GL filter: ["in", ["get", "manager"], ["literal", ["crown_land", ...]]]
    final filter = <Object?>[
      'in',
      ['get', 'manager'],
      ['literal', enabledManagers.toList()],
    ];

    for (final layer in _landLayerIds) {
      try {
        await _mapboxMap!.style.setStyleLayerProperty(layer, 'filter', filter);
      } catch (_) {
        // Layer not present (pack removed or style reloaded).
      }
    }
  }

  // ── Toggle overlay on/off ─────────────────────────────────────────
  Future<void> _toggleLandOverlay() async {
    if (_landOverlayEnabled) {
      _landViewTimer?.cancel();
      // Off right away, so a load still in flight won't add it back.
      setState(() => _landOverlayEnabled = false);
      await _removeLandOverlayLayers();
    } else {
      await _addLandOverlayLayers();
      if (_landOverlayFilters.length < allManagerCategories.length) {
        await _updateLandOverlayFilter(_landOverlayFilters);
      }
      setState(() => _landOverlayEnabled = true);
      // Fetch data for the current area in the background (silent).
      _ensureLandForView();
    }
  }

  // ── Filter bottom sheet ───────────────────────────────────────────
  void _showLandOverlaySheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.grey[900],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Land Overlay',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                // Select / Deselect all
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      TextButton(
                        onPressed: () {
                          setSheetState(() {
                            _landOverlayFilters = allManagerCategories.keys
                                .toSet();
                          });
                          _updateLandOverlayFilter(_landOverlayFilters);
                        },
                        child: const Text(
                          'Select All',
                          style: TextStyle(
                            color: Colors.orangeAccent,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: () {
                          setSheetState(() {
                            _landOverlayFilters = {};
                          });
                          _updateLandOverlayFilter(_landOverlayFilters);
                        },
                        child: const Text(
                          'Deselect All',
                          style: TextStyle(color: Colors.white54, fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
                // Category checkboxes
                ...allManagerCategories.entries.map((entry) {
                  final checked = _landOverlayFilters.contains(entry.key);
                  return CheckboxListTile(
                    dense: true,
                    activeColor: Colors.orangeAccent,
                    checkColor: Colors.black,
                    title: Row(
                      children: [
                        Container(
                          width: 14,
                          height: 14,
                          margin: const EdgeInsets.only(right: 10),
                          decoration: BoxDecoration(
                            color: managerColor(
                              entry.key,
                            ).withValues(alpha: 0.6),
                            border: Border.all(
                              color: managerColor(entry.key),
                              width: 1.5,
                            ),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        // Long labels (e.g. "Public Land Plan Zones (QC, not
                        // ownership)") wrap instead of overflowing the row.
                        Flexible(
                          child: Text(
                            entry.value,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ],
                    ),
                    value: checked,
                    onChanged: (val) {
                      setSheetState(() {
                        if (val == true) {
                          _landOverlayFilters.add(entry.key);
                        } else {
                          _landOverlayFilters.remove(entry.key);
                        }
                      });
                      _updateLandOverlayFilter(_landOverlayFilters);
                    },
                  );
                }),
                const Divider(color: Colors.white24),
                // Turn off overlay
                ListTile(
                  leading: const Icon(
                    Icons.layers_clear,
                    color: Colors.redAccent,
                  ),
                  title: const Text(
                    'Turn Off Overlay',
                    style: TextStyle(color: Colors.redAccent),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _toggleLandOverlay();
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Right-hand map tool: offline (downloaded) maps — download area, list, delete.
  Widget _offlineMapsButton() =>
      _mapButton(Icons.download_for_offline, _openOfflineRegions);

  // ── Open offline regions screen ───────────────────────────────────
  void _openOfflineRegions() async {
    // Get current viewport bounds from the map camera
    List<double>? bounds;
    if (_mapboxMap != null) {
      final cam = await _mapboxMap!.getCameraState();
      final center = cam.center;
      final lat = center.coordinates.lat.toDouble();
      final lon = center.coordinates.lng.toDouble();
      // Cap span to a maximum of 0.10 degrees (~10-12 km) so offline downloads fit within Mapbox tile limits
      final zoom = cam.zoom.clamp(10.0, 16.0);
      final shift = (14 - zoom.round()).clamp(0, 14);
      final span = (0.02 * (1 << shift)).clamp(0.02, 0.10);
      bounds = [
        lat - span, // south
        lon - span, // west
        lat + span, // north
        lon + span, // east
      ];
    }
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => OfflineRegionsScreen(currentBounds: bounds),
      ),
    );
  }
  // ── NL Crown Titles (live GeoJSON, Land Overlay) ──────────────────
  /// Loads NL Crown Titles for the visible area (zoom 12+) while Land
  /// Overlay is on, and removes them elsewhere or when zoomed out.
  Future<void> _syncNlCrownTitlesForView() async {
    final map = _mapboxMap;
    if (map == null) return;
    if (!_landOverlayEnabled) {
      await _removeNlCrownTitles();
      return;
    }
    final seq = ++_nlCrownTitlesSeq;
    bool current() =>
        mounted &&
        _landOverlayEnabled &&
        seq == _nlCrownTitlesSeq &&
        identical(map, _mapboxMap);
    try {
      final cam = await map.getCameraState();
      if (!current()) return;
      final c = cam.center.coordinates;
      if (cam.zoom < NlCrownTitlesService.minZoom ||
          !NlCrownTitlesService.inNewfoundlandLabrador(
            c.lat.toDouble(),
            c.lng.toDouble(),
          )) {
        await _removeNlCrownTitles();
        return;
      }
      final vb = await map.coordinateBoundsForCamera(
        CameraOptions(
          center: cam.center,
          zoom: cam.zoom,
          bearing: cam.bearing,
          pitch: cam.pitch,
        ),
      );
      if (!current()) return;
      final sw = vb.southwest.coordinates;
      final ne = vb.northeast.coordinates;
      var west = sw.lng.toDouble();
      var east = ne.lng.toDouble();
      if (east < west) {
        west = c.lng.toDouble() - 0.1;
        east = c.lng.toDouble() + 0.1;
      }
      final bounds = [west, sw.lat.toDouble(), east, ne.lat.toDouble()];
      final geojson = await NlCrownTitlesService.instance.fetchViewport(bounds);
      if (!current()) return;
      if (geojson == null) return; // offline: keep whatever is drawn
      await _enqueueNlCrownTitles(() async {
        if (!current()) return;
        try {
          await _setNlCrownTitlesData(map.style, geojson, current);
        } catch (e) {
          if (!_landOverlayEnabled) {
            await _clearNlCrownTitles(map.style);
          }
          rethrow;
        }
      });
    } catch (e) {
      debugPrint('[NlCrownTitles] sync failed: $e');
    }
  }

  /// Serializes drawing and removal so a removal always runs after any
  /// style update that was already in progress.
  Future<void> _enqueueNlCrownTitles(Future<void> Function() op) {
    final next = _nlCrownTitlesMapQueue.then((_) => op());
    _nlCrownTitlesMapQueue = next.then<void>(
      (_) {},
      onError: (Object _) {},
    );
    return next;
  }

  Future<void> _setNlCrownTitlesData(
    StyleManager style,
    String geojson,
    bool Function() current,
  ) async {
    final sourceExists = await style.styleSourceExists(
      NlCrownTitlesService.sourceId,
    );
    if (!current()) return;
    _nlCrownTitlesMayExist = true;
    if (sourceExists) {
      await style.setStyleSourceProperty(
        NlCrownTitlesService.sourceId,
        'data',
        geojson,
      );
    } else {
      await style.addSource(
        GeoJsonSource(
            id: NlCrownTitlesService.sourceId,
            data: geojson,
            attribution: NlCrownTitlesService.attribution,
          ),
      );
    }
    if (!current()) {
      await _clearStaleNlCrownTitles(style);
      return;
    }

    final layers = <Layer>[
      FillLayer(
        id: NlCrownTitlesService.fillLayerId,
        sourceId: NlCrownTitlesService.sourceId,
        minZoom: NlCrownTitlesService.minZoom,
        filter: NlCrownTitlesService.crownFilter,
        fillColor: 0xFF2ECC40,
        fillOpacity: 0.22,
      ),
      LineLayer(
        id: NlCrownTitlesService.lineLayerId,
        sourceId: NlCrownTitlesService.sourceId,
        minZoom: NlCrownTitlesService.minZoom,
        filter: NlCrownTitlesService.crownFilter,
        lineColor: 0xFF148C1E,
        lineWidth: 1.4,
        lineOpacity: 0.9,
      ),
      // Granted, now private: an orange outline that is still tappable.
      FillLayer(
        id: NlCrownTitlesService.grantFillLayerId,
        sourceId: NlCrownTitlesService.sourceId,
        minZoom: NlCrownTitlesService.minZoom,
        filter: NlCrownTitlesService.grantFilter,
        fillColor: 0xFFF39C12,
        fillOpacity: 0.06,
      ),
      LineLayer(
        id: NlCrownTitlesService.grantLineLayerId,
        sourceId: NlCrownTitlesService.sourceId,
        minZoom: NlCrownTitlesService.minZoom,
        filter: NlCrownTitlesService.grantFilter,
        lineColor: 0xFFF39C12,
        lineWidth: 1.2,
        lineOpacity: 0.9,
      ),
    ];
    for (final layer in layers) {
      final exists = await style.styleLayerExists(layer.id);
      if (!current()) {
        await _clearStaleNlCrownTitles(style);
        return;
      }
      if (!exists) {
        await style.addLayer(layer);
        if (!current()) {
          await _clearStaleNlCrownTitles(style);
          return;
        }
      }
    }
    if (!current()) {
      await _clearStaleNlCrownTitles(style);
      return;
    }
    _nlCrownTitlesShown = true;
  }

  /// A newer viewport in NL will redraw any missing layers. If the overlay
  /// was turned off or the user left NL, remove whatever was just drawn.
  Future<void> _clearStaleNlCrownTitles(StyleManager style) async {
    if (!mounted || !_landOverlayEnabled || !_nlCrownTitlesShown) {
      await _clearNlCrownTitles(style);
    }
  }

  Future<void> _removeNlCrownTitles() {
    final map = _mapboxMap;
    _nlCrownTitlesSeq++;
    _nlCrownTitlesShown = false;
    if (map == null) return Future<void>.value();
    return _enqueueNlCrownTitles(() => _clearNlCrownTitles(map.style));
  }

  Future<void> _clearNlCrownTitles(StyleManager style) async {
    _nlCrownTitlesShown = false;
    if (!_nlCrownTitlesMayExist) return;
    _nlCrownTitlesMayExist = false;
    for (final id in [
      NlCrownTitlesService.grantLineLayerId,
      NlCrownTitlesService.grantFillLayerId,
      NlCrownTitlesService.lineLayerId,
      NlCrownTitlesService.fillLayerId,
    ]) {
      try {
        if (await style.styleLayerExists(id)) {
          await style.removeStyleLayer(id);
        }
      } catch (_) {}
    }
    try {
      if (await style.styleSourceExists(NlCrownTitlesService.sourceId)) {
        await style.removeStyleSource(NlCrownTitlesService.sourceId);
      }
    } catch (_) {}
  }

  /// Long-press "Parcel & Land Info" in NL while Crown titles are shown.
  Future<void> _inspectNlCrownTitleAt(double lat, double lon) async {
    final res = await NlCrownTitlesService.instance.queryPoint(lat, lon);
    if (!mounted) return;
    if (res.failed) {
      AppNotification.info(
        context,
        'Crown title lookup requires an internet connection or the NL map server is temporarily unavailable.',
        duration: const Duration(seconds: 4),
      );
      return;
    }
    final hit = res.hit;
    if (hit == null) {
      AppNotification.info(
        context,
        'No Crown title at this spot.',
        duration: const Duration(seconds: 3),
      );
      return;
    }
    _showParcelInfoSheet(
      ParcelFeatureInfo(
        acres: hit.acres,
        region: 'ca-nl',
        source: NlCrownTitlesService.attribution,
        regionHasOwner: false,
        isCrownLand: !hit.isGrant,
        crownLandName: 'Newfoundland and Labrador Crown title (${hit.label})',
        landStatusLabel: hit.isGrant
            ? 'Granted, now private (Newfoundland and Labrador: ${hit.label})'
            : null,
      ),
      lat: lat,
      lon: lon,
    );
  }

  /// Tap on a drawn NL Crown title: reports the Crown title type and number.
  Future<bool> _tryInspectNlCrownTitle(
    MapContentGestureContext gesture,
    double lat,
    double lon,
  ) async {
    final map = _mapboxMap;
    if (map == null || !_landOverlayEnabled || !_nlCrownTitlesShown) {
      return false;
    }
    NlCrownTitleHit? drawn;
    try {
      final hits = await map.queryRenderedFeatures(
        RenderedQueryGeometry.fromScreenCoordinate(gesture.touchPosition),
        RenderedQueryOptions(
          layerIds: [
            NlCrownTitlesService.grantFillLayerId,
            NlCrownTitlesService.fillLayerId,
          ],
          filter: null,
        ),
      );
      final drawnHit = hits.where((h) => h != null).firstOrNull;
      if (drawnHit == null) return false;
      drawn = NlCrownTitlesService.parseDrawnFeature(
        drawnHit.queriedFeature.feature['properties'],
      );
    } catch (e) {
      debugPrint('[NlCrownTitles] queryRenderedFeatures failed: $e');
      return false;
    }
    final res = await NlCrownTitlesService.instance.queryPoint(lat, lon);
    if (!mounted) return true;
    if (!_landOverlayEnabled || !_nlCrownTitlesShown) return true;
    // If the lookup failed or found nothing at a simplified edge, use the
    // title details already carried by the drawn feature.
    final shown = res.hit ?? drawn;
    _showParcelInfoSheet(
      ParcelFeatureInfo(
        acres: shown?.acres,
        region: 'ca-nl',
        source: NlCrownTitlesService.attribution,
        regionHasOwner: false,
        isCrownLand: shown?.isGrant != true,
        crownLandName: shown == null
            ? 'Newfoundland and Labrador Crown title'
            : 'Newfoundland and Labrador Crown title (${shown.label})',
        landStatusLabel: shown?.isGrant == true
            ? 'Granted, now private (Newfoundland and Labrador: ${shown!.label})'
            : null,
      ),
      lat: lat,
      lon: lon,
    );
    return true;
  }
}
