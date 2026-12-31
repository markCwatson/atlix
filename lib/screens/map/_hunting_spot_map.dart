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
  static const _spotBallisticSrc = 'hunting-spot-ballistic-src';
  static const _spotBallisticLayer = 'hunting-spot-ballistic-line';
  static const _spotRingSrc = 'hunting-spot-ring-src';
  static const _spotRingLayer = 'hunting-spot-ring-circle';
  static const _emptyFc = '{"type":"FeatureCollection","features":[]}';

  /// Opens [stand]'s full hunting spot on the map, closing the tools menu.
  Future<void> _openHuntingSpotOnMap(Poi stand) async {
    _closeMapMenu();
    _cancelPoiMove();
    _cancelSpotParkingPick();
    if (_hikerTools.measure.active) _stopMeasureMode();

    final spot = await HuntingSpotService.instance.ensureSpotForStand(stand);
    if (!mounted || spot == null) return;
    final allPois = await _poiService.loadAll();
    final windData = await _ensureStandWindWeather();
    if (!mounted) return;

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
        routes.where((r) => r.targetPoiId == freshStand.id).firstOrNull;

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

    setState(() {
      _activeHuntingSpot = spot;
      _activeHuntingSpotStand = freshStand;
      _activeHuntingSpotParking = parking;
      _activeHuntingSpotWalkIn = walkIn;
      _activeHuntingSpotLinkedPois = linked;
      _activeHuntingSpotRating = rating;
      _activeHuntingSpotForecast = forecast;
      _activeHuntingSpotSunTimes = sunTimes;
    });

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
    setState(() => _activeHuntingSpot = updated);
    await _renderActiveHuntingSpotLayers();
  }

  Future<void> _closeHuntingSpotOnMap() async {
    if (_activeHuntingSpot == null) return;
    setState(() {
      _activeHuntingSpot = null;
      _activeHuntingSpotStand = null;
      _activeHuntingSpotParking = null;
      _activeHuntingSpotWalkIn = null;
      _activeHuntingSpotLinkedPois = const [];
      _activeHuntingSpotRating = null;
      _activeHuntingSpotForecast = null;
      _activeHuntingSpotSunTimes = null;
    });
    await _clearHuntingSpotMapLayers();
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

    // 1. Scent cone / good-wind ticks: sync with the stand-wind overlay.
    final wantConesOrTicks = vis.showScentCone || vis.showGoodWindTicks;
    if (wantConesOrTicks && !_standWindConesEnabled) {
      setState(() => _standWindConesEnabled = true);
      await _refreshStandWindCones();
    } else if (!wantConesOrTicks && _standWindConesEnabled) {
      setState(() => _standWindConesEnabled = false);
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

    // 5. Highlight rings for parking & linked POIs
    final ringFeatures = <Map<String, dynamic>>[];
    if (vis.showParking && _activeHuntingSpotParking != null) {
      ringFeatures.add({
        'type': 'Feature',
        'properties': {'color': '#4FC3F7'},
        'geometry': {
          'type': 'Point',
          'coordinates': [
            _activeHuntingSpotParking!.longitude,
            _activeHuntingSpotParking!.latitude,
          ],
        },
      });
    }
    if (vis.showLinkedPois) {
      for (final p in _activeHuntingSpotLinkedPois) {
        ringFeatures.add({
          'type': 'Feature',
          'properties': {'color': '#FFD54F'},
          'geometry': {
            'type': 'Point',
            'coordinates': [p.longitude, p.latitude],
          },
        });
      }
    }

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
    await _upsertSpotLineLayer(
      style,
      _spotBallisticSrc,
      _spotBallisticLayer,
      jsonEncode({'type': 'FeatureCollection', 'features': ballisticFeatures}),
      color: 0xFFFF7043,
      width: 3.0,
    );
    await _upsertSpotRingLayer(
      style,
      _spotRingSrc,
      _spotRingLayer,
      jsonEncode({'type': 'FeatureCollection', 'features': ringFeatures}),
    );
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

  Future<void> _upsertSpotRingLayer(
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
          CircleLayer(
            id: layerId,
            sourceId: srcId,
            circleRadius: 16.0,
            circleColor: 0x00000000,
            circleStrokeWidth: 3.0,
            circleStrokeColorExpression: ['get', 'color'],
          ),
        );
      }
    } catch (e) {
      debugPrint('[HuntingSpotMap] ring layer $layerId failed: $e');
    }
  }

  Future<void> _clearHuntingSpotMapLayers() async {
    final map = _mapboxMap;
    if (map == null) return;
    final style = map.style;
    for (final src in const [
      _spotWalkInSrc,
      _spotMeasureSrc,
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
      left: 0,
      right: 0,
      bottom: 0,
      child: HuntingSpotMapCard(
        spot: spot,
        stand: stand,
        parkingPoi: _activeHuntingSpotParking,
        walkInRoute: _activeHuntingSpotWalkIn,
        linkedPois: _activeHuntingSpotLinkedPois,
        windRating: _activeHuntingSpotRating,
        huntForecast: _activeHuntingSpotForecast,
        sunTimes: _activeHuntingSpotSunTimes,
        onVisibilityChanged: (v) => unawaited(_updateActiveSpotVisibility(v)),
        onFocusSpot: () => unawaited(_focusActiveHuntingSpotCamera()),
        onEditGoodWinds: () => unawaited(_startGoodWindMapPicker(stand)),
        onManageLinkedPois: () async {
          await _manageSpotLinkedPois(stand);
          if (mounted && _activeHuntingSpot != null) {
            await _openHuntingSpotOnMap(stand);
          }
        },
        onShareSpot: () => unawaited(
          openShareItems(context, ShareSelection.of('hunting_spots', [spot.id])),
        ),
        onDeleteMeasurement: (id) async {
          final updated = await HuntingSpotService.instance.removeMeasurement(
            spot.id,
            id,
          );
          if (mounted && updated != null) {
            setState(() => _activeHuntingSpot = updated);
            await _renderActiveHuntingSpotLayers();
          }
        },
        onDeleteBallistic: (id) async {
          final updated = await HuntingSpotService.instance
              .removeBallisticSolution(spot.id, id);
          if (mounted && updated != null) {
            setState(() => _activeHuntingSpot = updated);
            await _renderActiveHuntingSpotLayers();
          }
        },
        onClose: () => unawaited(_closeHuntingSpotOnMap()),
      ),
    );
  }
}
