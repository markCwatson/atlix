part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Map-side state for a camping trip: the trip shown on the map, or a
/// route being planned / waypoint being dropped for one.
class _CampingTripLayer {
  CampingTripMapContent? shown;
  bool preview = false;
  int drawSeq = 0;
  int fitSeq = 0;

  String? planTripId;
  String? pickTripId;
  String pickTypeId = WaypointTypes.defaultId;
  bool busy = false;
  int actions = 0;

  StreamSubscription<ShownHikeState>? hikeSub;
  StreamSubscription<TripSessionState>? tripSub;
  VoidCallback? measureListener;
}

final _campingTripLayers = Expando<_CampingTripLayer>('campingTripLayer');

extension _MapScreenCampingTrip on _MapScreenState {
  static const _lineSrc = 'camping-trip-lines-src';
  static const _lineLayer = 'camping-trip-lines';
  static const _ptSrc = 'camping-trip-pts-src';
  static const _campCircle = 'camping-trip-camps';
  static const _campNumber = 'camping-trip-camp-numbers';
  static const _wpRing = 'camping-trip-wp-rings';
  static const _wpIcon = 'camping-trip-wp-icons';
  static const _labels = 'camping-trip-labels';

  _CampingTripLayer get _campingTrip =>
      _campingTripLayers[this] ??= _CampingTripLayer();

  CampingStorageService get _campingStore => CampingStorageService.instance;

  void _attachCampingTripTools() {
    final l = _campingTrip;
    // Only one overlay card at a time: the newest wins.
    l.hikeSub = _shownHikeCubit.stream.listen((s) {
      if (mounted && s.track != null && l.shown != null) _hideCampingTrip();
    });
    var hadTrip = _tripSession.state.shownTrip != null;
    l.tripSub = _tripSession.stream.listen((s) {
      final has = s.shownTrip != null;
      if (mounted && has && !hadTrip && l.shown != null) _hideCampingTrip();
      hadTrip = has;
    });
    final m = _hikerTools.measure;
    l.measureListener = () {
      final id = l.planTripId;
      if (id == null || m.isPlanning || l.busy || !mounted) return;
      // Plan Route was closed without saving: go back to the trip.
      l.planTripId = null;
      l.busy = true;
      scheduleMicrotask(() => _returnToCampingTrip(id));
    };
    m.addListener(l.measureListener!);
  }

  void _disposeCampingTripTools() {
    final l = _campingTrip;
    l.hikeSub?.cancel();
    l.tripSub?.cancel();
    final ml = l.measureListener;
    if (ml != null) _hikerTools.measure.removeListener(ml);
  }

  CampingTripMapHooks get _campingTripHooks => CampingTripMapHooks(
    onAction: (r) => unawaited(_handleCampingTripAction(r)),
    onImportGpx: _importCampingGpx,
    mapCenter: () async {
      final cam = await _mapboxMap?.getCameraState();
      if (cam == null) return null;
      final c = cam.center.coordinates;
      return LatLonPoint(c.lat.toDouble(), c.lng.toDouble());
    },
    userLocation: () {
      final lat = _effectiveLat;
      final lon = _effectiveLon;
      return lat == null || lon == null ? null : LatLonPoint(lat, lon);
    },
    onMyCampsChanged: () {
      if (mounted && _campingOverlayEnabled) {
        unawaited(_refreshCampingLayer(fetchOnline: false));
      }
    },
  );

  Future<GpxRoute?> _importCampingGpx() async {
    final cubit = context.read<GpxRouteCubit>();
    try {
      final picked = await GpxFiles.pick();
      if (picked == null) return null;
      final route = GpxParser.parse(
        picked.text,
        fallbackName: picked.fallbackName,
      );
      return await cubit.saveRoute(route, activate: false);
    } on GpxFormatException catch (e) {
      if (mounted) AppNotification.error(context, e.message);
    } catch (e) {
      debugPrint('[CampingTrip] GPX import failed: $e');
      if (mounted) {
        AppNotification.error(context, 'Could not import that file.');
      }
    }
    return null;
  }

  Future<void> _handleCampingTripAction(CampingTripMapRequest r) async {
    if (!mounted) return;
    final l = _campingTrip;
    l.actions++;
    Navigator.of(context).popUntil((route) => route.isFirst);
    _closeMapMenu();
    _cancelPoiMove();
    try {
      await _runCampingTripAction(r);
    } finally {
      l.actions--;
    }
  }

