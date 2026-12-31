part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// "Move waypoint" mode for [_MapScreenState]: a saved pin is made draggable
/// and the next map tap (or long-press) also places it. The move card shows
/// the live position with Cancel / Save; nothing is stored until Save.
extension _MapScreenPoiMove on _MapScreenState {
  /// Called once the POI manager exists: follows drags of the pin being moved.
  /// Only that pin is ever draggable, so panning the map over other pins
  /// never moves them by accident.
  void _attachPoiMoveDrag() {
    _poiManager?.dragEvents(onChanged: _onPoiPinDrag, onEnd: _onPoiPinDrag);
  }

  void _onPoiPinDrag(PointAnnotation dragged) {
    final pin = _poiMovePin;
    if (!_poiMove.active || pin == null || dragged.id != pin.id) return;
    _poiMovePin = dragged;
    final c = dragged.geometry.coordinates;
    _poiMove.moveTo(c.lat.toDouble(), c.lng.toDouble());
  }

  /// Enters move mode for [poi] (from the waypoint sheet's "Move Waypoint").
  Future<void> _startPoiMove(Poi poi) async {
    final pin = _poiPinById[poi.id];
    final manager = _poiManager;
    if (pin == null || manager == null) return;
    _closeMapMenu();
    _cancelPoiMove();
    // One map mode at a time: drop any other pick / measure mode first.
    if (_hikerTools.measure.active) _stopMeasureMode();
    if (_originCubit.state.isPicking) _cancelPick();
    setState(() {
      _locationPickMode = false;
      _windPickLocation = false;
      _weatherPickLocation = false;
      _tripLayer.pickWaypoint = false;
    });
    _poiMovePin = pin;
    _poiMove.begin(_poiAnnotations[pin.id] ?? poi);
    setState(() {});
    pin.isDraggable = true;
    await manager.update(pin);
  }

  /// A map tap / long-press while moving: the pin jumps there.
  void _placePoiMove(double lat, double lon) {
    final pin = _poiMovePin;
    if (pin == null || !_poiMove.active) return;
    _poiMove.moveTo(lat, lon);
    pin.geometry = Point(coordinates: Position(lon, lat));
    _poiManager?.update(pin);
  }

  /// Leaves move mode and puts the pin back where it was saved.
  void _cancelPoiMove() {
    final original = _poiMove.poi;
    final pin = _poiMovePin;
    if (original == null) return;
    _poiMovePin = null;
    _poiMove.end();
    if (pin != null) {
      pin.isDraggable = false;
      pin.geometry = Point(
        coordinates: Position(original.longitude, original.latitude),
      );
      _poiManager?.update(pin);
    }
    if (mounted) setState(() {});
  }

  /// Saves the new position, keeps the pin where it is and confirms.
  Future<void> _savePoiMove() async {
    final original = _poiMove.poi;
    final pin = _poiMovePin;
    if (original == null || pin == null || !_poiMove.hasMoved) return;
    final lat = _poiMove.latitude;
    final lon = _poiMove.longitude;
    _poiMovePin = null; // ignore taps / drags while saving
    final moved = await _poiService.moveTo(original.id, lat, lon);
    if (!mounted) return;
    pin.isDraggable = false;
    pin.geometry = Point(coordinates: Position(lon, lat));
    await _poiManager?.update(pin);
    if (!mounted) return;
    _poiMove.end();
    setState(() {});
    if (moved == null) {
      AppNotification.error(
        context,
        '"${original.displayName}" no longer exists',
      );
      _refreshPoiAnnotations();
      return;
    }
    _poiAnnotations[pin.id] = moved;
    _poiPinById[moved.id] = pin;
    if (_standWindConesEnabled) unawaited(_refreshStandWindCones());
    // A trip shown on the map draws its waypoints; redraw with the new spot.
    final shown = _tripSession.state.shownTrip;
    if (shown != null && shown.waypointIds.contains(moved.id)) {
      _syncTripOverlay(shown);
    }
    AppNotification.success(context, 'Moved "${moved.displayName}"');
  }

  /// The "Move waypoint" card, under the profile chip (nothing when idle).
  Widget _poiMoveBanner(BuildContext context) {
    if (!_poiMove.active) return const SizedBox.shrink();
    return Positioned(
      top: MediaQuery.of(context).padding.top + 82 + _gpsHudBand,
      left: 12,
      right: 12,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: WaypointMoveBanner(
            controller: _poiMove,
            onSave: _savePoiMove,
            onCancel: _cancelPoiMove,
          ),
        ),
      ),
    );
  }
}
