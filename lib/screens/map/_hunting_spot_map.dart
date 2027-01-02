part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Active Hunting Spot map mode: opened when selecting a stand from the
/// Stands page. Focuses camera on the whole spot, renders spot layers
/// according to [HuntingSpot.visibility], and displays [HuntingSpotMapCard].
extension _MapScreenHuntingSpotMap on _MapScreenState {
  static const _spotWalkInSrc = 'hunting-spot-walkin-src';
  static const _spotWalkInLayer = 'hunting-spot-walkin-line';
  static const _spotMeasureSrc = 'hunting-spot-measure-src';
  static const _spotMeasureLayer = 'hunting-spot-measure-line';
  static const _spotMeasureLabelSrc = 'hunting-spot-measure-label-src';
  static const _spotMeasureLabelLayer = 'hunting-spot-measure-label';
  static const _spotBallisticSrc = 'hunting-spot-ballistic-src';
  static const _spotBallisticLayer = 'hunting-spot-ballistic-line';
  static const _spotRingSrc = 'hunting-spot-ring-src';
  static const _emptyFc = '{"type":"FeatureCollection","features":[]}';

  /// Opens [stand]'s full hunting spot on the map, closing the tools menu.
  /// When [showAll] is true, forces every spot visibility toggle ON.
  Future<void> _openHuntingSpotOnMap(Poi stand, {bool showAll = false}) async {
    await _closeStandGroupMapView(redraw: false);
    _abandonSpotCardFlow();
    _closeMapMenu();
    _cancelPoiMove();
    _cancelSpotParkingPick();
    if (_hikerTools.measure.active) _stopMeasureMode();

    final gen = ++_huntingSpotOpenGen;
    final initialSpot = await HuntingSpotService.instance.ensureSpotForStand(stand);
    if (!mounted || initialSpot == null || gen != _huntingSpotOpenGen) return;
    final spot = (showAll && !initialSpot.visibility.allVisible)
        ? (await HuntingSpotService.instance.updateVisibility(
              initialSpot.id,
              HuntingSpotVisibility.allOn,
            ) ??
            initialSpot)
        : initialSpot;
    if (!mounted || gen != _huntingSpotOpenGen) return;
    final allPois = await _poiService.loadAll();
    final windData = await _ensureStandWindWeather();
    // Closed, or another spot opened, while loading.
    if (!mounted || gen != _huntingSpotOpenGen) return;

    final poiById = {for (final p in allPois) p.id: p};
    final freshStand = poiById[stand.id] ?? stand;
    final parking = spot.parkingPoiId != null ? poiById[spot.parkingPoiId!] : null;
    final linked = [
      for (final id in spot.linkedPoiIds)
        if (poiById[id] != null) poiById[id]!,
    ];
    final routes = context.read<GpxRouteCubit>().state.routes;
    final walkIn =
        (spot.walkInRouteId != null
            ? routes.where((r) => r.id == spot.walkInRouteId).firstOrNull
            : null) ??
        // A walk-in the hunter deliberately cleared stays cleared.
        (spot.walkInRouteDetached
            ? null
            : routes.where((r) => r.targetPoiId == freshStand.id).firstOrNull);

    final weather =
        windData.weather ??
        LocationWeatherService.instance.peek(
          freshStand.latitude,
          freshStand.longitude,
        );
    final hasWind = weather != null || _standWindUserWindActive;
    final rating = hasWind
        ? StandWindService.rateStand(
            stand: freshStand,
            windDirectionDeg: windData.dir,
            windSpeedMph: windData.speed,
          )
        : null;
    final forecast = weather != null && weather.dayKeys.isNotEmpty
        ? HuntForecastService.forDay(
            weather: weather,
            dateKey: weather.dayKeys.first,
            latitude: freshStand.latitude,
            longitude: freshStand.longitude,
            species: HuntSpecies.forStandType(freshStand.typeId),
          )
        : null;
    final sunTimes = SunMoonCalc.sunTimes(
      DateTime.now(),
      freshStand.latitude,
      freshStand.longitude,
    );

    _spotCardAssets.cardMinimized = false;
    setState(() {
      _activeHuntingSpot = spot;
      _activeHuntingSpotStand = freshStand;
      _activeHuntingSpotParking = parking;
      _activeHuntingSpotWalkIn = walkIn;
      _activeHuntingSpotLinkedPois = linked;
      _activeHuntingSpotRating = rating;
      _activeHuntingSpotForecast = forecast;
      _activeHuntingSpotSunTimes = sunTimes;
      _activeHuntingSpotUtcOffsetSec = weather?.utcOffsetSeconds;
    });
    _loadActiveSpotWalkInElevation(walkIn);

    await _redrawPoiPins();
    await _renderActiveHuntingSpotLayers();
    await _focusActiveHuntingSpotCamera();
  }

