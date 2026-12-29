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

  /// Flutter overlay handle over the selected vertex. A Flutter pan
  /// starts immediately (iOS Mapbox draggable annotations need a long
  /// press), and the handle is a widget, so redraws cannot delete it.
  Offset? handleScreen;

  /// Serializes handle position lookups so an older projection cannot
  /// overwrite a newer one.
  Future<void> handleSync = Future<void>.value();
  bool handleSyncScheduled = false;
  bool draggingVertex = false;

  /// Last finger position of the overlay drag, in map-local logical pixels.
  Offset? dragFinger;

  /// Vertices currently drawn as dots (after zoom-based thinning), so dense
  /// tracks only hit-test visible dots and do not steal segment taps.
  List<RouteVertex> drawnVertices = const [];

  /// Last [GpxRouteState.editSeq] handled.
  int editSeq = 0;

  /// Last [GpxRouteState.geometryRev] drawn.
  int geometryRev = 0;
}

final _routeEditStates = Expando<_RouteEditMapState>('routeEdit');

/// Editing a saved route by splitting segments or moving vertices: entry
/// points (Routes list "Edit", the route card pencil, tapping a segment),
/// the step banner, the edit-mode map layers, and live vertex dragging.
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
  static const _segmentTapTolerancePx = 34.0;

  /// Screen-pixel tolerance for tapping a drawn vertex dot to move it.
  static const _vertexTapTolerancePx = 16.0;

  /// Minimum spacing between drawn vertex dots so there is always room to tap
  /// a segment between neighbouring dots on dense tracks.
  static const _vertexMinSpacingPx = 32.0;

  _RouteEditMapState get _routeEdit {
    final existing = _routeEditStates[this];
    if (existing != null) return existing;
    final created = _RouteEditMapState();
    // Undo, Clear selection, and live drag previews change the controller;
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
    _closeMapMenu();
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
    final e = _routeEdit;
    final c = _routeEditController;
    final lat = gesture.point.coordinates.lat.toDouble();
    final lon = gesture.point.coordinates.lng.toDouble();
    if (c.active) {
      if (e.handlingTap || e.draggingVertex) return true;
      e.handlingTap = true;
      try {
        if (c.step == RouteEditStep.placePoint) {
          c.placePoint(lat, lon);
          return true;
        }
        if (c.step == RouteEditStep.moveVertex) {
          c.moveVertex(lat, lon);
          return true;
        }
        final draft = c.draft;
        if (draft == null) return true;
        final proj = await _projectRouteForHitTest(draft);
        if (!mounted || !c.active) return true;
        final tapScreen = (
          x: gesture.touchPosition.x,
          y: gesture.touchPosition.y,
        );
        final tapGeo = GpxPoint(lat: lat, lon: lon);

        // Check visible vertex dots first so tapping a vertex selects it to move.
        final vHit = RouteEditGeometry.nearestVertexHybrid(
          draft,
          tapScreen: tapScreen,
          tapGeo: tapGeo,
          zoom: proj.zoom,
          screenProject: proj.screenProject,
          candidates: e.drawnVertices.isNotEmpty ? e.drawnVertices : null,
          tolerance: _vertexTapTolerancePx,
        );
        if (vHit != null) {
          c.selectVertex(vHit.vertex);
          return true;
        }

        // Otherwise check segments (with Mercator fallback for off-screen ends).
        final hit = RouteEditGeometry.nearestLegHybrid(
          draft,
          tapScreen: tapScreen,
          tapGeo: tapGeo,
          zoom: proj.zoom,
          screenProject: proj.screenProject,
          tolerance: _segmentTapTolerancePx,
        );
        if (hit != null) {
          c.selectLeg(hit.leg);
        }
        return true;
      } finally {
        e.handlingTap = false;
      }
    }

    final state = context.read<GpxRouteCubit>().state;
    final route = state.activeRoute;
    if (route == null || !state.visible || !_gpx.ready) return false;
    if (e.sheetOpen) return true;
    final hit = await _nearestRouteLeg(route, gesture);
    if (hit == null || !mounted) return false;
    e.sheetOpen = true;
    try {
      final split = await showSplitSegmentSheet(context, route.name);
      if (!mounted || split == null) return true;
      _startRouteEdit(segment: split ? hit.leg : null);
    } finally {
      e.sheetOpen = false;
    }
    return true;
  }

  /// Projects all points of [route] once in O(N) with an exact camera zoom
  /// and safe fallback when Mapbox projection fails or returns off-screen
  /// sentinels `(-1, -1)`.
  Future<({double zoom, FlatPoint? Function(int s, int i) screenProject})>
  _projectRouteForHitTest(GpxRoute route) async {
    final map = _mapboxMap;
    var zoom = _mapZoom;
    if (map != null) {
      try {
        zoom = (await map.getCameraState()).zoom;
      } catch (_) {}
    }
    final pts = route.points;
    if (map == null || pts.isEmpty) {
      return (zoom: zoom, screenProject: (_, _) => null);
    }
    try {
      final px = await map.pixelsForCoordinates([
        for (final p in pts) Point(coordinates: Position(p.lon, p.lat)),
      ]);
      if (px.length != pts.length) {
        return (zoom: zoom, screenProject: (_, _) => null);
      }
      final offsets = <int>[];
      var total = 0;
      for (final seg in route.segments) {
        offsets.add(total);
        total += seg.length;
      }
      FlatPoint? lookup(int s, int i) {
        if (s < 0 || s >= offsets.length) return null;
        final k = offsets[s] + i;
        if (k < 0 || k >= px.length) return null;
        final q = px[k];
        return q == null ? null : (x: q.x, y: q.y);
      }

      return (zoom: zoom, screenProject: lookup);
    } catch (e) {
      debugPrint('[RouteEdit] screen projection failed, using Mercator: $e');
      return (zoom: zoom, screenProject: (_, _) => null);
    }
  }

  /// Nearest leg of [route] to the tap, in logical pixels (hybrid screen +
  /// Web Mercator fallback for off-screen endpoints).
  Future<RouteLegHit?> _nearestRouteLeg(
    GpxRoute route,
    MapContentGestureContext gesture,
  ) async {
    if (route.points.length < 2) return null;
    final proj = await _projectRouteForHitTest(route);
    final t = gesture.touchPosition;
    final geo = GpxPoint(
      lat: gesture.point.coordinates.lat.toDouble(),
      lon: gesture.point.coordinates.lng.toDouble(),
    );
    return RouteEditGeometry.nearestLegHybrid(
      route,
      tapScreen: (x: t.x, y: t.y),
      tapGeo: geo,
      zoom: proj.zoom,
      screenProject: proj.screenProject,
      tolerance: _segmentTapTolerancePx,
    );
  }

  /// Sends an annotation tap that Mapbox did not pass to [_onMapTap] to the
  /// route editor, using the last pointer-down position on the map.
  Future<void> _forwardAnnotationTapToRouteEdit() async {
    final map = _mapboxMap;
    final touch = _lastMapPointer;
    if (map == null || touch == null || !_routeEditController.active) return;
    try {
      final point = await map.coordinateForPixel(
        ScreenCoordinate(x: touch.dx, y: touch.dy),
      );
      if (!mounted || !_routeEditController.active) return;
      await _handleRouteEditTap(
        MapContentGestureContext(
          touchPosition: ScreenCoordinate(x: touch.dx, y: touch.dy),
          point: point,
          gestureState: GestureState.ended,
        ),
      );
    } catch (err) {
      debugPrint('[RouteEdit] annotation tap forward failed: $err');
    }
  }

  /// Coalesces camera-change updates of the overlay handle position.
  void _scheduleRouteEditHandleSync() {
    final e = _routeEdit;
    if (e.handleSyncScheduled) return;
    e.handleSyncScheduled = true;
    scheduleMicrotask(() {
      e.handleSyncScheduled = false;
      if (!mounted) return;
      e.handleSync = e.handleSync.then((_) => _syncRouteEditDragHandle());
    });
  }

  Future<void> _syncRouteEditDragHandle() async {
    final e = _routeEdit;
    final c = _routeEditController;
    final map = _mapboxMap;
    if (e.draggingVertex) return;
    final draft = c.draft;
    final selVtx = c.active && draft != null ? c.selectedVertex : null;
    final pt = selVtx == null
        ? null
        : RouteEditGeometry.vertexPoint(draft!, selVtx);
    Offset? next;
    if (pt != null && map != null) {
      try {
        final px = await map.pixelForCoordinate(
          Point(coordinates: Position(pt.lon, pt.lat)),
        );
        next = Offset(px.x, px.y);
      } catch (_) {
        return;
      }
    }
    if (!mounted || e.draggingVertex) return;
    // Selection may have changed while projecting.
    final still = c.active && c.selectedVertex != null;
    if (pt != null && !still) return;
    if (pt == null) next = null;
    if (e.handleScreen != next) {
      e.handleScreen = next;
      setState(() {});
    }
  }

  Offset? _mapLocalOf(Offset global) {
    final box = _mapBoxKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.globalToLocal(global);
  }

  void _onOverlayVertexDragStart(DragStartDetails details) {
    final e = _routeEdit;
    final c = _routeEditController;
    if (!c.active || c.step != RouteEditStep.moveVertex) return;
    e.draggingVertex = true;
    e.dragFinger = _mapLocalOf(details.globalPosition) ?? e.handleScreen;
  }

  void _onOverlayVertexDragUpdate(DragUpdateDetails details) {
    final e = _routeEdit;
    final c = _routeEditController;
    if (!e.draggingVertex || !c.active || c.step != RouteEditStep.moveVertex) {
      return;
    }
    final local = _mapLocalOf(details.globalPosition);
    if (local == null) return;
    e.dragFinger = local;
    e.handleScreen = local;
    setState(() {});
    unawaited(_previewOverlayVertexDrag(local));
  }

  Future<void> _previewOverlayVertexDrag(Offset local) async {
    final map = _mapboxMap;
    final c = _routeEditController;
    if (map == null) return;
    try {
      final point = await map.coordinateForPixel(
        ScreenCoordinate(x: local.dx, y: local.dy),
      );
      if (!mounted || !_routeEdit.draggingVertex) return;
      // Ignore stale previews that finished after the finger moved on.
      if (_routeEdit.dragFinger != local) return;
      c.previewMoveVertex(
        point.coordinates.lat.toDouble(),
        point.coordinates.lng.toDouble(),
      );
    } catch (_) {}
  }

  Future<void> _onOverlayVertexDragEnd() async {
    final e = _routeEdit;
    final c = _routeEditController;
    final map = _mapboxMap;
    final local = e.dragFinger;
    if (!e.draggingVertex) return;
    e.draggingVertex = false;
    e.dragFinger = null;
    if (!c.active ||
        c.step != RouteEditStep.moveVertex ||
        map == null ||
        local == null) {
      c.cancelVertexPreview();
      await _drawRouteEdit();
      return;
    }
    try {
      final point = await map.coordinateForPixel(
        ScreenCoordinate(x: local.dx, y: local.dy),
      );
      if (!mounted) return;
      c.commitMoveVertex(
        point.coordinates.lat.toDouble(),
        point.coordinates.lng.toDouble(),
      );
    } catch (_) {
      c.cancelVertexPreview();
    }
    if (mounted) await _drawRouteEdit();
  }

  void _onOverlayVertexDragCancel() {
    final e = _routeEdit;
    if (!e.draggingVertex) return;
    e.draggingVertex = false;
    e.dragFinger = null;
    _routeEditController.cancelVertexPreview();
    unawaited(_drawRouteEdit());
  }

  /// Overlay handle centred on the selected vertex. Only this small area
  /// captures pans, so panning the map elsewhere is unchanged.
  Widget _routeEditVertexHandle() {
    final e = _routeEdit;
    final c = _routeEditController;
    final pos = e.handleScreen;
    if (!c.active ||
        c.step != RouteEditStep.moveVertex ||
        c.selectedVertex == null ||
        pos == null) {
      return const SizedBox.shrink();
    }
    const size = 44.0;
    return Positioned(
      left: pos.dx - size / 2,
      top: pos.dy - size / 2,
      width: size,
      height: size,
      child: GestureDetector(
        key: const ValueKey('route-edit-vertex-handle'),
        behavior: HitTestBehavior.opaque,
        onPanStart: _onOverlayVertexDragStart,
        onPanUpdate: _onOverlayVertexDragUpdate,
        onPanEnd: (_) => unawaited(_onOverlayVertexDragEnd()),
        onPanCancel: _onOverlayVertexDragCancel,
        child: Center(
          child: Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: Colors.amberAccent,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.cyan.shade700, width: 3),
            ),
          ),
        ),
      ),
    );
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
        circleRadius: 5.0,
        circleColor: Colors.white.toARGB32(),
        circleStrokeWidth: 2.0,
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
          'match',
          ['get', 'label'],
          'C',
          '#00E5FF',
          '#FFFFFF',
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
    e.draggingVertex = false;
    e.dragFinger = null;
    e.handleScreen = null;
    e.drawnVertices = const [];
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

  /// Draws the draft line, the edit vertices, selection highlight, and
  /// draggable vertex handle.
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
    final e = _routeEdit;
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
      final src =
          await style.getSource(_MapScreenGpxRoute._src) as GeoJsonSource;
      await src.updateGeoJSON(
        '{"type":"Feature","geometry":{"type":"MultiLineString","coordinates":[${lines.join(',')}]},"properties":{}}',
      );
    } catch (_) {}
    await _setGpxRouteEnds(draft.segments);

    final sel = c.selected;
    final ends = sel == null ? null : RouteEditGeometry.legEnds(draft, sel);
    final selVtx = c.selectedVertex;

    // While live-dragging a vertex, skip expensive vertex-dot re-projection
    // and only update the route line + highlighted adjoining segments so the
    // drag stays smooth and the native drag handle is never interrupted.
    if (!e.draggingVertex) {
      final proj = await _projectRouteForHitTest(draft);
      final vertices = <String>[];
      final drawn = <RouteVertex>[];
      for (var s = 0; s < draft.segments.length; s++) {
        final seg = draft.segments[s];
        final keep = <int>{};
        if (sel != null && sel.segment == s) {
          keep
            ..add(sel.index)
            ..add(sel.index + 1);
        }
        if (selVtx != null && selVtx.segment == s) {
          keep.add(selVtx.index);
          if (selVtx.index > 0) keep.add(selVtx.index - 1);
          if (selVtx.index + 1 < seg.length) keep.add(selVtx.index + 1);
        }
        // Use Mercator pixels for consistent thinning even for off-screen pts.
        final idx = RouteEditGeometry.thinnedVertices(
          seg,
          (p) => RouteEditGeometry.mercatorPixel(p, proj.zoom),
          minSpacing: _vertexMinSpacingPx,
          keep: keep,
        );
        for (final i in idx) {
          drawn.add(RouteVertex(s, i));
          vertices.add(_editFeature(seg[i].lon, seg[i].lat, ''));
        }
      }
      e.drawnVertices = drawn;
      try {
        final src = await style.getSource(_editVtxSrc) as GeoJsonSource;
        await src.updateGeoJSON(
          '{"type":"FeatureCollection","features":[${vertices.join(',')}]}',
        );
      } catch (_) {}
    }

    var selJson = _editEmpty;
    final endFeatures = <String>[];
    if (sel != null && ends != null) {
      final (a, b) = ends;
      selJson =
          '{"type":"Feature","geometry":{"type":"LineString","coordinates":[[${a.lon},${a.lat}],[${b.lon},${b.lat}]]},"properties":{}}';
      endFeatures
        ..add(_editFeature(a.lon, a.lat, 'A'))
        ..add(_editFeature(b.lon, b.lat, 'B'));
    } else if (selVtx != null) {
      final adj = RouteEditGeometry.adjacentPoints(draft, selVtx);
      if (adj.length >= 2) {
        final coords = adj.map((p) => '[${p.lon},${p.lat}]').join(',');
        selJson =
            '{"type":"Feature","geometry":{"type":"LineString","coordinates":[$coords]},"properties":{}}';
      }
    }
    try {
      final src = await style.getSource(_editSelSrc) as GeoJsonSource;
      await src.updateGeoJSON(selJson);
      final es = await style.getSource(_editEndsSrc) as GeoJsonSource;
      await es.updateGeoJSON(
        '{"type":"FeatureCollection","features":[${endFeatures.join(',')}]}',
      );
    } catch (_) {}

    // Sync the draggable handle for a selected vertex (never touch it while
    // a drag gesture is active). The existing handle is moved in place
    // instead of deleted and recreated, so its id stays stable and a drag
    // that starts during a redraw is not lost.
    e.handleSync = e.handleSync.then((_) => _syncRouteEditDragHandle());
    await e.handleSync;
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
      if (!exists) {
        e.layersReady = false;
        e.draggingVertex = false;
      }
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
