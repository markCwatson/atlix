part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Map state for editing a saved route. Kept in an [Expando] so this
/// feature adds no fields to [_MapScreenState].
class _RouteEditMapState {
  final RouteEditController controller = RouteEditController();
  bool layersReady = false;
  bool drawing = false;
  bool redraw = false;
  bool sheetOpen = false;
  bool handlingTap = false;

  /// Last [GpxRouteState.editSeq] handled.
  int editSeq = 0;

  /// Last [GpxRouteState.geometryRev] drawn.
  int geometryRev = 0;
}

final _routeEditStates = Expando<_RouteEditMapState>('routeEdit');

/// Editing a saved route by splitting segments: entry points (Routes list
/// "Edit", the route card pencil, tapping a segment), the step banner and
/// the edit-mode map layers.
extension _MapScreenRouteEdit on _MapScreenState {
  static const _editVtxSrc = 'gpx-route-edit-vertices';
  static const _editVtx = 'gpx-route-edit-vertices-circles';
  static const _editSelSrc = 'gpx-route-edit-selected';
  static const _editSel = 'gpx-route-edit-selected-line';
  static const _editEndsSrc = 'gpx-route-edit-ends';
  static const _editEnds = 'gpx-route-edit-ends-circles';
  static const _editEndsLabel = 'gpx-route-edit-ends-labels';
  static const _editEmpty = '{"type":"FeatureCollection","features":[]}';

  /// Screen-pixel tolerance for tapping a route segment.
  static const _segmentTapTolerancePx = 22.0;

  _RouteEditMapState get _routeEdit {
    final existing = _routeEditStates[this];
    if (existing != null) return existing;
    final created = _RouteEditMapState();
    // Undo and "Other segment" change the controller from the banner;
    // redraw the draft line and highlights whenever it changes.
    created.controller.addListener(() {
      if (!mounted) return;
      setState(() {});
      if (created.controller.active) unawaited(_drawRouteEdit());
    });
    _routeEditStates[this] = created;
    return created;
  }

  RouteEditController get _routeEditController => _routeEdit.controller;

  /// Starts editing the active route, optionally with [segment] selected.
  void _startRouteEdit({RouteLeg? segment}) {
    final cubit = context.read<GpxRouteCubit>();
    final state = cubit.state;
    final route = state.activeRoute;
    if (route == null) return;
    if (!state.visible) cubit.setVisible(true);
    // Other tap modes would fight with editing taps.
    if (_hikerTools.measure.isPlanning || _hikerTools.measure.active) return;
    _routeEditController.start(route, segment: segment);
    setState(() {});
    unawaited(_drawRouteEdit());
  }

  Future<void> _saveRouteEdit() async {
    final c = _routeEditController;
    if (!c.active) return;
    final id = c.routeId;
    final edited = c.takeSave();
    setState(() {});
    await _clearRouteEditLayers();
    if (!mounted) return;
    if (edited != null && id != null) {
      await context.read<GpxRouteCubit>().updateGeometry(edited);
      if (mounted) {
        AppNotification.show(
          context,
          AppNotificationKind.success,
          'Route "${edited.name}" updated',
        );
      }
    } else {
      await _redrawSavedRoute();
    }
  }

  void _cancelRouteEdit() {
    final c = _routeEditController;
    if (!c.active) return;
    c.cancel();
    setState(() {});
    unawaited(() async {
      await _clearRouteEditLayers();
      await _redrawSavedRoute();
    }());
  }

  /// Redraws the saved route line (after cancel, or save with no change).
  Future<void> _redrawSavedRoute() async {
    final g = _gpx;
    g.routeId = null;
    await _syncGpxRoute(context.read<GpxRouteCubit>().state);
  }