  Future<void> _updateActiveSpotVisibility(
    HuntingSpotVisibility visibility,
  ) async {
    final spot = _activeHuntingSpot;
    if (spot == null) return;
    final updated = await HuntingSpotService.instance.updateVisibility(
      spot.id,
      visibility,
    );
    if (!mounted || updated == null) return;
    final pinsChanged =
        spot.visibility.showParking != updated.visibility.showParking ||
        spot.visibility.showLinkedPois != updated.visibility.showLinkedPois;
    setState(() => _activeHuntingSpot = updated);
    if (pinsChanged) {
      await _redrawPoiPins();
    }
    await _renderActiveHuntingSpotLayers();
  }

  Future<void> _closeHuntingSpotOnMap() async {
    _huntingSpotOpenGen++;
    if (_activeHuntingSpot == null) return;
    _spotCardAssets.cardMinimized = false;
    _spotCardAssets.walkInProfile = null;
    _spotCardAssets.walkInElevationLoading = false;
    _spotCardAssets.walkInElevationGen++;
    setState(() {
      _activeHuntingSpot = null;
      _activeHuntingSpotStand = null;
      _activeHuntingSpotParking = null;
      _activeHuntingSpotWalkIn = null;
      _activeHuntingSpotLinkedPois = const [];
      _activeHuntingSpotRating = null;
      _activeHuntingSpotForecast = null;
      _activeHuntingSpotSunTimes = null;
      _activeHuntingSpotUtcOffsetSec = null;
    });
    await _redrawPoiPins();
    await _clearHuntingSpotMapLayers();
    if (_is3DEnabled) unawaited(_syncShotLines3d());
    // Put the cone and tick overlay back to what the Layers toggle says.
    if (_standWindConesEnabled) {
      await _refreshStandWindCones();
    } else {
      await _standWindLayerQueue.clear(_clearStandWindLayers);
    }
  }

  /// Reloads the open card's stand, parking, linked waypoints and walk-in
  /// after they change (good winds edited, links managed, waypoints moved).
  Future<void> _refreshActiveHuntingSpot() async {
    final stand = _activeHuntingSpotStand;
    if (_activeHuntingSpot == null || stand == null) return;
    final gen = _huntingSpotOpenGen;
    final allPois = await _poiService.loadAll();
    final freshStand = allPois.where((p) => p.id == stand.id).firstOrNull;
    final spot = await HuntingSpotService.instance.getByStandPoiId(stand.id);
    if (!mounted || gen != _huntingSpotOpenGen || _activeHuntingSpot == null) {
      return;
    }
    if (freshStand == null || !StandWindService.isStand(freshStand)) {
      await _closeHuntingSpotOnMap();
      return;
    }
    if (spot == null) return;
    final poiById = {for (final p in allPois) p.id: p};
    final routes = context.read<GpxRouteCubit>().state.routes;
    final walkIn =
        (spot.walkInRouteId != null
            ? routes.where((r) => r.id == spot.walkInRouteId).firstOrNull
            : null) ??
        (spot.walkInRouteDetached
            ? null
            : routes.where((r) => r.targetPoiId == freshStand.id).firstOrNull);
    final wind = _activeStandWindVector();
    final hasWind =
        _standWindWeather != null ||
        _standWindUserWindActive ||
        LocationWeatherService.instance.peek(
              freshStand.latitude,
              freshStand.longitude,
            ) !=
            null;
    setState(() {
      _activeHuntingSpot = spot;
      _activeHuntingSpotStand = freshStand;
      _activeHuntingSpotParking =
          spot.parkingPoiId != null ? poiById[spot.parkingPoiId!] : null;
      _activeHuntingSpotLinkedPois = [
        for (final id in spot.linkedPoiIds)
          if (poiById[id] != null) poiById[id]!,
      ];
      _activeHuntingSpotWalkIn = walkIn;
      _activeHuntingSpotRating = hasWind
          ? StandWindService.rateStand(
              stand: freshStand,
              windDirectionDeg: wind.dir,
              windSpeedMph: wind.speed,
            )
          : null;
    });
    _loadActiveSpotWalkInElevation(walkIn);
    await _redrawPoiPins();
    await _renderActiveHuntingSpotLayers();
  }

