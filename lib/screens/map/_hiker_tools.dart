part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// State for the hiker map tools, kept in one object so [_MapScreenState]
/// only needs a single field: the distance / elevation measuring tool and
/// the hooks that let AI result screens drop waypoints on this map.
class _HikerTools {
  final MeasureController measure = MeasureController(
    elevationLookup: ElevationService().getElevationMetersOrNull,
  );

  PolylineAnnotationManager? lineManager;
  CircleAnnotationManager? dotManager;
  VoidCallback? measureListener;

  /// Annotation id of the selected route point's dot (the only draggable one).
  String? selectedDotId;
  AiWaypointMapHooks? aiHooks;

  // Pick-a-spot placement of an AI identification (see _ai_placement.dart).
  VoidCallback? aiListener;
  bool aiPlacing = false;
  PointAnnotation? aiPin;
  String? aiPinType;
  Future<void> aiPinChain = Future.value();

  /// Points last drawn, so elevation-only updates skip a redraw.
  String _drawnKey = '';
  bool _drawing = false;
  bool _dirty = false;
}

extension _MapScreenHikerTools on _MapScreenState {
  /// Called from initState.
  void _attachHikerTools() {
    final hooks = AiWaypointMapHooks(
      onAdded: (poi) async {
        if (mounted) await _addPoiAnnotation(poi);
        if (mounted &&
            _standWindConesEnabled &&
            StandWindService.isStand(poi)) {
          unawaited(_refreshStandWindCones());
        }
      },
    );
    _hikerTools.aiHooks = hooks;
    AiWaypointService.instance.attachMap(hooks);
    _attachAiPlacement();

    void listener() => _redrawMeasure();
    _hikerTools.measureListener = listener;
    _hikerTools.measure.addListener(listener);
  }

  /// Called from dispose.
  void _disposeHikerTools() {
    _disposeAiPlacement();
    final hooks = _hikerTools.aiHooks;
    if (hooks != null) AiWaypointService.instance.detachMap(hooks);
    final listener = _hikerTools.measureListener;
    if (listener != null) _hikerTools.measure.removeListener(listener);
    _hikerTools.measure.dispose();
  }

  /// Enters measuring mode (from the Tools menu).
  void _startMeasureMode() {
    _cancelPoiMove();
    if (_locationPickMode || _windPickLocation) {
      setState(() {
        _locationPickMode = false;
        _windPickLocation = false;
      });
    }
    _hikerTools.measure.start();
  }

  void _stopMeasureMode() => _hikerTools.measure.stop();

  /// True while the quick distance measuring tool is on (not Plan Route).
  bool get _measuring =>
      _hikerTools.measure.active && !_hikerTools.measure.isPlanning;

  /// Tools menu Measure button: starts measuring, or stops it if it is
  /// already on.
  void _toggleMeasureMode() {
    if (_measuring) {
      _stopMeasureMode();
    } else {
      _startMeasureMode();
    }
  }

  /// Round Measure button shown in the bottom-left Tools menu (free, all
  /// activity profiles). Highlighted while measuring.
  Widget _measureButton() {
    return ListenableBuilder(
      listenable: _hikerTools.measure,
      builder: (context, _) {
        final measuring = _measuring;
        return SizedBox(
          width: 44,
          height: 44,
          child: FloatingActionButton(
            key: const Key('map-measure-button'),
            heroTag: 'measure',
            mini: true,
            tooltip: measuring ? 'Stop Measuring' : 'Measure Distance',
            backgroundColor: measuring ? Colors.orangeAccent : Colors.black87,
            onPressed: _toggleMeasureMode,
            child: Icon(
              Icons.straighten,
              color: measuring ? Colors.black : Colors.white,
              size: 20,
            ),
          ),
        );
      },
    );
  }

  /// Compact read-out pinned under the profile chip while measuring.
  Widget _measureOverlay(BuildContext context) {
    return ListenableBuilder(
      listenable: _hikerTools.measure,
      builder: (context, _) {
        final m = _hikerTools.measure;
        if (!m.active) return const SizedBox.shrink();
        return Positioned(
          top: MediaQuery.of(context).padding.top + 82 + _gpsHudBand,
          left: 12,
          right: 12,
          child: m.isPlanning
              ? RouteBuilderPanel(
                  controller: m,
                  onSave: _saveBuiltRoute,
                  onClose: _stopMeasureMode,
                )
              : MeasurePanel(
                  controller: m,
                  onClose: _stopMeasureMode,
                  onSaveToSpot: () => unawaited(_saveMeasurementToSpot()),
                ),
        );
      },
    );
  }

