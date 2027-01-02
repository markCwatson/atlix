part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Stand Groups on-map view: turns on all stands in a [StandGroup] along with
/// their walk-in routes, measurement lines + labels, ballistic lines, and
/// associated waypoints, and fits the camera to the whole group.
extension _MapScreenStandGroups on _MapScreenState {
  Future<void> _openStandGroupsSheet() async {
    final allPois = await _poiService.loadAll();
    if (!mounted) return;
    await StandGroupsSheet.show(
      context,
      allPois: allPois,
      service: StandGroupService.instance,
      activeGroupId: _activeStandGroup?.id,
      onShowGroup: (g) => unawaited(_openStandGroupOnMap(g)),
      onClearActiveGroup: () => unawaited(_closeStandGroupMapView()),
    );
  }

  Future<void> _openStandGroupPickerForActiveStand() async {
    final stand = _activeHuntingSpotStand;
    if (stand == null) return;
    final changed = await showStandGroupPickerDialog(
      context,
      stand: stand,
      service: StandGroupService.instance,
    );
    if (changed && mounted) {
      AppNotification.success(context, 'Updated stand groups.');
    }
  }

  Future<void> _openStandGroupOnMap(StandGroup group) async {
    final allPois = await _poiService.loadAll();
    if (!mounted) return;
    final standById = {for (final p in allPois) p.id: p};
    final stands = [
      for (final id in group.standPoiIds)
        if (standById.containsKey(id)) standById[id]!,
    ];
    if (stands.isEmpty) {
      AppNotification.info(context, 'Add stands to "${group.name}" first.');
      return;
    }

    // Close single-stand focus if open.
    await _closeHuntingSpotOnMap();
    if (!mounted) return;

    final routes = context.read<GpxRouteCubit>().state.routes;
    final spots = <HuntingSpot>[];
    final walkIns = <GpxRoute>[];
    final seenRouteIds = <String>{};
    for (final s in stands) {
      final spot = await HuntingSpotService.instance.ensureSpotForStand(s);
      if (spot == null) continue;
      spots.add(spot);
      final walkIn = spot.walkInRouteId != null
          ? routes.where((r) => r.id == spot.walkInRouteId).firstOrNull
          : (spot.walkInRouteDetached
                ? null
                : routes.where((r) => r.targetPoiId == s.id).firstOrNull);
      if (walkIn != null && seenRouteIds.add(walkIn.id)) {
        walkIns.add(walkIn);
      }
    }
    if (!mounted) return;

    setState(() {
      _activeStandGroup = group;
      _activeStandGroupStands = stands;
      _activeStandGroupSpots = spots;
      _activeStandGroupWalkIns = walkIns;
    });
    await _redrawPoiPins();
    await _renderActiveStandGroupLayers();
    await _fitCameraToActiveStandGroup();
  }

  Future<void> _closeStandGroupMapView({bool redraw = true}) async {
    if (_activeStandGroup == null) return;
    if (mounted) {
      setState(() {
        _activeStandGroup = null;
        _activeStandGroupStands = const [];
        _activeStandGroupSpots = const [];
        _activeStandGroupWalkIns = const [];
      });
    } else {
      _activeStandGroup = null;
      _activeStandGroupStands = const [];
      _activeStandGroupSpots = const [];
      _activeStandGroupWalkIns = const [];
    }
    if (redraw) {
      await _clearHuntingSpotMapLayers();
      await _redrawPoiPins();
    }
  }

  bool _isPoiVisibleForActiveStandGroup(Poi poi) {
    final spots = _activeStandGroupSpots;
    if (spots.isEmpty) return true;
    for (final spot in spots) {
      if (isPoiVisibleForHuntingSpot(poi, spot)) return true;
    }
    return _activeStandGroupStands.any((s) => s.id == poi.id);
  }