  Future<void> _runCampingTripAction(CampingTripMapRequest r) async {
    final l = _campingTrip;
    switch (r.action) {
      case CampingTripMapAction.showOnMap:
        await _showCampingTrip(r.trip);
      case CampingTripMapAction.planRoute:
        _startPlanRoute(tripName: r.trip.name);
        setState(() => l.planTripId = r.trip.id);
        await _showCampingTrip(r.trip, preview: l.shown == null);
      case CampingTripMapAction.dropWaypoint:
        _stopMeasureMode();
        if (_tripLayer.pickWaypoint) _cancelTripWaypointPick();
        setState(() {
          l.pickTripId = r.trip.id;
          l.pickTypeId = r.waypointTypeId ?? WaypointTypes.defaultId;
        });
        await _showCampingTrip(r.trip, preview: l.shown == null);
    }
  }

  Future<void> _saveCampingRoute(String tripId) async {
    final m = _hikerTools.measure;
    if (!m.canSave) return;
    final now = DateTime.now();
    final name = await showRouteNameDialog(
      context,
      MeasureController.defaultRouteName(now, tripName: m.tripName),
    );
    if (name == null || !mounted) return;
    final l = _campingTrip;
    final route = m.toGpxRoute(id: const Uuid().v4(), name: name, now: now);
    l.busy = true;
    try {
      await context.read<GpxRouteCubit>().saveRoute(route, activate: false);
      await _campingStore.updateTrip(tripId, (t) => t.withRoute(route.id));
    } finally {
      l.planTripId = null;
      m.stop();
      await _returnToCampingTrip(tripId);
    }
  }

  Future<void> _handleCampingWaypointPick(double lat, double lon) async {
    final l = _campingTrip;
    final tripId = l.pickTripId;
    if (tripId == null) return;
    setState(() {
      l.pickTripId = null;
      l.busy = true;
    });
    try {
      await _showPoiTypePicker(
        lat,
        lon,
        initialTypeId: l.pickTypeId,
        onSaved: (poi) =>
            _campingStore.updateTrip(tripId, (t) => t.withWaypoint(poi.id)),
      );
    } finally {
      await _returnToCampingTrip(tripId);
    }
  }

  void _cancelCampingWaypointPick() {
    final l = _campingTrip;
    final tripId = l.pickTripId;
    if (tripId == null) return;
    setState(() {
      l.pickTripId = null;
      l.busy = true;
    });
    unawaited(_returnToCampingTrip(tripId));
  }

  /// Ends planning or picking and reopens the trip's itinerary.
  Future<void> _returnToCampingTrip(String tripId) async {
    if (!mounted) return;
    final l = _campingTrip;
    if (l.preview) {
      await _hideCampingTrip();
    } else if (l.shown != null) {
      final latest = await _campingStore.loadTrip(l.shown!.trip.id);
      if (latest != null) await _showCampingTrip(latest, fit: false);
    }
    if (!mounted) return;
    setState(() => l.busy = false);
    await _openCampingTripDetail(tripId);
  }