  void _loadActiveSpotWalkInElevation(GpxRoute? route) {
    final assets = _spotCardAssets;
    final gen = ++assets.walkInElevationGen;
    if (route == null) {
      assets.walkInProfile = null;
      assets.walkInElevationLoading = false;
      return;
    }
    final peek = StandRouteElevationLoader.instance.peekProfile(route);
    if (peek != null) {
      assets.walkInProfile = peek;
      assets.walkInElevationLoading = false;
      return;
    }
    assets.walkInProfile = RouteProfile.fromRoute(route);
    assets.walkInElevationLoading = true;
    unawaited(() async {
      final loaded = await StandRouteElevationLoader.instance.loadProfile(route);
      if (!mounted || gen != assets.walkInElevationGen) return;
      setState(() {
        assets.walkInProfile = loaded;
        assets.walkInElevationLoading = false;
      });
    }());
  }

  Future<bool> _handleSpotWalkInRouteTap(MapContentGestureContext gesture) async {
    final map = _mapboxMap;
    final spot = _activeHuntingSpot;
    final walkIn = _activeHuntingSpotWalkIn;
    if (map == null || spot == null || walkIn == null || !spot.visibility.showWalkInRoute) {
      return false;
    }
    try {
      final pt = gesture.touchPosition;
      const r = 18.0;
      final hits = await map.queryRenderedFeatures(
        RenderedQueryGeometry.fromScreenBox(
          ScreenBox(
            min: ScreenCoordinate(x: pt.x - r, y: pt.y - r),
            max: ScreenCoordinate(x: pt.x + r, y: pt.y + r),
          ),
        ),
        RenderedQueryOptions(layerIds: [_spotWalkInLayer], filter: null),
      );
      if (hits.isNotEmpty && mounted) {
        _showActiveSpotWalkInDetails();
        return true;
      }
    } catch (_) {}
    return false;
  }

  void _showActiveSpotWalkInDetails() {
    final walkIn = _activeHuntingSpotWalkIn;
    if (walkIn == null || !mounted) return;
    unawaited(
      showStandRouteDetailSheet(
        context,
        route: walkIn,
        profile: _spotCardAssets.walkInProfile,
        loadingElevation: _spotCardAssets.walkInElevationLoading,
        onFocusRoute: () => unawaited(_flyToGpxRoute(walkIn)),
        onEditRoute: () => unawaited(_spotCardPlanWalkIn(existing: walkIn)),
      ),
    );
  }