  Future<void> _renderActiveStandGroupLayers() async {
    final map = _mapboxMap;
    if (map == null || _activeStandGroup == null || !mounted) return;
    final units = context.read<UnitsCubit>().state;

    final walkInFeatures = <Map<String, dynamic>>[];
    for (final r in _activeStandGroupWalkIns) {
      for (final seg in r.segments) {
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

    final allMeasurements = <SpotMeasurement>[];
    final measureFeatures = <Map<String, dynamic>>[];
    final ballisticFeatures = <Map<String, dynamic>>[];
    for (final spot in _activeStandGroupSpots) {
      for (final m in spot.measurements) {
        if (m.points.length < 2) continue;
        allMeasurements.add(m);
        measureFeatures.add({
          'type': 'Feature',
          'properties': {'label': m.displayLabel},
          'geometry': {
            'type': 'LineString',
            'coordinates': [for (final p in m.points) [p.lon, p.lat]],
          },
        });
      }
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

    final style = map.style;
    await _upsertSpotLineLayer(
      style,
      _MapScreenHuntingSpotMap._spotWalkInSrc,
      _MapScreenHuntingSpotMap._spotWalkInLayer,
      jsonEncode({'type': 'FeatureCollection', 'features': walkInFeatures}),
      color: 0xFFFFB74D,
      width: 4.0,
    );
    await _upsertSpotLineLayer(
      style,
      _MapScreenHuntingSpotMap._spotMeasureSrc,
      _MapScreenHuntingSpotMap._spotMeasureLayer,
      jsonEncode({'type': 'FeatureCollection', 'features': measureFeatures}),
      color: 0xFF64FFDA,
      width: 3.0,
    );
    await _upsertSpotLabelLayer(
      style,
      _MapScreenHuntingSpotMap._spotMeasureLabelSrc,
      _MapScreenHuntingSpotMap._spotMeasureLabelLayer,
      MeasurementMapLabels.buildGeoJson(allMeasurements, units),
    );
    await _upsertSpotLineLayer(
      style,
      _MapScreenHuntingSpotMap._spotBallisticSrc,
      _MapScreenHuntingSpotMap._spotBallisticLayer,
      jsonEncode({'type': 'FeatureCollection', 'features': ballisticFeatures}),
      color: 0xFFFF7043,
      width: 3.0,
    );
  }

  Future<void> _fitCameraToActiveStandGroup() async {
    final map = _mapboxMap;
    if (map == null || _activeStandGroupStands.isEmpty) return;
    final pts = <Point>[];
    for (final s in _activeStandGroupStands) {
      pts.add(Point(coordinates: Position(s.longitude, s.latitude)));
    }
    for (final r in _activeStandGroupWalkIns) {
      for (final p in r.points) {
        pts.add(Point(coordinates: Position(p.lon, p.lat)));
      }
    }
    for (final spot in _activeStandGroupSpots) {
      for (final m in spot.measurements) {
        for (final p in m.points) {
          pts.add(Point(coordinates: Position(p.lon, p.lat)));
        }
      }
    }
    try {
      if (pts.length == 1) {
        await map.flyTo(
          CameraOptions(center: pts.first, zoom: 15.5),
          MapAnimationOptions(duration: 600),
        );
        return;
      }
      final cam = await map.cameraForCoordinatesPadding(
        pts,
        CameraOptions(),
        MbxEdgeInsets(top: 110, left: 48, bottom: 200, right: 48),
        16.5,
        null,
      );
      await map.flyTo(cam, MapAnimationOptions(duration: 650));
    } catch (e) {
      debugPrint('[StandGroupMap] camera fit failed: $e');
    }
  }

  Widget _standGroupMapCardOverlay(BuildContext context) {
    final group = _activeStandGroup;
    if (group == null || _activeHuntingSpot != null) {
      return const SizedBox.shrink();
    }
    return Positioned(
      left: 12,
      right: 12,
      bottom: 12,
      child: StandGroupMapCard(
        group: group,
        stands: _activeStandGroupStands,
        onSelectStand: (stand) => unawaited(_openHuntingSpotOnMap(stand, showAll: true)),
        onManageGroups: () => unawaited(_openStandGroupsSheet()),
        onClose: () => unawaited(_closeStandGroupMapView()),
      ),
    );
  }
}
