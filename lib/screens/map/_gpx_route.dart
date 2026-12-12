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
  void _openGpxRoutes(BuildContext sheetContext) {
    Navigator.of(
      sheetContext,
      rootNavigator: true,
    ).popUntil((route) => route is! PopupRoute);
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => BlocProvider.value(
          value: context.read<GpxRouteCubit>(),
          child: const GpxRoutesScreen(),
        ),
      ),
    );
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
    if (map == null) return;
    final g = _gpx;
    final route = state.activeRoute;
    if (route == null || !state.visible) {
      await _removeGpxLayers();
      return;
    }
    if (g.ready && g.routeId == route.id) return;

    final isNew = g.routeId != route.id;
    await _removeGpxLayers();
    final lines = [
      for (final s in route.segments)
        if (s.length > 1) '[${s.map((p) => '[${p.lon},${p.lat}]').join(',')}]',
    ];
    final lineJson =
        '{"type":"Feature","geometry":{"type":"MultiLineString","coordinates":[${lines.join(',')}]},"properties":{}}';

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
        lineColor: Colors.deepOrangeAccent.toARGB32(),
        lineWidth: 3.5,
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
    if (isNew) await _flyToGpxRoute(route);
  }

  String _ptFeature(double lon, double lat, String kind) =>
      '{"type":"Feature","geometry":{"type":"Point","coordinates":[$lon,$lat]},"properties":{"kind":"$kind"}}';

  Future<void> _removeGpxLayers() async {
    final g = _gpx;
    if (!g.ready || _mapboxMap == null) return;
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

  /// Frame the whole route.
  Future<void> _flyToGpxRoute(GpxRoute route) async {
    final b = RouteCorridor.routeBounds(route, paddingMeters: 200);
    if (b.isEmpty || _mapboxMap == null) return;
    // Crossing the antimeridian gives two boxes; frame the first.
    final box = b.first;
    final latSpan = (box.north - box.south).abs();
    final lonSpan = (box.east - box.west).abs();
    final midLat = (box.north + box.south) / 2;
    final lonFit =
        math.log(
          360 / math.max(lonSpan, 1e-6) * math.cos(midLat * math.pi / 180),
        ) /
        math.ln2;
    final latFit = math.log(170 / math.max(latSpan, 1e-6)) / math.ln2;
    final zoom = (math.min(lonFit, latFit) + 0.6).clamp(3.0, 16.0);
    await _mapboxMap!.flyTo(
      CameraOptions(
        center: Point(coordinates: Position((box.east + box.west) / 2, midLat)),
        zoom: zoom,
      ),
      MapAnimationOptions(duration: 1200),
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
      listenWhen: (a, b) =>
          a.activeRouteId != b.activeRouteId ||
          a.visible != b.visible ||
          a.routes != b.routes ||
          a.download?.status != b.download?.status,
      listener: (context, state) {
        _syncGpxRoute(state);
        final dl = state.download;
        if (dl == null || dl.status == RouteDownloadStatus.running) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              dl.status == RouteDownloadStatus.done
                  ? 'Offline map saved along "${dl.routeName}"'
                  : (dl.error ?? 'Download failed'),
            ),
            backgroundColor: dl.status == RouteDownloadStatus.done
                ? Colors.teal
                : Colors.red[700],
          ),
        );
        if (dl.status == RouteDownloadStatus.failed) {
          context.read<GpxRouteCubit>().dismissDownload();
        }
      },
      builder: (context, state) {
        final route = state.activeRoute;
        if (route == null) return const SizedBox.shrink();
        final cubit = context.read<GpxRouteCubit>();
        // The trip HUD already shows distance to go; hide this bar while a
        // trip / follow-route session is active.
        return Positioned(
          left: 64,
          right: 64,
          bottom: MediaQuery.of(context).padding.bottom + 5,
          child: TripRouteBarGate(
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
            ),
          ),
        );
      },
    );
  }
}