  /// Reopens a trip on its itinerary. A trip shown on the map stays there
  /// and is refreshed when the page closes.
  Future<void> _openCampingTripDetail(
    String tripId, {
    int tab = CampingTripDetailScreen.planTab,
  }) async {
    final trip = await _campingStore.loadTrip(tripId);
    if (trip == null || !mounted) return;
    final sites = deduplicateCampsites([
      ...await _loadAllLocalCampsites(),
      ..._campingVisibleSites,
    ]);
    if (!mounted) return;
    final units = context.read<UnitsCubit>().state;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CampingTripDetailScreen(
          trip: trip,
          availableSites: sites,
          units: units,
          mapHooks: _campingTripHooks,
          initialTab: tab,
          onDirections: (s) =>
              _startInAppDirections(s.lat, s.lon, name: s.name),
        ),
      ),
    );
    await _refreshShownCampingTrip();
  }

  /// Picks up edits (or a delete) made on the trip screen.
  Future<void> _refreshShownCampingTrip() async {
    if (!mounted) return;
    final l = _campingTrip;
    final shown = l.shown;
    bool idle() =>
        l.actions == 0 &&
        !l.preview &&
        !l.busy &&
        l.planTripId == null &&
        l.pickTripId == null;
    if (shown == null || !idle()) return;
    final latest = await _campingStore.loadTrip(shown.trip.id);
    if (!mounted || !identical(l.shown, shown) || !idle()) return;
    if (latest == null || !campingTripHasMapContent(latest)) {
      await _hideCampingTrip();
      return;
    }
    if (latest == shown.trip) return;
    await _showCampingTrip(latest);
  }

  // ── Overlay ──────────────────────────────────────────────────────────

  Future<CampingTripMapContent> _campingContent(CampingTrip trip) async {
    final routes = List<GpxRoute>.of(
      context.read<GpxRouteCubit>().state.routes,
    );
    var hikes = const <HikeTrack>[];
    var pois = const <Poi>[];
    try {
      hikes = await HikeTrackService().loadAll();
    } catch (_) {}
    try {
      pois = await _poiService.loadAll();
    } catch (_) {}
    return CampingTripMapContent.of(
      trip,
      routes: routes,
      hikes: hikes,
      waypoints: pois,
    );
  }

  Future<void> _showCampingTrip(
    CampingTrip trip, {
    bool preview = false,
    bool fit = true,
  }) async {
    final l = _campingTrip;
    final seq = ++l.drawSeq;
    final content = await _campingContent(trip);
    if (!mounted || seq != l.drawSeq) return;
    _shownHikeCubit.hide();
    if (_tripSession.state.shownTrip != null &&
        _tripSession.state.session == null) {
      _tripSession.hideFromMap();
    }
    final was = l.shown?.trip.waypointIds;
    setState(() {
      l.shown = content;
      l.preview = preview;
    });
    if (was == null || was.join('\n') != content.trip.waypointIds.join('\n')) {
      unawaited(_redrawPoiPins());
    }
    await _drawCampingTrip(content);
    if (!mounted || seq != l.drawSeq) return;
    if (fit) await _fitCampingTrip();
  }

  Future<void> _hideCampingTrip() async {
    final l = _campingTrip;
    l.drawSeq++;
    l.fitSeq++;
    if (mounted) {
      final wasShown = l.shown != null;
      setState(() {
        l.shown = null;
        l.preview = false;
      });
      if (wasShown) unawaited(_redrawPoiPins());
    }
    await _removeCampingTripLayers();
  }

  Future<void> _restoreCampingTripAfterStyleLoad() async {
    final content = _campingTrip.shown;
    if (content != null && mounted) await _drawCampingTrip(content);
  }

  Future<void> _drawCampingTrip(CampingTripMapContent c) async {
    final map = _mapboxMap;
    if (map == null) return;
    await _removeCampingTripLayers();
    Map<String, Object> feature(
      String type,
      Object coords,
      Map<String, Object> props,
    ) => {
      'type': 'Feature',
      'geometry': {'type': type, 'coordinates': coords},
      'properties': props,
    };
    String collection(List<Object> f) =>
        jsonEncode({'type': 'FeatureCollection', 'features': f});

    final lines = <Object>[
      for (final r in c.routes)
        for (final s in r.segments)
          if (s.length > 1)
            feature(
              'LineString',
              [
                for (final p in s) [p.lon, p.lat],
              ],
              {'color': '#E040FB'},
            ),
      for (final h in c.hikes)
        if (h.points.length > 1)
          feature(
            'LineString',
            [
              for (final p in h.points) [p.lon, p.lat],
            ],
            {'color': '#FF9800'},
          ),
    ];
    final pts = <Object>[];
    final labels = campingMapLabels(c);
    for (final (i, w) in c.waypoints.indexed) {
      final icon = await _pinImageFor(w.typeId, w.colorHex);
      pts.add(
        feature(
          'Point',
          [w.longitude, w.latitude],
          {
            'kind': 'wp',
            'icon': icon,
            'label': labels.waypoints[i],
            'order': 1000 + i,
            'number': '',
          },
        ),
      );
    }
    for (final (i, camp) in c.camps.indexed) {
      pts.add(
        feature(
          'Point',
          [camp.lon, camp.lat],
          {
            'kind': 'camp',
            'icon': '',
            'label': labels.camps[i],
            'order': i,
            'number': '${camp.nights.first}',
          },
        ),
      );
    }
    if (!mounted || !identical(_campingTrip.shown, c)) return;
    const isCamp = [
      '==',
      ['get', 'kind'],
      'camp',
    ];
    const isWp = [
      '==',
      ['get', 'kind'],
      'wp',
    ];
    try {
      final style = map.style;
      await style.addSource(
        GeoJsonSource(id: _lineSrc, data: collection(lines)),
      );
      await style.addSource(GeoJsonSource(id: _ptSrc, data: collection(pts)));
      await style.addLayer(
        LineLayer(
          id: _lineLayer,
          sourceId: _lineSrc,
          lineColorExpression: ['get', 'color'],
          lineWidth: 4.5,
          lineOpacity: 0.95,
          lineJoin: LineJoin.ROUND,
          lineCap: LineCap.ROUND,
        ),
      );
      await style.addLayer(
        CircleLayer(
          id: _wpRing,
          sourceId: _ptSrc,
          filter: isWp,
          circleRadius: 9.0,
          circleColor: campingTripRouteColor.toARGB32(),
          circleOpacity: 0.55,
          circleStrokeWidth: 2.0,
          circleStrokeColor: Colors.white.toARGB32(),
        ),
      );
      await style.addLayer(
        SymbolLayer(
          id: _wpIcon,
          sourceId: _ptSrc,
          filter: isWp,
          iconImageExpression: ['get', 'icon'],
          iconSize: _MapScreenPoi._waypointIconSize,
          iconAnchor: IconAnchor.BOTTOM,
          iconAllowOverlap: true,
          iconIgnorePlacement: true,
        ),
      );
      await style.addLayer(
        CircleLayer(
          id: _campCircle,
          sourceId: _ptSrc,
          filter: isCamp,
          circleRadius: 12.0,
          circleColor: 0xFF2E7D32,
          circleStrokeWidth: 2.5,
          circleStrokeColor: Colors.white.toARGB32(),
        ),
      );
      await style.addLayer(
        SymbolLayer(
          id: _campNumber,
          sourceId: _ptSrc,
          filter: isCamp,
          textFieldExpression: ['get', 'number'],
          textSize: 12.0,
          textColor: Colors.white.toARGB32(),
          textAllowOverlap: true,
          textIgnorePlacement: true,
        ),
      );
      // Camps label first; each label tries every side of its marker.
      await style.addLayer(
        SymbolLayer(
          id: _labels,
          sourceId: _ptSrc,
          filter: [
            '!=',
            ['get', 'label'],
            '',
          ],
          symbolSortKeyExpression: ['get', 'order'],
          textFieldExpression: ['get', 'label'],
          textSize: 12.0,
          textMaxWidth: 9.0,
          textVariableAnchor: [
            'top',
            'left',
            'right',
            'bottom-left',
            'bottom-right',
            'top-left',
            'top-right',
            'bottom',
          ],
          textJustify: TextJustify.AUTO,
          textRadialOffset: 1.4,
          textPadding: 3.0,
          textColor: Colors.white.toARGB32(),
          textHaloColor: 0xF2000000,
          textHaloWidth: 1.8,
          textAllowOverlap: false,
          textOptional: true,
        ),
      );
    } catch (e) {
      debugPrint('[CampingTrip] overlay failed: $e');
    }
  }

  Future<void> _removeCampingTripLayers() async {
    final map = _mapboxMap;
    if (map == null) return;
    for (final id in [
      _labels,
      _campNumber,
      _campCircle,
      _wpIcon,
      _wpRing,
      _lineLayer,
    ]) {
      try {
        if (await map.style.styleLayerExists(id)) {
          await map.style.removeStyleLayer(id);
        }
      } catch (_) {}
    }
    for (final id in [_ptSrc, _lineSrc]) {
      try {
        if (await map.style.styleSourceExists(id)) {
          await map.style.removeStyleSource(id);
        }
      } catch (_) {}
    }
  }

  Future<CameraOptions?> _campingTripCamera(
    MapboxMap map,
    List<(double, double)> coords,
  ) async {
    if (coords.isEmpty || !mounted) return null;
    var south = 90.0, north = -90.0, west = 180.0, east = -180.0;
    for (final (lat, lon) in coords) {
      south = math.min(south, lat);
      north = math.max(north, lat);
      west = math.min(west, lon);
      east = math.max(east, lon);
    }
    const minSpan = 0.01;
    if (north - south < minSpan) {
      final mid = (north + south) / 2;
      south = mid - minSpan / 2;
      north = mid + minSpan / 2;
    }
    if (east - west < minSpan) {
      final mid = (east + west) / 2;
      west = mid - minSpan / 2;
      east = mid + minSpan / 2;
    }
    final top = MediaQuery.of(context).padding.top;
    final clearance = campingTripTopClearance(
      planning: _hikerTools.measure.isPlanning,
      picking: _campingTrip.pickTripId != null,
    );
    return map.cameraForCoordinateBounds(
      CoordinateBounds(
        southwest: Point(coordinates: Position(west, south)),
        northeast: Point(coordinates: Position(east, north)),
        infiniteBounds: false,
      ),
      MbxEdgeInsets(
        top: top + 130 + _gpsHudBand + clearance,
        left: 60,
        bottom: 230,
        right: 70,
      ),
      null,
      null,
      null,
      null,
    );
  }

  Future<void> _fitCampingTrip() async {
    final map = _mapboxMap;
    final l = _campingTrip;
    final content = l.shown;
    if (map == null || content == null) return;
    _noteStartupExplicitTarget();
    _startupCamera.markUserMovedMap();
    final seq = ++l.fitSeq;
    try {
      final cam = await _campingTripCamera(map, content.coords);
      if (cam == null) return;
      await map.flyTo(cam, MapAnimationOptions(duration: 1000));
    } catch (e) {
      debugPrint('[CampingTrip] fit failed: $e');
      return;
    }
    // A camera move made while a page animates away can be dropped.
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 900), () async {
        if (!mounted || seq != l.fitSeq || l.busy) return;
        if (_hikerTools.measure.isPlanning && _hikerTools.measure.canUndo) {
          return;
        }
        if (!identical(l.shown, content)) return;
        if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
        try {
          final cam = await _campingTripCamera(map, content.coords);
          if (cam != null && mounted && seq == l.fitSeq) {
            await map.setCamera(cam);
          }
        } catch (_) {}
      }),
    );
  }

  /// Chip for the trip underway, in the spot the overlay cards use.
  Widget _activeCampingTripChip(BuildContext context) {
    final l = _campingTrip;
    final busy =
        l.shown != null ||
        l.preview ||
        l.busy ||
        l.planTripId != null ||
        l.pickTripId != null ||
        _poiMove.active ||
        _aiPlacement.active ||
        _myCampPick.request != null ||
        _routeEditController.active ||
        _openMapMenu != _MapMenu.none;
    return BlocBuilder<ShownHikeCubit, ShownHikeState>(
      builder: (context, hike) => ActiveCampingTripLayer(
        storage: _campingStore,
        bottom: sideButtonsBottom(_mapAreaPadding(context)) + 44 + 10,
        hidden: busy || hike.track != null,
        onOpen: (t) => unawaited(_openCampingTripDetail(t.id, tab: 0)),
      ),
    );
  }

  List<Widget> _campingTripOverlayWidgets(BuildContext context) {
    final l = _campingTrip;
    final shown = l.shown;
    if (l.pickTripId != null) {
      final type = l.pickTypeId == 'location'
          ? 'waypoint'
          : WaypointTypes.byId(l.pickTypeId).label.toLowerCase();
      return [
        Positioned(
          top: MediaQuery.of(context).padding.top + 82 + _gpsHudBand,
          left: 12,
          right: 12,
          child: Center(
            child: Container(
              key: const ValueKey('camping-pick-banner'),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.orangeAccent,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.add_location_alt,
                    size: 16,
                    color: Colors.black87,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Tap map to drop $type',
                      style: const TextStyle(
                        color: Colors.black87,
                        fontWeight: FontWeight.w600,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    key: const ValueKey('camping-pick-cancel'),
                    onTap: _cancelCampingWaypointPick,
                    child: const Icon(
                      Icons.close,
                      size: 18,
                      color: Colors.black87,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ];
    }
    if (shown == null || l.preview || l.busy || l.planTripId != null) {
      return const [];
    }
    return [
      ShownCampingTripCard(
        bottom: sideButtonsBottom(_mapAreaPadding(context)) + 44 + 10,
        name: shown.trip.name,
        summary: shown.summary,
        onBack: () => unawaited(_openCampingTripDetail(shown.trip.id)),
        onFit: () => unawaited(_fitCampingTrip()),
        onClose: () => unawaited(_hideCampingTrip()),
      ),
    ];
  }
}
