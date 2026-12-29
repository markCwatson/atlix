part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Map-side bookkeeping for the shown saved hike (an [Expando], like trips).
class _ShownHikeLayer {
  StreamSubscription<ShownHikeState>? sub;
  bool layerReady = false;
  int drawSeq = 0;
  String? drawnId;
  StreamSubscription<TripSessionState>? tripSub;

  /// A camera fit that could not run yet (map not created / style not
  /// loaded). Retried from [_onStyleLoaded].
  bool fitPending = false;

  /// Bumped on every fit so a stale delayed re-fit does nothing.
  int fitSeq = 0;
}

final _shownHikeLayers = Expando<_ShownHikeLayer>('shownHikeLayer');

/// A saved hike drawn on the main map ("Show on map"): orange line with
/// a green start and red finish marker, a bottom card (Back, stats, X),
/// camera fit.
extension _MapScreenShownHike on _MapScreenState {
  static const _src = 'shown-hike-src';
  static const _line = 'shown-hike-line';
  static const _endsSrc = 'shown-hike-ends-src';
  static const _ends = 'shown-hike-ends';

  _ShownHikeLayer get _shownHike =>
      _shownHikeLayers[this] ??= _ShownHikeLayer();
  ShownHikeCubit get _shownHikeCubit => context.read<ShownHikeCubit>();

  /// Called from initState.
  void _attachShownHikeTools() {
    _shownHike.sub = _shownHikeCubit.stream.listen((next) {
      if (!mounted) return;
      final id = next.track?.id;
      // A rename keeps the same hike: only the pill changes, not the map.
      if (id == _shownHike.drawnId) return;
      if (id != null) {
        _closeMapMenu();
        // The newest overlay wins: never two pills at the same spot.
        final trips = _tripSession;
        if (trips.state.shownTrip != null && trips.state.session == null) {
          trips.hideFromMap();
        }
      }
      _syncShownHike(next.track);
    });
    // A trip preview taking the same spot replaces the shown hike.
    var hadTrip = _tripSession.state.shownTrip != null;
    _shownHike.tripSub = _tripSession.stream.listen((next) {
      final hasTrip = next.shownTrip != null && next.session == null;
      if (hasTrip && !hadTrip && mounted) _shownHikeCubit.hide();
      hadTrip = hasTrip;
    });
  }

  /// Called from dispose.
  void _disposeShownHikeTools() {
    _shownHike.sub?.cancel();
    _shownHike.tripSub?.cancel();
  }

  Future<void> _syncShownHike(HikeTrack? hike) async {
    final map = _mapboxMap;
    if (map == null) return;
    final layer = _shownHike;
    final seq = ++layer.drawSeq;
    await _removeShownHikeLayers();
    layer.drawnId = null;
    if (hike == null || !mounted || seq != layer.drawSeq) return;
    if (hike.points.length < 2) return;
    // Adding sources before the style is loaded fails; remember the fit
    // and let [_onStyleLoaded] draw and frame the hike instead.
    var styleLoaded = true;
    try {
      styleLoaded = await map.style.isStyleLoaded();
    } catch (_) {}
    if (!styleLoaded || !mounted || seq != layer.drawSeq) {
      layer.fitPending = true;
      return;
    }
    final coords = hike.points.map((p) => [p.lon, p.lat]).toList();
    final line =
        '{"type":"Feature","geometry":{"type":"LineString","coordinates":${_coordsJson(coords)}},"properties":{}}';
    final first = hike.points.first, last = hike.points.last;
    String end(HikePoint p, String kind) =>
        '{"type":"Feature","geometry":{"type":"Point","coordinates":[${p.lon},${p.lat}]},"properties":{"kind":"$kind"}}';
    try {
      await map.style.addSource(GeoJsonSource(id: _src, data: line));
      await map.style.addLayer(
        LineLayer(
          id: _line,
          sourceId: _src,
          lineColor: shownHikeOverlayColor.toARGB32(),
          lineWidth: 4.0,
          lineOpacity: 0.9,
          lineJoin: LineJoin.ROUND,
          lineCap: LineCap.ROUND,
        ),
      );
      await map.style.addSource(
        GeoJsonSource(
          id: _endsSrc,
          data:
              '{"type":"FeatureCollection","features":[${end(first, 'start')},${end(last, 'finish')}]}',
        ),
      );
      await map.style.addLayer(
        CircleLayer(
          id: _ends,
          sourceId: _endsSrc,
          circleRadius: 7.0,
          circleColorExpression: [
            'match', ['get', 'kind'], 'start', '#4CAF50', '#F44336', //
          ],
          circleStrokeWidth: 2.0,
          circleStrokeColor: Colors.white.toARGB32(),
        ),
      );
      layer.layerReady = true;
      layer.drawnId = hike.id;
    } catch (e) {
      debugPrint('[ShownHike] overlay failed: $e');
      await _removeShownHikeLayers();
      layer.fitPending = true;
      return;
    }
    if (seq == layer.drawSeq) await _fitShownHike(hike);
  }