  /// Called from the route-card listener when the cubit changes.
  void _onGpxStateForEdit(GpxRouteState state) {
    final e = _routeEdit;
    if (state.editSeq != e.editSeq) {
      e.editSeq = state.editSeq;
      final route = state.activeRoute;
      if (route != null && route.id == state.editRouteId) {
        if (e.controller.active) e.controller.cancel();
        _startRouteEdit();
      }
    }
    if (state.geometryRev != e.geometryRev) {
      e.geometryRev = state.geometryRev;
      // The saved line changed: force the route layers to rebuild.
      _gpx.routeId = null;
    }
    // The edited route was cleared or replaced: drop the draft.
    final c = e.controller;
    if (c.active && state.activeRouteId != c.routeId) {
      c.cancel();
      unawaited(_clearRouteEditLayers());
    }
  }

  /// Handles a map tap while editing, or a tap on the shown route's line.
  /// Returns true when the tap was consumed.
  Future<bool> _handleRouteEditTap(MapContentGestureContext gesture) async {
    final map = _mapboxMap;
    if (map == null) return false;
    final c = _routeEditController;
    final lat = gesture.point.coordinates.lat.toDouble();
    final lon = gesture.point.coordinates.lng.toDouble();
    if (c.active) {
      if (c.step == RouteEditStep.placePoint) {
        c.placePoint(lat, lon);
        unawaited(_drawRouteEdit());
        return true;
      }
      final draft = c.draft;
      if (draft == null) return true;
      final hit = await _nearestRouteLeg(draft, gesture);
      if (hit != null) {
        c.selectLeg(hit.leg);
        unawaited(_drawRouteEdit());
      }
      return true;
    }

    final state = context.read<GpxRouteCubit>().state;
    final route = state.activeRoute;
    if (route == null || !state.visible || !_gpx.ready) return false;
    if (_routeEdit.sheetOpen) return true;
    final hit = await _nearestRouteLeg(route, gesture);
    if (hit == null || !mounted) return false;
    _routeEdit.sheetOpen = true;
    try {
      final split = await showSplitSegmentSheet(context, route.name);
      if (!mounted || split == null) return true;
      _startRouteEdit(segment: split ? hit.leg : null);
    } finally {
      _routeEdit.sheetOpen = false;
    }
    return true;
  }

  /// Nearest leg of [route] to the tap, in screen pixels.
  Future<RouteLegHit?> _nearestRouteLeg(
    GpxRoute route,
    MapContentGestureContext gesture,
  ) async {
    final map = _mapboxMap;
    if (map == null) return null;
    final pts = route.points;
    if (pts.length < 2) return null;
    try {
      final px = await map.pixelsForCoordinates([
        for (final p in pts) Point(coordinates: Position(p.lon, p.lat)),
      ]);
      if (px.length != pts.length) return null;
      // Screen position of each point, keyed by segment and index (points
      // can repeat, e.g. out-and-back routes).
      final screen = <(int, int), FlatPoint>{};
      var k = 0;
      for (var s = 0; s < route.segments.length; s++) {
        for (var i = 0; i < route.segments[s].length; i++, k++) {
          final q = px[k];
          if (q != null) screen[(s, i)] = (x: q.x, y: q.y);
        }
      }
      FlatPoint lookup(GpxPoint p) {
        for (var s = 0; s < route.segments.length; s++) {
          final i = route.segments[s].indexWhere((q) => identical(q, p));
          if (i >= 0) return screen[(s, i)] ?? (x: -1e9, y: -1e9);
        }
        return (x: -1e9, y: -1e9);
      }
      final t = gesture.touchPosition;
      return RouteEditGeometry.nearestLeg(
        route,
        (x: t.x, y: t.y),
        lookup,
        tolerance: _segmentTapTolerancePx,
      );
    } catch (e) {
      debugPrint('[RouteEdit] hit test failed: $e');
      return null;
    }
  }

  String _editFeature(double lon, double lat, String label) =>
      '{"type":"Feature","geometry":{"type":"Point","coordinates":[$lon,$lat]},"properties":{"label":"$label"}}';

