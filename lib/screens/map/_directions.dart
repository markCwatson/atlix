part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Map-layer bookkeeping for active in-app waypoint directions.
class _WaypointDirectionsLayer {
  bool ready = false;
  bool syncing = false;
  WaypointDirectionsState? pending;
  WaypointDirectionsRoute? lastDrawnRoute;
  bool lastPastRoadEnd = false;
}

final _wpDirLayers = Expando<_WaypointDirectionsLayer>('wpDirLayer');

/// In-app turn-by-turn + off-road waypoint directions overlay and HUD for
/// [_MapScreenState].
extension _MapScreenDirections on _MapScreenState {
  static const _roadSrc = 'wp-dir-road-src';
  static const _offRoadSrc = 'wp-dir-offroad-src';
  static const _destSrc = 'wp-dir-dest-src';
  static const _roadCasing = 'wp-dir-road-casing';
  static const _roadLine = 'wp-dir-road-line';
  static const _offRoadLine = 'wp-dir-offroad-line';
  static const _destCircle = 'wp-dir-dest-circle';
  static const _empty = '{"type":"FeatureCollection","features":[]}';

  _WaypointDirectionsLayer get _wpDir =>
      _wpDirLayers[this] ??= _WaypointDirectionsLayer();

  /// Starts in-app directions inside Atlix from the user's current position to
  /// ([lat], [lon]).
  Future<void> _startInAppDirections(
    double lat,
    double lon, {
    String? name,
  }) async {
    _closeMapMenu();
    final fromLat = _effectiveLat;
    final fromLon = _effectiveLon;
    if (fromLat == null || fromLon == null) {
      AppNotification.info(context, 'Waiting for your location');
      return;
    }
    _noteStartupExplicitTarget();
    await _waypointDirections.startDirections(
      fromLat: fromLat,
      fromLon: fromLon,
      toLat: lat,
      toLon: lon,
      targetName: (name != null && name.trim().isNotEmpty) ? name : 'Waypoint',
    );
  }

  /// Draw, replace or remove the in-app directions route layers.
  Future<void> _syncWaypointDirections(WaypointDirectionsState state) async {
    final d = _wpDir;
    if (d.syncing) {
      d.pending = state;
      return;
    }
    d.syncing = true;
    try {
      await _applyWaypointDirectionsLayers(state);
    } finally {
      d.syncing = false;
      final next = d.pending;
      d.pending = null;
      if (next != null && mounted) _syncWaypointDirections(next);
    }
  }

  Future<void> _applyWaypointDirectionsLayers(
    WaypointDirectionsState state,
  ) async {
    final map = _mapboxMap;
    if (map == null) return;
    final d = _wpDir;
    final route = state.route;

    if (!state.active || route == null) {
      await _removeWaypointDirectionsLayers();
      d.lastDrawnRoute = null;
      d.lastPastRoadEnd = false;
      return;
    }

    final isNewRoute = !identical(d.lastDrawnRoute, route);
    await _removeWaypointDirectionsLayers();

    String lineFeature(List<(double, double)> pts) {
      if (pts.length < 2) return _empty;
      final coords = pts.map((p) => [p.$2, p.$1]).toList();
      return jsonEncode({
        'type': 'FeatureCollection',
        'features': [
          {
            'type': 'Feature',
            'geometry': {'type': 'LineString', 'coordinates': coords},
            'properties': const <String, Object>{},
          },
        ],
      });
    }

    final roadGeoJson =
        (!route.isStraightLineFallback && !state.pastRoadEnd)
            ? lineFeature(route.geometry)
            : _empty;

    final List<(double, double)> offRoadPts;
    if (route.isStraightLineFallback || state.pastRoadEnd) {
      final hereLat = _effectiveLat ?? route.originLat;
      final hereLon = _effectiveLon ?? route.originLon;
      offRoadPts = [(hereLat, hereLon), (route.targetLat, route.targetLon)];
    } else if (route.hasOffRoadLeg) {
      offRoadPts = [
        (route.endLat, route.endLon),
        (route.targetLat, route.targetLon),
      ];
    } else {
      offRoadPts = const [];
    }
    final offRoadGeoJson = lineFeature(offRoadPts);

    final destGeoJson = jsonEncode({
      'type': 'FeatureCollection',
      'features': [
        {
          'type': 'Feature',
          'geometry': {
            'type': 'Point',
            'coordinates': [route.targetLon, route.targetLat],
          },
          'properties': const <String, Object>{},
        },
      ],
    });

    await map.style.addSource(GeoJsonSource(id: _roadSrc, data: roadGeoJson));
    await map.style.addLayer(
      LineLayer(
        id: _roadCasing,
        sourceId: _roadSrc,
        lineColor: Colors.black.withAlpha(190).toARGB32(),
        lineWidth: 9.0,
        lineJoin: LineJoin.ROUND,
        lineCap: LineCap.ROUND,
      ),
    );
    await map.style.addLayer(
      LineLayer(
        id: _roadLine,
        sourceId: _roadSrc,
        lineColor: const Color(0xFF29B6F6).toARGB32(),
        lineWidth: 5.5,
        lineJoin: LineJoin.ROUND,
        lineCap: LineCap.ROUND,
      ),
    );

    await map.style.addSource(
      GeoJsonSource(id: _offRoadSrc, data: offRoadGeoJson),
    );
    await map.style.addLayer(
      LineLayer(
        id: _offRoadLine,
        sourceId: _offRoadSrc,
        lineColor: const Color(0xFFFFCA28).toARGB32(),
        lineWidth: 4.0,
        lineDasharray: const [2.0, 2.0],
        lineJoin: LineJoin.ROUND,
        lineCap: LineCap.ROUND,
      ),
    );

    await map.style.addSource(GeoJsonSource(id: _destSrc, data: destGeoJson));
    await map.style.addLayer(
      CircleLayer(
        id: _destCircle,
        sourceId: _destSrc,
        circleRadius: 7.5,
        circleColor: const Color(0xFF29B6F6).toARGB32(),
        circleStrokeWidth: 2.5,
        circleStrokeColor: Colors.white.toARGB32(),
      ),
    );

    d.ready = true;
    d.lastDrawnRoute = route;
    d.lastPastRoadEnd = state.pastRoadEnd;

    if (isNewRoute) {
      await _flyToDirectionsRoute(route);
    }
  }