  Future<void> _focusActiveHuntingSpotCamera() async {
    final map = _mapboxMap;
    final stand = _activeHuntingSpotStand;
    final spot = _activeHuntingSpot;
    if (map == null || stand == null || spot == null) return;

    final lats = <double>[stand.latitude];
    final lons = <double>[stand.longitude];
    final vis = spot.visibility;

    if (vis.showParking && _activeHuntingSpotParking != null) {
      lats.add(_activeHuntingSpotParking!.latitude);
      lons.add(_activeHuntingSpotParking!.longitude);
    }
    if (vis.showLinkedPois) {
      for (final p in _activeHuntingSpotLinkedPois) {
        lats.add(p.latitude);
        lons.add(p.longitude);
      }
    }
    if (vis.showWalkInRoute && _activeHuntingSpotWalkIn != null) {
      for (final pt in _activeHuntingSpotWalkIn!.points) {
        lats.add(pt.lat);
        lons.add(pt.lon);
      }
    }
    if (vis.showMeasurements) {
      for (final m in spot.measurements) {
        for (final pt in m.points) {
          lats.add(pt.lat);
          lons.add(pt.lon);
        }
      }
    }
    if (vis.showBallistics) {
      for (final b in spot.ballisticSolutions) {
        if (b.hasMapCoordinates) {
          lats.add(b.shooterLat!);
          lons.add(b.shooterLon!);
          lats.add(b.targetLat!);
          lons.add(b.targetLon!);
        }
      }
    }

    _noteStartupExplicitTarget();
    final minLat = lats.reduce(math.min);
    final maxLat = lats.reduce(math.max);
    final minLon = lons.reduce(math.min);
    final maxLon = lons.reduce(math.max);

    if ((maxLat - minLat).abs() < 0.0003 && (maxLon - minLon).abs() < 0.0003) {
      await map.flyTo(
        CameraOptions(
          center: Point(coordinates: Position(stand.longitude, stand.latitude)),
          zoom: 15.5,
          padding: MbxEdgeInsets(top: 90, left: 32, bottom: 280, right: 32),
        ),
        MapAnimationOptions(duration: 600),
      );
      return;
    }

    try {
      final cam = await map.cameraForCoordinateBounds(
        CoordinateBounds(
          southwest: Point(coordinates: Position(minLon, minLat)),
          northeast: Point(coordinates: Position(maxLon, maxLat)),
          infiniteBounds: false,
        ),
        MbxEdgeInsets(top: 100, left: 48, bottom: 300, right: 48),
        0,
        0,
        16.5,
        null,
      );
      await map.flyTo(cam, MapAnimationOptions(duration: 650));
    } catch (_) {
      await map.flyTo(
        CameraOptions(
          center: Point(
            coordinates: Position((minLon + maxLon) / 2, (minLat + maxLat) / 2),
          ),
          zoom: 15.0,
          padding: MbxEdgeInsets(top: 90, left: 32, bottom: 280, right: 32),
        ),
        MapAnimationOptions(duration: 600),
      );
    }
  }

  Future<void> _renderActiveHuntingSpotLayers() async {
    final map = _mapboxMap;
    final spot = _activeHuntingSpot;
    final stand = _activeHuntingSpotStand;
    if (map == null || spot == null || stand == null) return;
    final vis = spot.visibility;
    final units = context.read<UnitsCubit>().state;

    // 1. Scent cone / good-wind ticks. The card's Cone and Ticks toggles only
    // affect this stand; the Layers toggle for all stands is left as it was.
    if (_standWindOverlayActive) {
      await _refreshStandWindCones();
    } else if (!_standWindConesEnabled) {
      await _standWindLayerQueue.clear(_clearStandWindLayers);
    }

    // 2. Walk-in route line
    final walkInFeatures = <Map<String, dynamic>>[];
    if (vis.showWalkInRoute && _activeHuntingSpotWalkIn != null) {
      for (final seg in _activeHuntingSpotWalkIn!.segments) {
        if (seg.length < 2) continue;
        walkInFeatures.add({
          'type': 'Feature',
          'properties': {},
          'geometry': {
            'type': 'LineString',
            'coordinates': [for (final p in seg) [p.lon, p.lat]],
          },
        });
      }
    }

    // 3. Saved measurement lines
    final measureFeatures = <Map<String, dynamic>>[];
    if (vis.showMeasurements) {
      for (final m in spot.measurements) {
        if (m.points.length < 2) continue;
        measureFeatures.add({
          'type': 'Feature',
          'properties': {'label': m.displayLabel},
          'geometry': {
            'type': 'LineString',
            'coordinates': [for (final p in m.points) [p.lon, p.lat]],
          },
        });
      }
    }

    // 4. Saved ballistic shot lines
    final ballisticFeatures = <Map<String, dynamic>>[];
    if (vis.showBallistics) {
      for (final b in spot.ballisticSolutions) {
        if (!b.hasMapCoordinates) continue;
        ballisticFeatures.add({
          'type': 'Feature',
          'properties': {'label': b.displayLabel},
          'geometry': {
            'type': 'LineString',
            'coordinates': [
              [b.shooterLon!, b.shooterLat!],
              [b.targetLon!, b.targetLat!],
            ],
          },
        });
      }
    }

    // Non-associated waypoints are hidden and stand assets are emphasized via
    // icon sizing in _poi.dart rather than drawing rings around pins.

    final style = map.style;
    await _upsertSpotLineLayer(
      style,
      _spotWalkInSrc,
      _spotWalkInLayer,
      jsonEncode({'type': 'FeatureCollection', 'features': walkInFeatures}),
      color: 0xFFFFB74D,
      width: 4.0,
    );
    await _upsertSpotLineLayer(
      style,
      _spotMeasureSrc,
      _spotMeasureLayer,
      jsonEncode({'type': 'FeatureCollection', 'features': measureFeatures}),
      color: 0xFF64FFDA,
      width: 3.0,
    );
    final measureLabelGeoJson = vis.showMeasurements
        ? MeasurementMapLabels.buildGeoJson(spot.measurements, units)
        : _emptyFc;
    await _upsertSpotLabelLayer(
      style,
      _spotMeasureLabelSrc,
      _spotMeasureLabelLayer,
      measureLabelGeoJson,
    );
    await _upsertSpotLineLayer(
      style,
      _spotBallisticSrc,
      _spotBallisticLayer,
      jsonEncode({'type': 'FeatureCollection', 'features': ballisticFeatures}),
      color: 0xFFFF7043,
      width: 3.0,
    );
    // Clear any legacy ring layer features if present.
    try {
      if (await style.styleSourceExists(_spotRingSrc)) {
        await style.setStyleSourceProperty(_spotRingSrc, 'data', _emptyFc);
      }
    } catch (_) {}
    // 3D: lift the spot's saved ballistic lines into the air.
    if (_is3DEnabled) unawaited(_syncShotLines3d());
  }