  Future<void> _ensureRouteEditLayers() async {
    final map = _mapboxMap;
    final e = _routeEdit;
    if (map == null || e.layersReady) return;
    final style = map.style;
    await style.addSource(GeoJsonSource(id: _editSelSrc, data: _editEmpty));
    await style.addLayer(
      LineLayer(
        id: _editSel,
        sourceId: _editSelSrc,
        lineColor: Colors.cyanAccent.toARGB32(),
        lineWidth: 7.0,
        lineJoin: LineJoin.ROUND,
        lineCap: LineCap.ROUND,
      ),
    );
    await style.addSource(GeoJsonSource(id: _editVtxSrc, data: _editEmpty));
    await style.addLayer(
      CircleLayer(
        id: _editVtx,
        sourceId: _editVtxSrc,
        circleRadius: 3.5,
        circleColor: Colors.white.toARGB32(),
        circleStrokeWidth: 1.5,
        circleStrokeColor: Colors.deepOrange.shade900.toARGB32(),
      ),
    );
    await style.addSource(GeoJsonSource(id: _editEndsSrc, data: _editEmpty));
    await style.addLayer(
      CircleLayer(
        id: _editEnds,
        sourceId: _editEndsSrc,
        circleRadius: 9.0,
        circleColorExpression: [
          'match', ['get', 'label'], 'C', '#00E5FF', '#FFFFFF',
        ],
        circleStrokeWidth: 3.0,
        circleStrokeColor: Colors.cyan.shade700.toARGB32(),
      ),
    );
    await style.addLayer(
      SymbolLayer(
        id: _editEndsLabel,
        sourceId: _editEndsSrc,
        textFieldExpression: ['get', 'label'],
        textSize: 12.0,
        textColor: Colors.black.toARGB32(),
        textAllowOverlap: true,
        textIgnorePlacement: true,
      ),
    );
    e.layersReady = true;
  }

  Future<void> _clearRouteEditLayers() async {
    final e = _routeEdit;
    final map = _mapboxMap;
    if (!e.layersReady || map == null) return;
    for (final id in [_editEndsLabel, _editEnds, _editVtx, _editSel]) {
      try {
        await map.style.removeStyleLayer(id);
      } catch (_) {}
    }
    for (final id in [_editEndsSrc, _editVtxSrc, _editSelSrc]) {
      try {
        await map.style.removeStyleSource(id);
      } catch (_) {}
    }
    e.layersReady = false;
  }

  /// Draws the draft line, the edit vertices and the selected segment.
  Future<void> _drawRouteEdit() async {
    final e = _routeEdit;
    if (e.drawing) {
      e.redraw = true;
      return;
    }
    e.drawing = true;
    try {
      do {
        e.redraw = false;
        await _drawRouteEditOnce();
      } while (e.redraw);
    } catch (err) {
      debugPrint('[RouteEdit] draw failed: $err');
    } finally {
      e.drawing = false;
    }
  }

