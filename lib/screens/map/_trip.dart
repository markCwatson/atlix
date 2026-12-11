part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Map-side bookkeeping for trips (kept in an [Expando] like the GPX layer).
class _TripMapLayer {
  StreamSubscription<TripSessionState>? sub;

  /// "Tap map to place waypoint for (trip name)" mode.
  bool pickWaypoint = false;
  String? pickTripId;
  String? pickTripName;

  bool layerReady = false;
  int drawSeq = 0;
  int lastBuzz = 0;
  int lastHikePoints = -1;
  String? profileRouteId;
  RouteProfile? profile;
}

final _tripMapLayers = Expando<_TripMapLayer>('tripMapLayer');

/// Trip overlay ("Show on map"), trip waypoint placement, Plan Route saving,
/// Start Trip / Follow Route with its HUD, and the off-route alert.
extension _MapScreenTrip on _MapScreenState {
  static const _linesSrc = 'trip-lines-src';
  static const _ptsSrc = 'trip-pts-src';
  static const _linesLayer = 'trip-lines';
  static const _ptsLayer = 'trip-pts';

  _TripMapLayer get _tripLayer => _tripMapLayers[this] ??= _TripMapLayer();
  TripSessionCubit get _tripSession => context.read<TripSessionCubit>();

  /// Called from initState.
  void _attachTripTools() {
    final cubit = context.read<TripSessionCubit>();
    var last = cubit.state;
    _tripLayer.lastBuzz = last.offRoute.buzzCount;
    _tripLayer.sub = cubit.stream.listen((next) {
      final prev = last;
      last = next;
      if (!mounted) return;
      final req = next.request;
      if (req != null && req != prev.request) _handleTripRequest(req);
      if (next.shownTrip != prev.shownTrip) _syncTripOverlay(next.shownTrip);
      if (next.offRoute.buzzCount > _tripLayer.lastBuzz) {
        HapticFeedback.heavyImpact();
        HapticFeedback.vibrate();
      }
      _tripLayer.lastBuzz = next.offRoute.buzzCount;
    });
  }

  /// Called from dispose.
  void _disposeTripTools() => _tripLayer.sub?.cancel();

  Future<void> _handleTripRequest(TripMapRequest r) async {
    _tripSession.consumeRequest(r.seq);
    switch (r.action) {
      case TripMapAction.placeWaypoint:
        _stopMeasureMode();
        setState(() {
          _tripLayer
            ..pickWaypoint = true
            ..pickTripId = r.tripId
            ..pickTripName = r.tripName;
        });
      case TripMapAction.planRoute:
        _startPlanRoute(tripId: r.tripId, tripName: r.tripName);
      case TripMapAction.start:
        await _startTrip(r);
    }
  }

  void _cancelTripWaypointPick() => setState(() {
    _tripLayer
      ..pickWaypoint = false
      ..pickTripId = null
      ..pickTripName = null;
  });

  void _handleTripWaypointPick(double lat, double lon) {
    final tripId = _tripLayer.pickTripId;
    _cancelTripWaypointPick();
    _showPoiTypePicker(lat, lon, forTripId: tripId);
  }

  // ── Plan Route ───────────────────────────────────────────────────────

  void _startPlanRoute({String? tripId, String? tripName}) {
    if (_locationPickMode || _windPickLocation || _tripLayer.pickWaypoint) {
      setState(() {
        _locationPickMode = false;
        _windPickLocation = false;
        _tripLayer.pickWaypoint = false;
      });
    }
    _hikerTools.measure.start(
      mode: MeasureMode.plan,
      tripId: tripId,
      tripName: tripName,
    );
  }

  /// Plan Route taps: a tap near a vertex selects it, the next tap moves
  /// it; anywhere else adds a point.
  void _handleRouteBuilderTap(double lat, double lon) {
    final m = _hikerTools.measure;
    final sel = m.selectedIndex;
    if (sel != null) {
      m.movePoint(sel, lat, lon);
      return;
    }
    final tolerance = MeasureController.metersPerPixel(lat, _mapZoom) * 24;
    final hit = m.nearestPointIndex(lat, lon, maxMeters: tolerance);
    if (hit != null) {
      m.select(hit);
      return;
    }
    m.addPoint(lat, lon);
  }