  Future<void> _upsertSpotLineLayer(
    StyleManager style,
    String srcId,
    String layerId,
    String geoJson, {
    required int color,
    required double width,
  }) async {
    try {
      if (await style.styleSourceExists(srcId)) {
        await style.setStyleSourceProperty(srcId, 'data', geoJson);
      } else {
        await style.addSource(GeoJsonSource(id: srcId, data: geoJson));
      }
      if (!await style.styleLayerExists(layerId)) {
        await style.addLayer(
          LineLayer(
            id: layerId,
            sourceId: srcId,
            lineColor: color,
            lineWidth: width,
            lineCap: LineCap.ROUND,
            lineJoin: LineJoin.ROUND,
          ),
        );
      }
    } catch (e) {
      debugPrint('[HuntingSpotMap] line layer $layerId failed: $e');
    }
  }

  Future<void> _upsertSpotLabelLayer(
    StyleManager style,
    String srcId,
    String layerId,
    String geoJson,
  ) async {
    try {
      if (await style.styleSourceExists(srcId)) {
        await style.setStyleSourceProperty(srcId, 'data', geoJson);
      } else {
        await style.addSource(GeoJsonSource(id: srcId, data: geoJson));
      }
      if (!await style.styleLayerExists(layerId)) {
        await style.addLayer(
          SymbolLayer(
            id: layerId,
            sourceId: srcId,
            textFieldExpression: ['get', 'label'],
            textSize: 13.0,
            textColor: Colors.white.toARGB32(),
            textHaloColor: Colors.black.toARGB32(),
            textHaloWidth: 1.5,
            textAnchor: TextAnchor.CENTER,
            textAllowOverlap: false,
            textIgnorePlacement: false,
            textPadding: 4.0,
            textMaxWidth: 14.0,
          ),
        );
      }
    } catch (e) {
      debugPrint('[HuntingSpotMap] label layer $layerId failed: $e');
    }
  }

  Future<void> _clearHuntingSpotMapLayers() async {
    final map = _mapboxMap;
    if (map == null) return;
    final style = map.style;
    for (final src in const [
      _spotWalkInSrc,
      _spotMeasureSrc,
      _spotMeasureLabelSrc,
      _spotBallisticSrc,
      _spotRingSrc,
    ]) {
      try {
        if (await style.styleSourceExists(src)) {
          await style.setStyleSourceProperty(src, 'data', _emptyFc);
        }
      } catch (_) {}
    }
  }