  Future<void> _drawRouteEditOnce() async {
    final map = _mapboxMap;
    final c = _routeEditController;
    final draft = c.draft;
    if (map == null || !c.active || draft == null) return;
    // Make sure the route layers exist (the route may have been hidden).
    if (!_gpx.ready) {
      await _syncGpxRoute(context.read<GpxRouteCubit>().state);
    }
    await _ensureRouteEditLayers();
    final style = map.style;

    final lines = [
      for (final s in draft.segments)
        if (s.length > 1) '[${s.map((p) => '[${p.lon},${p.lat}]').join(',')}]',
    ];
    try {
      final src = await style.getSource(_MapScreenGpxRoute._src) as GeoJsonSource;
      await src.updateGeoJSON(
        '{"type":"Feature","geometry":{"type":"MultiLineString","coordinates":[${lines.join(',')}]},"properties":{}}',
      );
    } catch (_) {}
    await _setGpxRouteEnds(draft.segments);

    // Project every vertex once for thinning.
    final all = draft.points;
    final px = await map.pixelsForCoordinates([
      for (final p in all) Point(coordinates: Position(p.lon, p.lat)),
    ]);
    final projected = <FlatPoint>[
      for (final s in px) s == null ? (x: -1e9, y: -1e9) : (x: s.x, y: s.y),
    ];
    final sel = c.selected;
    final ends = sel == null ? null : RouteEditGeometry.legEnds(draft, sel);

    final vertices = <String>[];
    var offset = 0;
    for (var s = 0; s < draft.segments.length; s++) {
      final seg = draft.segments[s];
      final base = offset;
      offset += seg.length;
      final keep = <int>{};
      if (sel != null && sel.segment == s) {
        keep
          ..add(sel.index)
          ..add(sel.index + 1);
      }
      final idx = RouteEditGeometry.thinnedVertices(
        seg,
        (p) {
          // Index of p within this segment (points can repeat).
          var i = 0;
          while (i < seg.length && !identical(seg[i], p)) {
            i++;
          }
          return projected[base + (i < seg.length ? i : 0)];
        },
        keep: keep,
      );
      for (final i in idx) {
        vertices.add(_editFeature(seg[i].lon, seg[i].lat, ''));
      }
    }
    try {
      final src = await style.getSource(_editVtxSrc) as GeoJsonSource;
      await src.updateGeoJSON(
        '{"type":"FeatureCollection","features":[${vertices.join(',')}]}',
      );
    } catch (_) {}

    var selJson = _editEmpty;
    final endFeatures = <String>[];
    if (sel != null && ends != null) {
      final (a, b) = ends;
      selJson =
          '{"type":"Feature","geometry":{"type":"LineString","coordinates":[[${a.lon},${a.lat}],[${b.lon},${b.lat}]]},"properties":{}}';
      endFeatures
        ..add(_editFeature(a.lon, a.lat, 'A'))
        ..add(_editFeature(b.lon, b.lat, 'B'));
    }
    try {
      final src = await style.getSource(_editSelSrc) as GeoJsonSource;
      await src.updateGeoJSON(selJson);
      final es = await style.getSource(_editEndsSrc) as GeoJsonSource;
      await es.updateGeoJSON(
        '{"type":"FeatureCollection","features":[${endFeatures.join(',')}]}',
      );
    } catch (_) {}
  }

  /// A style (re)load drops custom sources and layers. Called from
  /// [_onStyleLoaded]: re-adds the route layers and, while editing, the
  /// edit layers, vertices and selection.
  Future<void> _restoreRouteEditAfterStyleReload() async {
    final map = _mapboxMap;
    if (map == null || !mounted) return;
    final g = _gpx;
    if (g.ready) {
      var exists = true;
      try {
        exists = await map.style.styleSourceExists(_MapScreenGpxRoute._src);
      } catch (_) {}
      if (!exists) {
        g.ready = false;
        g.routeId = null;
        if (!mounted) return;
        await _syncGpxRoute(context.read<GpxRouteCubit>().state);
      }
    }
    final e = _routeEdit;
    if (e.layersReady) {
      var exists = true;
      try {
        exists = await map.style.styleSourceExists(_editVtxSrc);
      } catch (_) {}
      if (!exists) e.layersReady = false;
    }
    if (e.controller.active) await _drawRouteEdit();
  }

  /// The edit banner, under the top HUD.
  Widget _routeEditBanner(BuildContext context) {
    if (!_routeEditController.active) return const SizedBox.shrink();
    return Positioned(
      top: MediaQuery.of(context).padding.top + 82 + _gpsHudBand,
      left: 12,
      right: 12,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: RouteEditBanner(
            controller: _routeEditController,
            onSave: _saveRouteEdit,
            onCancel: _cancelRouteEdit,
          ),
        ),
      ),
    );
  }
}