  Future<void> _saveMeasurementToSpot() async {
    final m = _hikerTools.measure;
    if (!m.canSave) return;
    final spot = await showHuntingSpotPickerSheet(
      context,
      title: 'Save Measurement to Hunting Spot',
      subtitle: 'Attach this distance line so it shows with the spot.',
    );
    if (!mounted || spot == null) return;
    final units = context.units;
    final defaultLabel = '${units.distance(m.totalMeters)} measurement';
    final label = await showSaveToSpotLabelDialog(
      context,
      title: 'Save Measurement',
      defaultLabel: defaultLabel,
    );
    if (!mounted || label == null) return;
    final pts = m.points;
    final elevs = m.elevations;
    final measurement = SpotMeasurement(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      label: label,
      points: [
        for (var i = 0; i < pts.length; i++)
          SpotPoint(
            lat: pts[i].lat,
            lon: pts[i].lon,
            elevationMeters: i < elevs.length ? elevs[i] : null,
          ),
      ],
      totalMeters: m.totalMeters,
      bearingDeg: m.lastBearingDegrees,
      createdAt: DateTime.now(),
    );
    await HuntingSpotService.instance.addMeasurement(spot.id, measurement);
    if (!mounted) return;
    AppNotification.success(context, 'Saved "$label" to hunting spot');
  }

  /// Plan Route: the selected point was dragged and dropped, so move it
  /// there (distance and elevation are recalculated by the controller).
  /// Plan Route: long-pressing a vertex dot selects it for moving/deleting.
  void _onRouteDotLongPress(CircleAnnotation dot) {
    final m = _hikerTools.measure;
    if (!m.isPlanning) return;
    final c = dot.geometry.coordinates;
    m.handlePlanLongPress(c.lat.toDouble(), c.lng.toDouble(), zoom: _mapZoom);
  }

  void _onRouteDotDragEnd(CircleAnnotation dot) {
    final m = _hikerTools.measure;
    final sel = m.selectedIndex;
    if (!m.isPlanning || sel == null || dot.id != _hikerTools.selectedDotId) {
      return;
    }
    final c = dot.geometry.coordinates;
    m.movePoint(sel, c.lat.toDouble(), c.lng.toDouble());
  }

  /// Redraws the measured route (line + point dots). Calls that arrive
  /// while a redraw is running are coalesced into one more pass.
  Future<void> _redrawMeasure() async {
    final tools = _hikerTools;
    final map = _mapboxMap;
    if (map == null) return;
    if (tools._drawing) {
      tools._dirty = true;
      return;
    }
    tools._drawing = true;
    try {
      do {
        tools._dirty = false;
        final points = tools.measure.points;
        final planning = tools.measure.isPlanning;
        final selected = tools.measure.selectedIndex;
        final key =
            '${planning ? 'plan' : 'measure'}|$selected|'
            '${points.map((p) => '${p.lat},${p.lon}').join(';')}';
        if (key == tools._drawnKey) continue;
        tools.lineManager ??= await map.annotations
            .createPolylineAnnotationManager();
        if (tools.dotManager == null) {
          final dots = await map.annotations.createCircleAnnotationManager();
          dots.longPressEvents(onLongPress: _onRouteDotLongPress);
          dots.dragEvents(onEnd: _onRouteDotDragEnd);
          tools.dotManager = dots;
        }
        await tools.lineManager!.deleteAll();
        await tools.dotManager!.deleteAll();
        if (points.length >= 2) {
          await tools.lineManager!.create(
            PolylineAnnotationOptions(
              geometry: LineString(
                coordinates: [for (final p in points) Position(p.lon, p.lat)],
              ),
              lineColor: (planning ? Colors.amberAccent : Colors.tealAccent)
                  .toARGB32(),
              lineWidth: 4.0,
            ),
          );
        }
        tools.selectedDotId = null;
        if (points.isNotEmpty) {
          final dots = await tools.dotManager!.createMulti([
            for (var i = 0; i < points.length; i++)
              CircleAnnotationOptions(
                geometry: Point(
                  coordinates: Position(points[i].lon, points[i].lat),
                ),
                circleRadius: i == selected ? 10.0 : 6.0,
                circleColor: (i == selected ? Colors.orange : Colors.white)
                    .toARGB32(),
                circleStrokeColor: (planning ? Colors.amber : Colors.teal)
                    .toARGB32(),
                circleStrokeWidth: 2.5,
                // Only the selected point can be dragged (select, then drag).
                isDraggable: planning && i == selected,
              ),
          ]);
          if (planning && selected != null && selected < dots.length) {
            tools.selectedDotId = dots[selected]?.id;
          }
        }
        tools._drawnKey = key;
      } while (tools._dirty);
    } catch (_) {
      // Drawing is best-effort; the read-out still shows the numbers.
      tools._drawnKey = '';
    } finally {
      tools._drawing = false;
    }
  }
}
