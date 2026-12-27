part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Map-side bookkeeping for the shown saved hike (an [Expando], like trips).
class _ShownHikeLayer {
  StreamSubscription<ShownHikeState>? sub;
  bool layerReady = false;
  int drawSeq = 0;
  String? drawnId;
  StreamSubscription<TripSessionState>? tripSub;
}

final _shownHikeLayers = Expando<_ShownHikeLayer>('shownHikeLayer');

/// A saved hike drawn on the main map ("Show on Main Map"): teal line with
/// a green start and red finish marker, a dismissible pill, camera fit.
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
          lineColor: Colors.teal.toARGB32(),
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
      return;
    }
    if (seq == layer.drawSeq) await _fitShownHike(hike);
  }

  String _coordsJson(List<List<double>> coords) =>
      '[${coords.map((c) => '[${c[0]},${c[1]}]').join(',')}]';

  /// Frame the whole hike (also what tapping the pill does).
  Future<void> _fitShownHike([HikeTrack? hike]) async {
    // The shown hike frames the map: don't recentre on a later GPS fix.
    _noteStartupExplicitTarget();
    final map = _mapboxMap;
    hike ??= _shownHikeCubit.track;
    if (map == null || hike == null || hike.points.isEmpty) return;
    var south = 90.0, north = -90.0, west = 180.0, east = -180.0;
    for (final p in hike.points) {
      south = math.min(south, p.lat);
      north = math.max(north, p.lat);
      west = math.min(west, p.lon);
      east = math.max(east, p.lon);
    }
    // Never ask for a zero-size box (a hike that barely moved).
    const minSpan = 0.002;
    if (north - south < minSpan) {
      south -= minSpan / 2;
      north += minSpan / 2;
    }
    if (east - west < minSpan) {
      west -= minSpan / 2;
      east += minSpan / 2;
    }
    try {
      final top = MediaQuery.of(context).padding.top;
      final camera = await map.cameraForCoordinateBounds(
        CoordinateBounds(
          southwest: Point(coordinates: Position(west, south)),
          northeast: Point(coordinates: Position(east, north)),
          infiniteBounds: false,
        ),
        MbxEdgeInsets(top: top + 130, left: 50, bottom: 140, right: 50),
        null,
        null,
        null,
        null,
      );
      await map.flyTo(camera, MapAnimationOptions(duration: 1000));
    } catch (e) {
      debugPrint('[ShownHike] fit failed: $e');
    }
  }

  Future<void> _removeShownHikeLayers() async {
    final map = _mapboxMap;
    if (!_shownHike.layerReady || map == null) return;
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

  /// The dismissible hike pill. Hidden while the big trip HUD card is up
  /// (it takes the same spot); a trip preview and the pill never coexist.
  List<Widget> _shownHikeOverlayWidgets(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    return [
      BlocBuilder<TripSessionCubit, TripSessionState>(
        buildWhen: (a, b) => a.showHudCard != b.showHudCard,
        builder: (context, trip) => trip.showHudCard
            ? const SizedBox.shrink()
            : ShownHikePillLayer(
                top: top + 82 + _gpsHudBand,
                onFit: _fitShownHike,
              ),
      ),
    ];
  }
}