  Future<void> _removeWaypointDirectionsLayers() async {
    final d = _wpDir;
    if (!d.ready || _mapboxMap == null) return;
    final style = _mapboxMap!.style;
    for (final id in [_destCircle, _offRoadLine, _roadLine, _roadCasing]) {
      try {
        await style.removeStyleLayer(id);
      } catch (_) {}
    }
    for (final id in [_destSrc, _offRoadSrc, _roadSrc]) {
      try {
        await style.removeStyleSource(id);
      } catch (_) {}
    }
    d.ready = false;
  }

  Future<void> _flyToDirectionsRoute(WaypointDirectionsRoute route) async {
    final map = _mapboxMap;
    if (map == null) return;
    var minLat = route.targetLat, maxLat = route.targetLat;
    var minLon = route.targetLon, maxLon = route.targetLon;
    void include(double lat, double lon) {
      if (lat < minLat) minLat = lat;
      if (lat > maxLat) maxLat = lat;
      if (lon < minLon) minLon = lon;
      if (lon > maxLon) maxLon = lon;
    }

    include(route.originLat, route.originLon);
    for (final (lat, lon) in route.geometry) {
      include(lat, lon);
    }

    final latSpan = (maxLat - minLat).abs();
    final lonSpan = (maxLon - minLon).abs();
    final midLat = (minLat + maxLat) / 2;
    final midLon = (minLon + maxLon) / 2;
    final lonFit =
        math.log(
          360 / math.max(lonSpan, 1e-5) * math.cos(midLat * math.pi / 180),
        ) /
        math.ln2;
    final latFit = math.log(170 / math.max(latSpan, 1e-5)) / math.ln2;
    final zoom = (math.min(lonFit, latFit) - 0.5).clamp(3.0, 16.0);

    await map.flyTo(
      CameraOptions(
        center: Point(coordinates: Position(midLon, midLat)),
        zoom: zoom,
        padding: MbxEdgeInsets(
          top: MediaQuery.of(context).padding.top + 170,
          left: 48,
          bottom: 120,
          right: 48,
        ),
      ),
      MapAnimationOptions(duration: 900),
    );
  }

  /// Live in-app waypoint directions HUD card rendered inside the unified
  /// top-of-map HUD stack so it never overlaps the compass or weather pills.
  Widget _waypointDirectionsHudContent() {
    return BlocConsumer<WaypointDirectionsCubit, WaypointDirectionsState>(
      bloc: _waypointDirections,
      listenWhen: (a, b) =>
          a.active != b.active ||
          a.mode != b.mode ||
          !identical(a.route, b.route) ||
          a.pastRoadEnd != b.pastRoadEnd,
      listener: (context, state) {
        // Keep the screen awake while driving directions are active.
        unawaited(
          ScreenWake.setEnabled(
            state.active && state.mode == WaypointTravelMode.driving,
          ),
        );
        _syncWaypointDirections(state);
      },
      builder: (context, state) {
        if (!state.active) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: kTopBannerGap),
          child: WaypointDirectionsHud(
            state: state,
            position: () {
              final lat = _effectiveLat;
              final lon = _effectiveLon;
              return lat == null || lon == null ? null : (lat: lat, lon: lon);
            },
            facing: () => _heading ?? _mapBearing,
            onPositionTick: (lat, lon) {
              // read, not watch: this runs from a timer outside build, where
              // context.units (watch) throws in debug builds and silently
              // stopped all guidance updates.
              Units units;
              try {
                units = context.read<UnitsCubit>().state;
              } on ProviderNotFoundException {
                units = Units.imperial;
              }
              _waypointDirections.updatePosition(lat, lon, units: units);
            },
            onSwitchMode: (mode) {
              final lat = _effectiveLat;
              final lon = _effectiveLon;
              if (lat == null || lon == null) return;
              _waypointDirections.switchMode(mode, fromLat: lat, fromLon: lon);
            },
            onToggleSteps: _waypointDirections.toggleSteps,
            onOpenExternalMaps: () {
              final lat = state.targetLat;
              final lon = state.targetLon;
              if (lat == null || lon == null) return;
              MapsDirections.navigateTo(context, lat, lon);
            },
            onClose: _waypointDirections.clear,
          ),
        );
      },
    );
  }
}
