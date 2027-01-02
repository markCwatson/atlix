part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Map-layer bookkeeping for the active GPX route. Kept in an [Expando] so
/// this feature adds no fields to [_MapScreenState].
class _GpxMapLayer {
  bool ready = false;
  String? routeId;
  RouteProfile? profile;
  bool syncing = false;
  GpxRouteState? pending;

  /// Last [GpxRouteState.showSeq] the map framed the route for.
  int framedShowSeq = 0;

  /// Monotonic counter for camera fits so stale delayed re-fits cancel cleanly.
  int fitSeq = 0;

  /// Last announced download (route id, status).
  (String, RouteDownloadStatus)? lastDownloadKey;

  /// Draft line drawn over the saved route while it is edited.
  List<List<GpxPoint>>? drawnDraft;

  /// Pre-dawn red-light night-vision follow mode.
  bool nightMode = false;
}

final _gpxMapLayers = Expando<_GpxMapLayer>('gpxMapLayer');

/// GPX route overlay, compact route card and Hike-menu entry point.
extension _MapScreenGpxRoute on _MapScreenState {
  static const _src = 'gpx-route-source';
  static const _ptsSrc = 'gpx-route-pts';
  static const _scrubSrc = 'gpx-route-scrub';
  static const _casing = 'gpx-route-casing';
  static const _line = 'gpx-route-line';
  static const _pts = 'gpx-route-circles';
  static const _scrub = 'gpx-route-scrub-circle';
  static const _empty = '{"type":"FeatureCollection","features":[]}';

  _GpxMapLayer get _gpx => _gpxMapLayers[this] ??= _GpxMapLayer();