  String _coordsJson(List<List<double>> coords) =>
      '[${coords.map((c) => '[${c[0]},${c[1]}]').join(',')}]';

  /// Frame the whole hike (also what tapping the card body does).
  Future<void> _fitShownHike([HikeTrack? hike]) async {
    // The shown hike frames the map: don't recentre on a later GPS fix.
    _noteStartupExplicitTarget();
    // Like a manual pan: startup centring on the user's location must not
    // move the camera back afterwards.
    _startupCamera.markUserMovedMap();
    final map = _mapboxMap;
    hike ??= _shownHikeCubit.track;
    if (hike == null || hike.points.isEmpty) return;
    final layer = _shownHike;
    final fitSeq = ++layer.fitSeq;
    if (map == null) {
      layer.fitPending = true;
      return;
    }
    try {
      final camera = await _shownHikeCamera(map, hike);
      if (camera == null) return;
      await map.flyTo(camera, MapAnimationOptions(duration: 1000));
      layer.fitPending = false;
    } catch (e) {
      debugPrint('[ShownHike] fit failed: $e');
      layer.fitPending = true;
      return;
    }
    // The fit usually runs while the saved hike page is still on top and
    // animating away, and a camera move made then can be dropped or
    // overridden. Re-apply it once the main map is showing again, unless
    // the user has moved the map or the hike was closed meanwhile.
    final id = hike.id;
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 900), () async {
        if (!mounted || fitSeq != layer.fitSeq) return;
        if (_shownHikeCubit.track?.id != id || !layer.layerReady) return;
        if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
        await _refitShownHikeQuietly(id, fitSeq);
      }),
    );
  }

  /// Re-applies the fit without animation (no visible jump when the first
  /// fit already landed).
  Future<void> _refitShownHikeQuietly(String id, int fitSeq) async {
    final map = _mapboxMap;
    final hike = _shownHikeCubit.track;
    if (map == null || hike == null || hike.id != id) return;
    try {
      final camera = await _shownHikeCamera(map, hike);
      if (camera == null || !mounted || fitSeq != _shownHike.fitSeq) return;
      await map.setCamera(camera);
    } catch (e) {
      debugPrint('[ShownHike] re-fit failed: $e');
    }
  }

  Future<CameraOptions?> _shownHikeCamera(MapboxMap map, HikeTrack hike) async {
    if (hike.points.isEmpty || !mounted) return null;
    var south = 90.0, north = -90.0, west = 180.0, east = -180.0;
    for (final p in hike.points) {
      south = math.min(south, p.lat);
      north = math.max(north, p.lat);
      west = math.min(west, p.lon);
      east = math.max(east, p.lon);
    }
    const minSpan = 0.002;
    if (north - south < minSpan) {
      south -= minSpan / 2;
      north += minSpan / 2;
    }
    if (east - west < minSpan) {
      west -= minSpan / 2;
      east += minSpan / 2;
    }
    final top = MediaQuery.of(context).padding.top;
    return map.cameraForCoordinateBounds(
      CoordinateBounds(
        southwest: Point(coordinates: Position(west, south)),
        northeast: Point(coordinates: Position(east, north)),
        infiniteBounds: false,
      ),
      // Bottom padding keeps the track clear of the bottom card and the
      // side menu buttons.
      MbxEdgeInsets(top: top + 130, left: 50, bottom: 210, right: 50),
      null,
      null,
      null,
      null,
    );
  }

  Future<void> _removeShownHikeLayers() async {
    final map = _mapboxMap;
    if (map == null) return;
    for (final id in [_ends, _line]) {
      try {
        await map.style.removeStyleLayer(id);
      } catch (_) {}
    }
    for (final id in [_endsSrc, _src]) {
      try {
        await map.style.removeStyleSource(id);
      } catch (_) {}
    }
    _shownHike.layerReady = false;
  }

  /// Called from [_onStyleLoaded]. A style (re)load drops custom sources
  /// and layers, and a fit requested before the style was ready never ran:
  /// redraw the shown hike and frame it again.
  Future<void> _restoreShownHikeAfterStyleLoad() async {
    final map = _mapboxMap;
    final hike = _shownHikeCubit.track;
    if (map == null || !mounted) return;
    final layer = _shownHike;
    if (hike == null) {
      // Nothing shown: make sure no leftovers from an earlier style remain.
      await _removeShownHikeLayers();
      layer.drawnId = null;
      layer.fitPending = false;
      return;
    }
    var exists = false;
    try {
      exists = await map.style.styleSourceExists(_src);
    } catch (_) {}
    if (!mounted) return;
    if (!exists || layer.drawnId != hike.id) {
      layer.layerReady = false;
      layer.drawnId = null;
      layer.fitPending = false;
      await _syncShownHike(hike);
    } else if (layer.fitPending) {
      layer.fitPending = false;
      await _fitShownHike(hike);
    }
  }

  /// Back on the bottom card: open the saved hike page again. The hike
  /// stays on the map, so closing that page returns to the overlay.
  Future<void> _openShownHikeSummary() async {
    final shown = _shownHikeCubit.track;
    if (shown == null) return;
    final hikes = context.read<HikeTrackCubit>();
    final shownCubit = _shownHikeCubit;
    // Use the latest saved copy (it may have been renamed or recalculated).
    var track = shown;
    try {
      final saved = await hikes.loadSaved();
      for (final t in saved) {
        if (t.id == shown.id) track = t;
      }
    } catch (_) {}
    if (!mounted || !shownCubit.isShown(shown.id)) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => HikeSummaryScreen(
          track: track,
          viewOnly: true,
          onRename: (name) async {
            final updated = await hikes.renameSaved(track.id, name);
            if (updated != null) shownCubit.refresh(updated);
          },
          onRecalculateCalories: (profile) async {
            final updated = await hikes.recalculateSaved(track.id, profile);
            if (updated != null) shownCubit.refresh(updated);
            return updated;
          },
        ),
      ),
    );
    // Back on the main map: frame the hike again in case the camera moved.
    if (mounted && shownCubit.isShown(shown.id)) await _fitShownHike();
  }

  /// The bottom card for the shown saved hike: Back (saved hike page),
  /// name and stats, and X (remove from map). A trip preview and the shown
  /// hike never coexist.
  List<Widget> _shownHikeOverlayWidgets(BuildContext context) {
    return [
      ShownHikeCardLayer(
        // Just above the bottom side menu buttons.
        bottom: sideButtonsBottom(_mapAreaPadding(context)) + 44 + 10,
        onFit: _fitShownHike,
        onBack: _openShownHikeSummary,
      ),
    ];
  }
}