  Future<void> _saveBuiltRoute() async {
    final m = _hikerTools.measure;
    if (!m.canSave) return;
    final now = DateTime.now();
    final name = await showRouteNameDialog(
      context,
      MeasureController.defaultRouteName(now, tripName: m.tripName),
    );
    if (name == null || !mounted) return;
    final tripId = m.tripId;
    final tripName = m.tripName;
    final route = m.toGpxRoute(id: const Uuid().v4(), name: name, now: now);
    await context.read<GpxRouteCubit>().saveRoute(route);
    if (tripId != null) await _tripSession.attachRoute(tripId, route.id);
    m.stop();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Saved "${route.name}"${tripName != null ? ' to $tripName' : ''}. '
          'Open the route card to download it offline.',
        ),
        backgroundColor: Colors.teal,
      ),
    );
  }

  // ── Start Trip / Follow Route ────────────────────────────────────────

  Future<void> _startTrip(TripMapRequest r) async {
    final gpx = context.read<GpxRouteCubit>();
    final hike = context.read<HikeTrackCubit>();
    final session = _tripSession;
    _stopMeasureMode();
    final trip = r.tripId == null ? null : await session.trips.load(r.tripId!);
    if (!mounted) return;
    var routeId = r.routeId;
    if (routeId == null && trip != null) {
      for (final id in trip.routeIds) {
        if (gpx.state.routes.any((x) => x.id == id)) {
          routeId = id;
          break;
        }
      }
    }
    if (routeId != null) await gpx.activate(routeId);
    if (trip != null) await session.showOnMap(trip.id);
    final routeName = gpx.state.routes
        .where((x) => x.id == routeId)
        .firstOrNull
        ?.name;
    session.beginSession(
      name: trip?.name ?? routeName ?? 'Route',
      tripId: trip?.id,
      routeId: routeId,
    );
    _tripLayer.lastHikePoints = -1;
    if (!mounted) return;
    final hs = hike.state;
    if (hs is HikeTrackRecording || hs is HikeTrackPaused) {
      hike.linkToTrip(trip?.id);
    } else if (context.read<SubscriptionCubit>().isPro) {
      _stopPositionStream();
      await _startHikeWithPermissions(hike, tripId: trip?.id);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Following without recording. Atlix Pro records the hike to '
            'your trip.',
          ),
        ),
      );
    }
    if (mounted) {
      _flyToUser();
      _reportTripPosition();
    }
  }

  /// Feeds the current position into the active trip session (HUD numbers
  /// and the off-route alert).
  void _reportTripPosition() {
    final session = _tripSession;
    final s = session.state.session;
    final lat = _userLat, lon = _userLon;
    if (s == null || lat == null || lon == null) return;
    final l = _tripLayer;
    final route = s.routeId == null
        ? null
        : context
              .read<GpxRouteCubit>()
              .state
              .routes
              .where((r) => r.id == s.routeId)
              .firstOrNull;
    if (route != null && l.profileRouteId != route.id) {
      l.profile = RouteProfile.fromRoute(route);
      l.profileRouteId = route.id;
    }
    final shown = session.state.shownTrip;
    final trip = shown != null && shown.id == s.tripId ? shown : null;
    final byId = {for (final p in _poiAnnotations.values) p.id: p};
    final waypoints = [
      for (final id in trip?.waypointIds ?? const <String>[])
        if (byId[id] case final p?)
          TripWaypointRef(id, p.displayName, p.latitude, p.longitude),
    ];
    final hs = context.read<HikeTrackCubit>().state;
    final pts = hs is HikeTrackRecording
        ? hs.points
        : hs is HikeTrackPaused
        ? hs.points
        : const <HikePoint>[];
    session.reportPosition(
      lat,
      lon,
      route: route == null ? null : l.profile,
      waypoints: waypoints,
      trailhead: pts.isEmpty ? null : (lat: pts.first.lat, lon: pts.first.lon),
    );
  }

  /// Hook from the hike stream: new GPS fix while recording / hike ended.
  void _onTripHikeState(HikeTrackState state) {
    final session = _tripSession;
    if (session.state.session == null) return;
    if (state is HikeTrackRecording &&
        state.points.length != _tripLayer.lastHikePoints) {
      _tripLayer.lastHikePoints = state.points.length;
      _reportTripPosition();
    } else if (state is HikeTrackStopped) {
      // Finish: the summary opens; saving attaches the hike to the trip.
      session.endSession();
    }
  }

  // ── Overlay widgets ──────────────────────────────────────────────────

  List<Widget> _tripOverlayWidgets(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    return [
      if (_tripLayer.pickWaypoint)
        Positioned(
          top: top + 82,
          left: 12,
          right: 12,
          child: Center(
            child: Container(
              key: const ValueKey('trip-pick-banner'),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.tealAccent,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.add_location_alt, size: 16),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Tap map to place waypoint for '
                      '${_tripLayer.pickTripName ?? 'trip'}',
                      style: const TextStyle(
                        color: Colors.black87,
                        fontWeight: FontWeight.w600,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: _cancelTripWaypointPick,
                    child: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
            ),
          ),
        ),
      BlocBuilder<TripSessionCubit, TripSessionState>(
        buildWhen: (a, b) => a.shownTrip != b.shownTrip,
        builder: (context, st) {
          final trip = st.shownTrip;
          if (trip == null) return const SizedBox.shrink();
          return Positioned(
            top: top + 4,
            left: 0,
            right: 0,
            child: Center(
              child: Material(
                key: const ValueKey('trip-map-badge'),
                color: Colors.black87,
                shape: const StadiumBorder(
                  side: BorderSide(color: Colors.yellowAccent),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 2, 0, 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.backpack_outlined,
                        color: Colors.yellowAccent,
                        size: 14,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Trip: ${trip.name} · ${trip.waypointIds.length} pins · '
                        '${trip.routeIds.length} routes · '
                        '${trip.hikeIds.length} hikes',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Hide trip',
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints(
                          minWidth: 30,
                          minHeight: 30,
                        ),
                        padding: EdgeInsets.zero,
                        onPressed: context.read<TripSessionCubit>().hideFromMap,
                        icon: const Icon(
                          Icons.close,
                          color: Colors.white70,
                          size: 16,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
      BlocBuilder<TripSessionCubit, TripSessionState>(
        buildWhen: (a, b) => a.session != b.session || a.offRoute != b.offRoute,
        builder: (context, st) {
          final s = st.session;
          if (s == null) return const SizedBox.shrink();
          final cubit = context.read<TripSessionCubit>();
          return Positioned(
            top: top + 82,
            left: 12,
            right: 12,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                BlocBuilder<HikeTrackCubit, HikeTrackState>(
                  builder: (context, hs) {
                    final hike = context.read<HikeTrackCubit>();
                    return TripHud(
                      session: s,
                      hike: hs,
                      onPause: hike.pause,
                      onResume: () {
                        _stopPositionStream();
                        hike.resume();
                      },
                      onRecord: () {
                        if (!context.read<SubscriptionCubit>().isPro) {
                          _showUpgradeSheet(this.context);
                          return;
                        }
                        _stopPositionStream();
                        _startHikeWithPermissions(hike, tripId: s.tripId);
                      },
                      onFinish: hike.stop,
                      onEnd: cubit.endSession,
                    );
                  },
                ),
                if (st.offRoute.showBanner) ...[
                  const SizedBox(height: 6),
                  OffRouteBanner(
                    status: st.offRoute,
                    onMute: cubit.muteOffRoute,
                  ),
                ],
              ],
            ),
          );
        },
      ),
    ];
  }

  // ── "Show on map" layers ─────────────────────────────────────────────

  Future<void> _syncTripOverlay(Trip? trip) async {
    final map = _mapboxMap;
    if (map == null) return;
    final seq = ++_tripLayer.drawSeq;
    await _removeTripLayers();
    if (trip == null || !mounted) return;
    final routes = context
        .read<GpxRouteCubit>()
        .state
        .routes
        .where((r) => trip.routeIds.contains(r.id))
        .toList();
    List<HikeTrack> hikes = const [];
    try {
      hikes = (await HikeTrackService().loadAll())
          .where((h) => trip.hikeIds.contains(h.id))
          .toList();
    } catch (_) {}
    if (!mounted || seq != _tripLayer.drawSeq) return;
    final pois = _poiAnnotations.values
        .where((p) => trip.waypointIds.contains(p.id))
        .toList();
    final coords = <(double, double)>[];
    String line(Iterable<(double, double)> pts, String kind) {
      final list = pts.toList();
      coords.addAll(list);
      return '{"type":"Feature","geometry":{"type":"LineString","coordinates":[${list.map((p) => '[${p.$2},${p.$1}]').join(',')}]},"properties":{"kind":"$kind"}}';
    }

    final lineFeatures = [
      for (final r in routes)
        for (final s in r.segments)
          if (s.length > 1) line(s.map((p) => (p.lat, p.lon)), 'route'),
      for (final h in hikes)
        if (h.points.length > 1)
          line(h.points.map((p) => (p.lat, p.lon)), 'hike'),
    ];
    final ptFeatures = [
      for (final p in pois)
        '{"type":"Feature","geometry":{"type":"Point","coordinates":[${p.longitude},${p.latitude}]},"properties":{}}',
    ];
    coords.addAll(pois.map((p) => (p.latitude, p.longitude)));
    try {
      await map.style.addSource(
        GeoJsonSource(
          id: _linesSrc,
          data:
              '{"type":"FeatureCollection","features":[${lineFeatures.join(',')}]}',
        ),
      );
      await map.style.addLayer(
        LineLayer(
          id: _linesLayer,
          sourceId: _linesSrc,
          lineColorExpression: [
            'match', ['get', 'kind'], 'route', '#E040FB', '#26C6DA', //
          ],
          lineWidth: 4.0,
          lineOpacity: 0.85,
          lineJoin: LineJoin.ROUND,
          lineCap: LineCap.ROUND,
        ),
      );
      await map.style.addSource(
        GeoJsonSource(
          id: _ptsSrc,
          data:
              '{"type":"FeatureCollection","features":[${ptFeatures.join(',')}]}',
        ),
      );
      await map.style.addLayer(
        CircleLayer(
          id: _ptsLayer,
          sourceId: _ptsSrc,
          circleRadius: 16.0,
          circleOpacity: 0.0,
          circleStrokeWidth: 3.0,
          circleStrokeColor: Colors.yellowAccent.toARGB32(),
        ),
      );
      _tripLayer.layerReady = true;
    } catch (e) {
      debugPrint('[Trip] overlay failed: $e');
    }
    if (coords.isEmpty) return;
    var south = coords.first.$1, north = south;
    var west = coords.first.$2, east = west;
    for (final c in coords) {
      south = math.min(south, c.$1);
      north = math.max(north, c.$1);
      west = math.min(west, c.$2);
      east = math.max(east, c.$2);
    }
    final span = math.max(north - south, east - west);
    final zoom = span <= 0
        ? 15.0
        : (math.log(180 / span) / math.ln2).clamp(3.0, 16.0);
    await map.flyTo(
      CameraOptions(
        center: Point(
          coordinates: Position((east + west) / 2, (north + south) / 2),
        ),
        zoom: zoom,
      ),
      MapAnimationOptions(duration: 1000),
    );
  }

  Future<void> _removeTripLayers() async {
    final map = _mapboxMap;
    if (!_tripLayer.layerReady || map == null) return;
    for (final id in [_ptsLayer, _linesLayer]) {
      try {
        await map.style.removeStyleLayer(id);
      } catch (_) {}
    }
    for (final id in [_ptsSrc, _linesSrc]) {
      try {
        await map.style.removeStyleSource(id);
      } catch (_) {}
    }
    _tripLayer.layerReady = false;
  }
}