  /// Open the Routes list (from the Hike menu).
  Future<void> _openGpxRoutes(BuildContext sheetContext) async {
    final cubit = context.read<GpxRouteCubit>();
    final beforeSeq = cubit.state.showSeq;
    Navigator.of(
      sheetContext,
      rootNavigator: true,
    ).popUntil((route) => route is! PopupRoute);
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => BlocProvider.value(
          value: cubit,
          child: const GpxRoutesScreen(),
        ),
      ),
    );
    if (!mounted) return;
    final after = cubit.state;
    final route = after.activeRoute;
    if (route != null && after.visible && after.showSeq != beforeSeq) {
      _noteStartupExplicitTarget();
      _startupCamera.markUserMovedMap();
      await _flyToGpxRoute(route);
    }
  }

  /// Draw, replace or remove the route layers to match [state]. Calls that
  /// arrive mid-sync are coalesced so layers are never added twice.
  Future<void> _syncGpxRoute(GpxRouteState state) async {
    final g = _gpx;
    if (g.syncing) {
      g.pending = state;
      return;
    }
    g.syncing = true;
    try {
      var next = state;
      while (true) {
        await _applyGpxRoute(next);
        final p = g.pending;
        if (p == null) break;
        g.pending = null;
        next = p;
      }
    } catch (e) {
      debugPrint('[GpxRoute] map sync failed: $e');
    } finally {
      g.syncing = false;
    }
  }

  Future<void> _applyGpxRoute(GpxRouteState state) async {
    final map = _mapboxMap;
    final g = _gpx;
    final route = state.activeRoute;
    if (map == null) return;
    if (route == null || !state.visible) {
      await _removeGpxLayers();
      return;
    }
    final showRequested = state.showSeq != g.framedShowSeq;
    g.framedShowSeq = state.showSeq;
    final edit = _routeEditController;
    final draft = edit.active && edit.routeId == route.id
        ? edit.draft?.segments
        : null;
    // A style reload (e.g. switching map style or 2D/3D) drops custom sources
    // without clearing g.ready. Verify the source still exists before reusing.
    if (g.ready) {
      try {
        if (!await map.style.styleSourceExists(_src)) {
          g.ready = false;
        }
      } catch (_) {
        g.ready = false;
      }
    }
    if (g.ready && g.routeId == route.id) {
      if (!identical(draft, g.drawnDraft)) {
        g.drawnDraft = draft;
        await _setGpxRouteLine(draft ?? route.segments);
      }
      // Already drawn. Showing it again from the Routes list still frames it.
      if (showRequested) {
        _noteStartupExplicitTarget();
        _startupCamera.markUserMovedMap();
        await _flyToGpxRoute(route);
      }
      return;
    }
    final isNew = g.routeId != route.id;
    await _removeGpxLayers();
    final lineJson = _gpxLineJson(draft ?? route.segments);
    g.drawnDraft = draft;

    final all = route.points;
    final features = <String>[
      _ptFeature(all.first.lon, all.first.lat, 'start'),
      if (all.length > 1) _ptFeature(all.last.lon, all.last.lat, 'end'),
      for (final w in route.waypoints) _ptFeature(w.lon, w.lat, 'wpt'),
    ];

    await map.style.addSource(GeoJsonSource(id: _src, data: lineJson));
    await map.style.addLayer(
      LineLayer(
        id: _casing,
        sourceId: _src,
        lineColor: Colors.black.toARGB32(),
        lineWidth: 6.0,
        lineOpacity: 0.45,
        lineJoin: LineJoin.ROUND,
        lineCap: LineCap.ROUND,
      ),
    );
    await map.style.addLayer(
      LineLayer(
        id: _line,
        sourceId: _src,
        lineColor: (g.nightMode
                ? const Color(0xFFFF2A2A)
                : Colors.deepOrangeAccent)
            .toARGB32(),
        lineWidth: g.nightMode ? 4.5 : 3.5,
        lineJoin: LineJoin.ROUND,
        lineCap: LineCap.ROUND,
      ),
    );
    await map.style.addSource(
      GeoJsonSource(
        id: _ptsSrc,
        data: '{"type":"FeatureCollection","features":[${features.join(',')}]}',
      ),
    );
    await map.style.addLayer(
      CircleLayer(
        id: _pts,
        sourceId: _ptsSrc,
        circleRadiusExpression: [
          'match', ['get', 'kind'], 'wpt', 4.0, 6.0, //
        ],
        circleColorExpression: [
          'match', ['get', 'kind'], //
          'start', '#43A047', 'end', '#E53935', '#FFFFFF',
        ],
        circleStrokeWidth: 2.0,
        circleStrokeColor: Colors.black87.toARGB32(),
      ),
    );
    await map.style.addSource(GeoJsonSource(id: _scrubSrc, data: _empty));
    await map.style.addLayer(
      CircleLayer(
        id: _scrub,
        sourceId: _scrubSrc,
        circleRadius: 7.0,
        circleColor: Colors.white.toARGB32(),
        circleStrokeWidth: 3.0,
        circleStrokeColor: Colors.deepOrangeAccent.toARGB32(),
      ),
    );
    g.ready = true;
    g.routeId = route.id;
    g.profile = RouteProfile.fromRoute(route);
    if (isNew || showRequested) {
      _noteStartupExplicitTarget();
      // Like a manual pan: startup centring on the user's location must not
      // move the camera back afterwards.
      _startupCamera.markUserMovedMap();
      await _flyToGpxRoute(route);
    }
  }

  static String _gpxLineJson(List<List<GpxPoint>> segments) {
    final lines = [
      for (final s in segments)
        if (s.length > 1) '[${s.map((p) => '[${p.lon},${p.lat}]').join(',')}]',
    ];
    return '{"type":"Feature","geometry":{"type":"MultiLineString","coordinates":[${lines.join(',')}]},"properties":{}}';
  }

  Future<void> _toggleGpxNightMode() async {
    final g = _gpx;
    g.nightMode = !g.nightMode;
    if (mounted) setState(() {});
    final map = _mapboxMap;
    if (map == null || !g.ready) return;
    try {
      await map.style.setStyleLayerProperty(
        _line,
        'line-color',
        g.nightMode ? '#FF2A2A' : '#FF6E40',
      );
      await map.style.setStyleLayerProperty(
        _line,
        'line-width',
        g.nightMode ? 4.5 : 3.5,
      );
    } catch (_) {}
  }

  Future<void> _setGpxRouteLine(List<List<GpxPoint>> segments) async {
    final map = _mapboxMap;
    if (map == null || !_gpx.ready) return;
    try {
      final src = await map.style.getSource(_src) as GeoJsonSource;
      await src.updateGeoJSON(_gpxLineJson(segments));
    } catch (_) {}
  }

  /// Moves the start / end markers (and waypoints) to match [segments].
  Future<void> _setGpxRouteEnds(List<List<GpxPoint>> segments) async {
    final map = _mapboxMap;
    if (map == null || !_gpx.ready) return;
    final all = [for (final s in segments) ...s];
    if (all.isEmpty) return;
    final route = context.read<GpxRouteCubit>().state.activeRoute;
    final features = <String>[
      _ptFeature(all.first.lon, all.first.lat, 'start'),
      if (all.length > 1) _ptFeature(all.last.lon, all.last.lat, 'end'),
      if (route != null)
        for (final w in route.waypoints) _ptFeature(w.lon, w.lat, 'wpt'),
    ];
    try {
      final src = await map.style.getSource(_ptsSrc) as GeoJsonSource;
      await src.updateGeoJSON(
        '{"type":"FeatureCollection","features":[${features.join(',')}]}',
      );
    } catch (_) {}
  }

  String _ptFeature(double lon, double lat, String kind) =>
      '{"type":"Feature","geometry":{"type":"Point","coordinates":[$lon,$lat]},"properties":{"kind":"$kind"}}';

  Future<void> _removeGpxLayers() async {
    final g = _gpx;
    if (_mapboxMap == null) return;
    final style = _mapboxMap!.style;
    for (final id in [_scrub, _pts, _line, _casing]) {
      try {
        await style.removeStyleLayer(id);
      } catch (_) {}
    }
    for (final id in [_scrubSrc, _ptsSrc, _src]) {
      try {
        await style.removeStyleSource(id);
      } catch (_) {}
    }
    g.ready = false;
  }

  Future<CameraOptions> _gpxRouteCamera(
    MapboxMap map,
    RouteFitBounds bounds,
    RouteFitPadding padding,
  ) async {
    var bearing = 0.0;
    var pitch = 0.0;
    if (_is3DEnabled) {
      try {
        final camState = await map.getCameraState();
        bearing = camState.bearing;
        pitch = camState.pitch;
      } catch (_) {
        pitch = 60.0;
      }
    }
    final insets = MbxEdgeInsets(
      top: padding.top,
      left: padding.left,
      bottom: padding.bottom,
      right: padding.right,
    );
    try {
      final camera = await map.cameraForCoordinateBounds(
        CoordinateBounds(
          southwest: Point(coordinates: Position(bounds.west, bounds.south)),
          northeast: Point(coordinates: Position(bounds.east, bounds.north)),
          infiniteBounds: false,
        ),
        insets,
        bearing,
        pitch,
        RouteFit.maxZoom,
        null,
      );
      if (camera.center != null) return camera;
    } catch (e) {
      debugPrint('[GpxRoute] cameraForCoordinateBounds failed: $e');
    }
    final (midLat, midLon) = RouteFit.centerOf(bounds);
    return CameraOptions(
      center: Point(coordinates: Position(midLon, midLat)),
      zoom: 14.0,
      bearing: bearing,
      pitch: pitch,
      padding: insets,
    );
  }

  /// Frame the whole route, clear of the top HUD, the bottom route card
  /// and the side toggles, in both 2D and 3D.
  Future<void> _flyToGpxRoute(GpxRoute route) async {
    final map = _mapboxMap;
    final bounds = RouteFit.boundsOf(route);
    if (map == null || bounds == null || !mounted) return;
    final fitSeq = ++_gpx.fitSeq;
    final mq = MediaQuery.of(context);
    final padding = RouteFit.padding(
      mapHeight: mq.size.height,
      topHudBottom:
          gpsHudTop(mq.padding) +
          math.max(kMapCompassSize, _gpsHudHeight) +
          kTopBannerGap,
      cardBottom: mq.padding.bottom + 5,
    );
    try {
      final camera = await _gpxRouteCamera(map, bounds, padding);
      if (!mounted || fitSeq != _gpx.fitSeq) return;
      await map.flyTo(camera, MapAnimationOptions(duration: 1200));
    } catch (e) {
      debugPrint('[GpxRoute] fit failed: $e');
    }

    // Selecting a route from a pushed screen (e.g. GpxRoutesScreen) can fire
    // flyTo while the page transition is still animating away, causing iOS/Android
    // Mapbox to drop the move. Re-check once the map is back on top.
    final id = route.id;
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 650), () async {
        if (!mounted || fitSeq != _gpx.fitSeq) return;
        final st = context.read<GpxRouteCubit>().state;
        if (st.activeRouteId != id || !st.visible) return;
        if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
        final m = _mapboxMap;
        if (m == null) return;
        try {
          final cur = await m.getCameraState();
          final camLat = cur.center.coordinates.lat.toDouble();
          final camLon = cur.center.coordinates.lng.toDouble();
          if (!RouteFit.needsRefit(
            camLat: camLat,
            camLon: camLon,
            bounds: bounds,
          )) {
            return;
          }
          final camera = await _gpxRouteCamera(m, bounds, padding);
          if (!mounted || fitSeq != _gpx.fitSeq) return;
          await m.flyTo(camera, MapAnimationOptions(duration: 800));
        } catch (e) {
          debugPrint('[GpxRoute] post-pop refit failed: $e');
        }
      }),
    );
  }

  /// Highlight the point [distanceMeters] along the route (null clears it).
  Future<void> _showGpxScrub(double? distanceMeters) async {
    final g = _gpx;
    final profile = g.profile;
    if (!g.ready || _mapboxMap == null || profile == null) return;
    var data = _empty;
    if (distanceMeters != null && profile.points.isNotEmpty) {
      final i = profile.indexAtDistance(distanceMeters);
      final a = profile.points[i];
      var lat = a.lat, lon = a.lon;
      if (i + 1 < profile.points.length && !profile.segmentStart[i + 1]) {
        final b = profile.points[i + 1];
        final span = profile.distances[i + 1] - profile.distances[i];
        final t = span > 0
            ? ((distanceMeters - profile.distances[i]) / span).clamp(0.0, 1.0)
            : 0.0;
        lat += (b.lat - a.lat) * t;
        lon += (b.lon - a.lon) * t;
      }
      data = _ptFeature(lon, lat, 'scrub');
    }
    try {
      final src = await _mapboxMap!.style.getSource(_scrubSrc) as GeoJsonSource;
      await src.updateGeoJSON(data);
    } catch (_) {}
  }

  /// The compact active-route card, positioned between the two toolbars.
  Widget _gpxRouteCard() {
    return BlocConsumer<GpxRouteCubit, GpxRouteState>(
      listenWhen: (a, b) {
        // A route was just put on the map: clear the menu off it.
        if (b.activeRouteId != null &&
            b.visible &&
            (a.showSeq != b.showSeq ||
                a.activeRouteId != b.activeRouteId ||
                !a.visible)) {
          _closeMapMenu();
        }
        return a.activeRouteId != b.activeRouteId ||
          a.visible != b.visible ||
          a.routes != b.routes ||
          a.showSeq != b.showSeq ||
          a.geometryRev != b.geometryRev ||
          a.editSeq != b.editSeq ||
          a.download?.status != b.download?.status;
      },
      listener: (context, state) {
        _onGpxStateForEdit(state);
        _syncGpxRoute(state);
        final dl = state.download;
        // Only announce a download that just finished; re-showing a route
        // (showSeq) must not repeat an earlier "saved" message.
        final dlKey = dl == null ? null : (dl.routeId, dl.status);
        final dlChanged = dlKey != _gpx.lastDownloadKey;
        _gpx.lastDownloadKey = dlKey;
        if (!dlChanged ||
            dl == null ||
            dl.status == RouteDownloadStatus.running) {
          return;
        }
        final done = dl.status == RouteDownloadStatus.done;
        AppNotification.show(
          context,
          done ? AppNotificationKind.success : AppNotificationKind.error,
          done
              ? 'Offline map saved along "${dl.routeName}"'
              : (dl.error ?? 'Download failed'),
        );
        if (dl.status == RouteDownloadStatus.failed) {
          context.read<GpxRouteCubit>().dismissDownload();
        }
      },
      builder: (context, state) {
        final route = state.activeRoute;
        if (route == null) return const SizedBox.shrink();
        final cubit = context.read<GpxRouteCubit>();
        TripSessionCubit? session;
        try {
          session = context.read<TripSessionCubit>();
        } catch (_) {
          session = null;
        }
        // The trip HUD already shows distance to go; hide this bar while a
        // trip / follow-route session is active.
        return Positioned(
          left: 64,
          right: 64,
          bottom: MediaQuery.of(context).padding.bottom + 5,
          child: MapMenuCard(stackOrder: MapCardOrder.route, child: TripRouteBarGate(
            child: ActiveRouteCard(
              key: ValueKey('gpx-card-${route.id}'),
              route: route,
              visible: state.visible,
              download: state.download,
              position: () {
                final lat = _effectiveLat, lon = _effectiveLon;
                return lat != null && lon != null ? (lat, lon) : null;
              },
              onVisibleChanged: cubit.setVisible,
              onClose: cubit.clearActive,
              onDownload: () => cubit.downloadOffline(route.id),
              onScrub: _showGpxScrub,
              nightMode: _gpx.nightMode,
              onToggleNightMode: _toggleGpxNightMode,
              onEdit: _routeEditController.active
                  ? null
                  : () => _startRouteEdit(),
              // Same Follow Route request as the Routes list.
              onFollow: session == null
                  ? null
                  : () => session!.followRoute(route.id),
              following:
                  session != null && session.state.session?.routeId == route.id,
              onStopFollowing: session?.endSession,
            ),
          )),
        );
      },
    );
  }
}
