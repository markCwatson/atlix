part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Clustered campsites map layer + Camping menu handlers for [_MapScreenState].
extension _MapScreenCampingOverlay on _MapScreenState {
  static const _campSrcId = 'camping-sites-source';
  static const _campClusterCircleId = 'camping-cluster-circles';
  static const _campClusterCountId = 'camping-cluster-counts';
  static const _campPinCircleId = 'camping-pin-circles';
  static const _campPinLabelId = 'camping-pin-labels';
  static const double _individualSiteMinZoom = 14.0;
  static const double _liveFetchMinZoom = 6.5;

  Widget _campingButton({required bool isPro}) {
    return SizedBox(
      width: 44,
      height: 44,
      child: FloatingActionButton(
        key: const Key('left-tool-camping'),
        heroTag: 'camping_menu',
        mini: true,
        tooltip: 'Camping',
        backgroundColor: _campingOverlayEnabled
            ? Colors.orangeAccent
            : (isPro ? Colors.black87 : Colors.grey[800]!),
        onPressed: () => _showCampingMenu(context, isPro: isPro),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(
              Icons.cabin,
              color: _campingOverlayEnabled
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
    );
  }

  Future<void> _showCampingMenu(BuildContext context, {required bool isPro}) async {
    final areas = await CampingStorageService.instance.listOfflineAreas();
    if (!context.mounted) return;
    showToolbarSheet<void>(
      context,
      builder: (ctx) => CampingMenuSheet(
        isPro: isPro,
        layerEnabled: _campingOverlayEnabled,
        visibleSiteCount: _campingVisibleSites.length,
        downloadedAreaCount: areas.length,
        filter: _campingFilter,
        onToggleLayer: () {
          Navigator.pop(ctx);
          _closeMapMenu();
          _toggleCampingOverlay();
        },
        onDownloadArea: () {
          Navigator.pop(ctx);
          _showCampingDownloadSheet();
        },
        onFilters: () {
          Navigator.pop(ctx);
          _showCampingFilters();
        },
        onNearestCamps: () {
          Navigator.pop(ctx);
          _openNearestCamps();
        },
        onMyCamps: () {
          Navigator.pop(ctx);
          _openMyCamps();
        },
        onCampingTrips: () {
          Navigator.pop(ctx);
          _openCampingTrips();
        },
        onUpgrade: () {
          Navigator.pop(ctx);
          _showUpgradeSheet(context);
        },
      ),
    );
  }

  Future<void> _toggleCampingOverlay() async {
    final next = !_campingOverlayEnabled;
    setState(() => _campingOverlayEnabled = next);
    if (next) {
      await _refreshCampingLayer(fetchOnline: true);
    } else {
      await _removeCampingLayers();
    }
  }

  void _onCampingMapIdle() {
    if (!_campingOverlayEnabled) return;
    _campingIdleTimer?.cancel();
    _campingIdleTimer = Timer(const Duration(milliseconds: 450), () {
      if (mounted && _campingOverlayEnabled) {
        unawaited(_refreshCampingLayer(fetchOnline: true));
      }
    });
  }

  Future<({double minLat, double minLon, double maxLat, double maxLon, double zoom})?>
  _currentCampingBounds() async {
    final map = _mapboxMap;
    if (map == null) return null;
    try {
      final cam = await map.getCameraState();
      final bounds = await map.coordinateBoundsForCamera(
        CameraOptions(
          center: cam.center,
          zoom: cam.zoom,
          bearing: cam.bearing,
          pitch: cam.pitch,
        ),
      );
      final sw = bounds.southwest.coordinates;
      final ne = bounds.northeast.coordinates;
      return (
        minLat: sw.lat.toDouble(),
        minLon: sw.lng.toDouble(),
        maxLat: ne.lat.toDouble(),
        maxLon: ne.lng.toDouble(),
        zoom: cam.zoom,
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<Campsite>> _loadAllLocalCampsites() async {
    final offline = await CampingStorageService.instance.loadAllOfflineSites();
    final myCamps = await CampingStorageService.instance.loadMyCamps();
    final ridb = await CampsiteFetchService.instance.loadRidbAll();
    final cached = await CampsiteCacheService.instance.allStoredSites();
    return deduplicateCampsites([...ridb, ...cached, ...offline, ...myCamps]);
  }

  /// True when a campsites refresh may keep going: the layer is still on and
  /// the screen is still mounted. Checked again after every await so a
  /// refresh that was in flight when Campsites was turned off never puts the
  /// layer back.
  bool get _campingRefreshCurrent =>
      mounted && _campingOverlayEnabled && _mapboxMap != null;

  Future<void> _refreshCampingLayer({required bool fetchOnline}) async {
    if (!_campingOverlayEnabled || _mapboxMap == null || !mounted) return;
    final bounds = await _currentCampingBounds();
    if (!_campingRefreshCurrent) return;
    final zoom = bounds?.zoom ?? _mapZoom;

    final combined = <Campsite>[];
    // Always load offline downloaded sites + My Camps
    final offline = await CampingStorageService.instance.loadAllOfflineSites();
    if (!_campingRefreshCurrent) return;
    final myCamps = await CampingStorageService.instance.loadMyCamps();
    if (!_campingRefreshCurrent) return;
    combined.addAll(offline);
    combined.addAll(myCamps);

    if (bounds != null) {
      // Bundled RIDB works 100% offline
      final ridb = await CampsiteFetchService.instance.queryRidbInBounds(
        minLat: bounds.minLat,
        minLon: bounds.minLon,
        maxLat: bounds.maxLat,
        maxLon: bounds.maxLon,
      );
      if (!_campingRefreshCurrent) return;
      combined.addAll(ridb);

      // Tiles already saved from the Atlix VPS cache (works offline).
      combined.addAll(
        await CampsiteCacheService.instance.storedSitesInBounds(
          minLat: bounds.minLat,
          minLon: bounds.minLon,
          maxLat: bounds.maxLat,
          maxLon: bounds.maxLon,
        ),
      );
      if (!_campingRefreshCurrent) return;

      // Atlix VPS cache first, falling back to live ESRI fetch, when zoomed in enough
      if (fetchOnline && zoom >= _liveFetchMinZoom) {
        try {
          final res = await CampsiteFetchService.instance.fetchInBounds(
            minLat: bounds.minLat,
            minLon: bounds.minLon,
            maxLat: bounds.maxLat,
            maxLon: bounds.maxLon,
            includeOnlineSources: true,
          );
          _campingLiveCache = res.sites;
        } catch (e) {
          debugPrint('[Camping] live fetch skipped/offline: $e');
        }
        if (!_campingRefreshCurrent) return;
      }
    }
    if (!_campingRefreshCurrent) return;
    combined.addAll(_campingLiveCache);

    final deduped = deduplicateCampsites(combined);
    final showIndividuals = zoom >= _individualSiteMinZoom;
    final filtered = deduped.where((s) {
      if (!showIndividuals && s.type == CampsiteType.individualSite) {
        return false;
      }
      return _campingFilter.matches(s);
    }).toList();

    _campingById
      ..clear()
      ..addEntries(filtered.map((s) => MapEntry(s.id, s)));
    if (mounted) {
      setState(() => _campingVisibleSites = filtered);
    }
    await _syncCampingGeoJson(filtered);
    // Turned off while the layers were being written: take them off again.
    if (mounted && !_campingOverlayEnabled) {
      await _removeCampingLayers();
    }
  }

  String _buildCampingGeoJson(List<Campsite> sites) {
    final features = sites.map((s) {
      final color = s.isMyCamp
          ? '#00E5FF'
          : switch (s.type) {
              CampsiteType.developed => '#4CAF50',
              CampsiteType.individualSite => '#26A69A',
              CampsiteType.primitiveDispersed => '#FFB300',
            };
      return {
        'type': 'Feature',
        'geometry': {
          'type': 'Point',
          'coordinates': [s.lon, s.lat],
        },
        'properties': {
          'id': s.id,
          'name': s.name,
          'color': color,
          'kind': s.type.name,
        },
      };
    }).toList();
    return jsonEncode({'type': 'FeatureCollection', 'features': features});
  }

  Future<void> _syncCampingGeoJson(List<Campsite> sites) async {
    final map = _mapboxMap;
    if (map == null || !mounted) return;
    final geoJson = _buildCampingGeoJson(sites);
    try {
      final exists = await map.style.styleSourceExists(_campSrcId);
      if (!_campingOverlayEnabled) return;
      if (exists) {
        final src = await map.style.getSource(_campSrcId) as GeoJsonSource;
        if (!_campingOverlayEnabled) return;
        await src.updateGeoJSON(geoJson);
        if (!_campingOverlayEnabled) return;
        return;
      }
      await map.style.addSource(
        GeoJsonSource(
          id: _campSrcId,
          data: geoJson,
          cluster: true,
          clusterRadius: 48,
          clusterMaxZoom: 13,
        ),
      );
      if (!_campingOverlayEnabled) return;
      await map.style.addLayer(
        CircleLayer(
          id: _campClusterCircleId,
          sourceId: _campSrcId,
          filter: ['has', 'point_count'],
          circleColor: 0xFF2E7D32,
          circleRadius: 18.0,
          circleStrokeColor: 0xFFFFFFFF,
          circleStrokeWidth: 2.0,
        ),
      );
      if (!_campingOverlayEnabled) return;
      await map.style.addLayer(
        SymbolLayer(
          id: _campClusterCountId,
          sourceId: _campSrcId,
          filter: ['has', 'point_count'],
          textFieldExpression: ['get', 'point_count_abbreviated'],
          textSize: 12.0,
          textColor: 0xFFFFFFFF,
        ),
      );
      if (!_campingOverlayEnabled) return;
      await map.style.addLayer(
        CircleLayer(
          id: _campPinCircleId,
          sourceId: _campSrcId,
          filter: ['!', ['has', 'point_count']],
          circleColorExpression: ['get', 'color'],
          circleRadius: 7.5,
          circleStrokeColor: 0xFF111111,
          circleStrokeWidth: 2.0,
        ),
      );
      if (!_campingOverlayEnabled) return;
      await map.style.addLayer(
        SymbolLayer(
          id: _campPinLabelId,
          sourceId: _campSrcId,
          filter: ['!', ['has', 'point_count']],
          minZoom: 10.5,
          textFieldExpression: ['get', 'name'],
          textSize: 11.0,
          textOffset: [0.0, 1.35],
          textColor: 0xFFFFFFFF,
          textHaloColor: 0xCC000000,
          textHaloWidth: 1.2,
        ),
      );
      if (!_campingOverlayEnabled) return;
    } catch (e) {
      debugPrint('[Camping] layer sync failed: $e');
    }
  }

  Future<void> _removeCampingLayers() async {
    final map = _mapboxMap;
    if (map == null) return;
    for (final layerId in [
      _campPinLabelId,
      _campPinCircleId,
      _campClusterCountId,
      _campClusterCircleId,
    ]) {
      try {
        if (await map.style.styleLayerExists(layerId)) {
          await map.style.removeStyleLayer(layerId);
        }
      } catch (_) {}
    }
    try {
      if (await map.style.styleSourceExists(_campSrcId)) {
        await map.style.removeStyleSource(_campSrcId);
      }
    } catch (_) {}
  }

  Future<bool> _tryInspectCampsite(
    MapContentGestureContext gesture,
    double lat,
    double lon,
  ) async {
    final map = _mapboxMap;
    if (!_campingOverlayEnabled || map == null) return false;
    try {
      final pt = gesture.touchPosition;
      final box = ScreenBox(
        min: ScreenCoordinate(x: pt.x - 20, y: pt.y - 20),
        max: ScreenCoordinate(x: pt.x + 20, y: pt.y + 20),
      );
      final pinHits = await map.queryRenderedFeatures(
        RenderedQueryGeometry.fromScreenBox(box),
        RenderedQueryOptions(layerIds: [_campPinCircleId], filter: null),
      );
      if (pinHits.isNotEmpty) {
        final feat = pinHits.first?.queriedFeature.feature;
        final props = feat?['properties'];
        final id = props is Map ? props['id'] as String? : null;
        final site = id != null ? _campingById[id] : null;
        if (site != null && mounted) {
          _showCampsiteInfo(site);
          return true;
        }
      }
      final clusterHits = await map.queryRenderedFeatures(
        RenderedQueryGeometry.fromScreenBox(box),
        RenderedQueryOptions(layerIds: [_campClusterCircleId], filter: null),
      );
      if (clusterHits.isNotEmpty) {
        final cam = await map.getCameraState();
        await map.flyTo(
          CameraOptions(
            center: Point(coordinates: Position(lon, lat)),
            zoom: (cam.zoom + 2.2).clamp(4.0, 16.0),
          ),
          MapAnimationOptions(duration: 350),
        );
        return true;
      }
    } catch (e) {
      debugPrint('[Camping] tap inspection failed: $e');
    }
    return false;
  }

  void _showCampsiteInfo(Campsite site) {
    final units = context.read<UnitsCubit>().state;
    final hereLat = _effectiveLat;
    final hereLon = _effectiveLon;
    final dist = (hereLat != null && hereLon != null)
        ? haversineDistanceMeters(hereLat, hereLon, site.lat, site.lon)
        : null;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.grey[900],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => CampsiteInfoSheet(
        site: site,
        units: units,
        distanceMeters: dist,
        onDirections: () => _startInAppDirections(
          site.lat,
          site.lon,
          name: site.name,
        ),
        onAddToTrip: () => _addCampsiteToTrip(site),
        onEditMyCamp: site.isMyCamp ? _openMyCamps : null,
        onDeleteMyCamp: site.isMyCamp
            ? () async {
                await CampingStorageService.instance.deleteMyCamp(site.id);
                if (site.photoPath != null) {
                  await SavedPhotoStore.waypoints.delete(site.photoPath!);
                }
                if (_campingOverlayEnabled) {
                  await _refreshCampingLayer(fetchOnline: false);
                }
              }
            : null,
      ),
    );
  }

  Future<void> _showCampingDownloadSheet() async {
    final areas = await CampingStorageService.instance.listOfflineAreas();
    if (!mounted) return;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.grey[900],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => OfflineCampingAreasSheet(
        areas: areas,
        onDownloadCurrentArea: (name) async {
          final b = await _currentCampingBounds();
          if (b == null) {
            throw Exception('Map bounds unavailable');
          }
          final res = await CampsiteFetchService.instance.fetchInBounds(
            minLat: b.minLat,
            minLon: b.minLon,
            maxLat: b.maxLat,
            maxLon: b.maxLon,
            includeOnlineSources: true,
          );
          final area = OfflineCampingArea(
            id: const Uuid().v4(),
            name: name,
            minLat: b.minLat,
            minLon: b.minLon,
            maxLat: b.maxLat,
            maxLon: b.maxLon,
            siteCount: res.sites.length,
            downloadedAt: DateTime.now(),
          );
          await CampingStorageService.instance.saveOfflineArea(area, res.sites);
          if (!_campingOverlayEnabled && mounted) {
            setState(() => _campingOverlayEnabled = true);
          }
          await _refreshCampingLayer(fetchOnline: false);
          return res.sites.length;
        },
        onDeleteArea: (areaId) async {
          await CampingStorageService.instance.deleteOfflineArea(areaId);
          if (_campingOverlayEnabled) {
            await _refreshCampingLayer(fetchOnline: false);
          }
        },
        onZoomToArea: (area) async {
          _closeMapMenu();
          final centerLat = (area.minLat + area.maxLat) / 2;
          final centerLon = (area.minLon + area.maxLon) / 2;
          await _mapboxMap?.flyTo(
            CameraOptions(
              center: Point(coordinates: Position(centerLon, centerLat)),
              zoom: 10.0,
            ),
            MapAnimationOptions(duration: 400),
          );
        },
      ),
    );
    if (saved == true && mounted) {
      AppNotification.info(context, 'Campsites saved for offline use');
    }
  }

  void _showCampingFilters() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.grey[900],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => CampsiteFilterSheet(
        initial: _campingFilter,
        onApply: (next) {
          if (_campingOverlayEnabled) _closeMapMenu();
          setState(() => _campingFilter = next);
          if (_campingOverlayEnabled) {
            unawaited(_refreshCampingLayer(fetchOnline: false));
          }
        },
      ),
    );
  }

  Future<void> _openNearestCamps() async {
    final cam = await _mapboxMap?.getCameraState();
    final fromLat = _effectiveLat ?? cam?.center.coordinates.lat.toDouble() ?? 39.8283;
    final fromLon = _effectiveLon ?? cam?.center.coordinates.lng.toDouble() ?? -98.5795;
    final sites = deduplicateCampsites([
      ...await _loadAllLocalCampsites(),
      ..._campingVisibleSites,
    ]);
    if (!mounted) return;
    final units = context.read<UnitsCubit>().state;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NearestCampsScreen(
          fromLat: fromLat,
          fromLon: fromLon,
          sites: sites,
          filter: _campingFilter,
          units: units,
          onShowOnMap: _focusOnCampsite,
          onDirections: (s) => _startInAppDirections(s.lat, s.lon, name: s.name),
          onAddToTrip: _addCampsiteToTrip,
        ),
      ),
    );
  }

  Future<void> _openMyCamps() async {
    final cam = await _mapboxMap?.getCameraState();
    final lat = _effectiveLat ?? cam?.center.coordinates.lat.toDouble() ?? 39.8283;
    final lon = _effectiveLon ?? cam?.center.coordinates.lng.toDouble() ?? -98.5795;
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MyCampsScreen(
          defaultLat: lat,
          defaultLon: lon,
          onShowOnMap: _focusOnCampsite,
          onChanged: () {
            if (_campingOverlayEnabled) {
              unawaited(_refreshCampingLayer(fetchOnline: false));
            }
          },
        ),
      ),
    );
  }

  Future<void> _openCampingTrips() async {
    final sites = deduplicateCampsites([
      ...await _loadAllLocalCampsites(),
      ..._campingVisibleSites,
    ]);
    if (!mounted) return;
    final units = context.read<UnitsCubit>().state;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CampingTripsScreen(
          availableSites: sites,
          units: units,
          onDirections: (s) => _startInAppDirections(s.lat, s.lon, name: s.name),
          mapHooks: _campingTripHooks,
        ),
      ),
    );
    await _refreshShownCampingTrip();
  }

  Future<void> _addCampsiteToTrip(Campsite site) async {
    final trips = await CampingStorageService.instance.loadTrips();
    if (!mounted) return;
    if (trips.isEmpty) {
      final now = DateTime.now();
      final trip = CampingTrip(
        id: const Uuid().v4(),
        name: '${site.name} Trip',
        nights: [
          CampingTripNight(
            id: const Uuid().v4(),
            nightNumber: 1,
            campName: site.name,
            lat: site.lat,
            lon: site.lon,
            campsiteId: site.id,
            sourceLabel: site.agency,
          ),
        ],
        packingList: defaultCampingPackingList(),
        createdAt: now,
        updatedAt: now,
      );
      await CampingStorageService.instance.saveTrip(trip);
      if (mounted) {
        AppNotification.info(context, 'Created camping trip with ${site.name}');
      }
      return;
    }
    final chosen = await showModalBottomSheet<CampingTrip>(
      context: context,
      backgroundColor: Colors.grey[900],
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Add Night to Camping Trip',
                style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
            for (final t in trips)
              ListTile(
                title: Text(t.name, style: const TextStyle(color: Colors.white)),
                subtitle: Text('${t.nights.length} nights', style: const TextStyle(color: Colors.white54)),
                onTap: () => Navigator.of(ctx).pop(t),
              ),
          ],
        ),
      ),
    );
    if (chosen == null) return;
    final nextNight = CampingTripNight(
      id: const Uuid().v4(),
      nightNumber: chosen.nights.length + 1,
      campName: site.name,
      lat: site.lat,
      lon: site.lon,
      campsiteId: site.id,
      sourceLabel: site.agency,
    );
    await CampingStorageService.instance.saveTrip(
      chosen.copyWith(nights: [...chosen.nights, nextNight]),
    );
    if (mounted) {
      AppNotification.info(context, 'Added ${site.name} to ${chosen.name}');
    }
  }

  Future<void> _focusOnCampsite(Campsite site) async {
    _closeMapMenu();
    if (!_campingOverlayEnabled) {
      setState(() => _campingOverlayEnabled = true);
      await _refreshCampingLayer(fetchOnline: false);
    }
    await _mapboxMap?.flyTo(
      CameraOptions(
        center: Point(coordinates: Position(site.lon, site.lat)),
        zoom: 13.5,
      ),
      MapAnimationOptions(duration: 450),
    );
  }
}