  Widget _huntingSpotMapCardOverlay(BuildContext context) {
    final spot = _activeHuntingSpot;
    final stand = _activeHuntingSpotStand;
    if (spot == null || stand == null || _spotWindPickActive) {
      return const SizedBox.shrink();
    }
    return Positioned(
      left: 12,
      right: 12,
      bottom: _floatingCardBottom(context),
      // Hidden (state kept) while a card-started asset flow owns the map.
      child: MapMenuCard(stackOrder: MapCardOrder.stand, child: MapFloatingBottomCard(maxHeight: _floatingCardMaxHeight(context), child: Offstage(
        offstage: _spotCardHiddenForFlow,
        child: HuntingSpotMapCard(
          spot: spot,
          stand: stand,
          parkingPoi: _activeHuntingSpotParking,
          walkInRoute: _activeHuntingSpotWalkIn,
          linkedPois: _activeHuntingSpotLinkedPois,
          windRating: _activeHuntingSpotRating,
          huntForecast: _activeHuntingSpotForecast,
          sunTimes: _activeHuntingSpotSunTimes,
          utcOffsetSeconds: _activeHuntingSpotUtcOffsetSec,
          onVisibilityChanged: (v) => unawaited(_updateActiveSpotVisibility(v)),
          onFocusSpot: () => unawaited(_focusActiveHuntingSpotCamera()),
          onEditGoodWinds: () => unawaited(_startGoodWindMapPicker(stand)),
          onManageLinkedPois: () async {
            await _manageSpotLinkedPois(stand);
            if (mounted && _activeHuntingSpot != null) {
              await _refreshActiveHuntingSpot();
            }
          },
          onShareSpot: () => unawaited(
            openShareItems(context, ShareSelection.of('hunting_spots', [spot.id])),
          ),
          onClose: () => unawaited(_closeHuntingSpotOnMap()),
          initiallyExpanded: _spotCardAssets.assetsExpanded,
          onExpandedChanged: (v) => _spotCardAssets.assetsExpanded = v,
          initiallyMinimized: _spotCardAssets.cardMinimized,
          onMinimizedChanged: (v) => _spotCardAssets.cardMinimized = v,
          thermalsEnabled: _thermalsEnabled,
          onToggleThermals: () => unawaited(_toggleThermalsOverlay()),
        onManageGroups: () => unawaited(_openStandGroupPickerForActiveStand()),
          walkInProfile: _spotCardAssets.walkInProfile,
          walkInElevationLoading: _spotCardAssets.walkInElevationLoading,
          onShowWalkInDetails: _activeHuntingSpotWalkIn == null
              ? null
              : _showActiveSpotWalkInDetails,
          onAddWalkIn: () => unawaited(_spotCardPlanWalkIn()),
          onEditWalkIn: () => unawaited(
            _spotCardPlanWalkIn(existing: _activeHuntingSpotWalkIn),
          ),
          onRedrawWalkIn: () => unawaited(
            _spotCardPlanWalkIn(
              existing: _activeHuntingSpotWalkIn,
              redraw: true,
            ),
          ),
          onRemoveWalkIn: () => unawaited(_spotCardRemoveWalkIn()),
          onSetParking: () => unawaited(_spotCardSetParking()),
          onRemoveParking: () => unawaited(_spotCardRemoveParking()),
          onFocusLinkedPoi: (p) => unawaited(_spotCardFocusPoi(p)),
          onEditLinkedPoi: (p) => unawaited(_spotCardEditPoi(p)),
          onUnlinkPoi: (p) => unawaited(_spotCardUnlinkPoi(p)),
          onNewLinkedPoi: _spotCardStartNewPoi,
          onShowMeasurement: (m) => unawaited(_spotCardShowMeasurement(m)),
          onRenameMeasurement: (id) => unawaited(_spotCardRenameMeasurement(id)),
          onDeleteMeasurement: (id) => unawaited(_spotCardDeleteMeasurement(id)),
          onAddMeasurement: _spotCardStartMeasurement,
          onShowBallistic: (b) => unawaited(_spotCardShowShot(b)),
          onRenameBallistic: (id) => unawaited(_spotCardRenameShot(id)),
          onDeleteBallistic: (id) => unawaited(_spotCardDeleteShot(id)),
          onSetBallisticTarget: _spotCardStartShotTarget,
          onAddShot: () => unawaited(_spotCardAddShot()),
        ),
      ))),
    );
  }
}
