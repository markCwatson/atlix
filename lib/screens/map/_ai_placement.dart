part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// "Pick a spot on the map" for AI-identification waypoints. The result
/// screens start placement through [AiWaypointService.placement]; this
/// draws the preview pin and banner and saves only when the user confirms.
extension _MapScreenAiPlacement on _MapScreenState {
  AiPlacementController get _aiPlacement =>
      AiWaypointService.instance.placement;

  /// Called from initState.
  void _attachAiPlacement() {
    void listener() {
      if (!mounted) return;
      if (_aiPlacement.active && !_hikerTools.aiPlacing) {
        _cancelOtherPickModes();
      }
      _hikerTools.aiPlacing = _aiPlacement.active;
      setState(() {});
      _hikerTools.aiPinChain = _hikerTools.aiPinChain.then(
        (_) => _reconcileAiPin(),
      );
    }

    _hikerTools.aiListener = listener;
    _aiPlacement.addListener(listener);
  }

  /// Called from dispose.
  void _disposeAiPlacement() {
    final listener = _hikerTools.aiListener;
    if (listener != null) _aiPlacement.removeListener(listener);
    _aiPlacement.cancel();
  }

  /// Placement owns map taps, so any other tap-to-pick mode ends.
  void _cancelOtherPickModes() {
    _closeMapMenu();
    _stopMeasureMode();
    setState(() {
      _locationPickMode = false;
      _windPickLocation = false;
      _weatherPickLocation = false;
      _tripLayer.pickWaypoint = false;
    });
    if (_originCubit.state.isPicking) _cancelPick();
  }

  /// Makes the preview pin match the controller: none without a spot, else
  /// one pin with the identification's icon at the spot.
  Future<void> _reconcileAiPin() async {
    final tools = _hikerTools;
    try {
      final manager = _poiManager;
      final request = _aiPlacement.request;
      final spot = _aiPlacement.spot;
      if (manager == null) return;
      final old = tools.aiPin;
      if (request == null || spot == null) {
        if (old != null) await manager.delete(old);
        tools.aiPin = null;
        return;
      }
      final geometry = Point(coordinates: Position(spot.$2, spot.$1));
      if (old != null && tools.aiPinType == request.typeId) {
        old.geometry = geometry;
        await manager.update(old);
        return;
      }
      if (old != null) await manager.delete(old);
      tools.aiPin = await manager.create(
        PointAnnotationOptions(
          geometry: geometry,
          iconImage: 'wp-${request.typeId}',
          iconSize: _MapScreenPoi._waypointIconSize,
          iconAnchor: IconAnchor.BOTTOM,
        ),
      );
      tools.aiPinType = request.typeId;
    } catch (_) {
      tools.aiPin = null;
    }
  }

  void _setAiPlacementSpot(double lat, double lon) =>
      _aiPlacement.setSpot(lat, lon);

  void _cancelAiPlacement() => _aiPlacement.cancel();

  /// "My location" only moves the preview pin; the user still confirms.
  void _useMyLocationForAiPlacement() {
    final lat = _effectiveLat, lon = _effectiveLon;
    if (lat == null || lon == null) {
      AppNotification.info(
        context,
        'Waiting for your location. Tap the map instead.',
      );
      return;
    }
    _aiPlacement.setSpot(lat, lon);
    _mapboxMap?.flyTo(
      CameraOptions(center: Point(coordinates: Position(lon, lat))),
      MapAnimationOptions(duration: 350),
    );
  }

  Future<void> _confirmAiPlacement() async {
    if (!_aiPlacement.hasSpot) return;
    final tripId = context.read<TripSessionCubit>().state.session?.tripId;
    final result = await AiWaypointService.instance.confirmPlacement(
      hikeId: context.read<HikeTrackCubit>().activeHikeId,
    );
    if (!mounted) return;
    final poi = result.poi;
    if (poi == null) {
      AppNotification.error(
        context,
        result.failure == AiPinFailure.saveFailed
            ? 'Could not save the waypoint'
            : 'Tap the map to choose a spot first',
      );
      return;
    }
    if (tripId != null) {
      try {
        await context.read<TripSessionCubit>().attachWaypoint(tripId, poi.id);
      } catch (_) {
        // The waypoint is saved; it just isn't linked to the trip.
      }
      if (!mounted) return;
    }
    AppNotification.success(
      context,
      'Waypoint "${poi.displayName}" added to map',
    );
  }

  /// Banner with Place here / My location / cancel, under the profile chip.
  List<Widget> _aiPlacementOverlay(BuildContext context) {
    if (!_aiPlacement.active) return const [];
    return [
      Positioned(
        top: MediaQuery.of(context).padding.top + 82 + _gpsHudBand,
        left: 12,
        right: 12,
        child: Center(
          child: AiPlacementBanner(
            controller: _aiPlacement,
            onUseMyLocation: _useMyLocationForAiPlacement,
            onConfirm: _confirmAiPlacement,
            onCancel: _cancelAiPlacement,
          ),
        ),
      ),
    ];
  }
}
