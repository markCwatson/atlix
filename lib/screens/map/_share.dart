part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Waypoint sharing for [_MapScreenState]: the Share button on a saved pin,
/// and opening `markcwatson.dev/atlix/pin` / `atlix://pin` links.
extension _MapScreenShare on _MapScreenState {
  // One map screen exists for the app's lifetime, so link state lives here
  // rather than as fields on the state class.
  static StreamSubscription<SharedWaypoint>? _linkSub;
  static final List<SharedWaypoint> _pendingLinks = [];
  static bool _linkSheetOpen = false;

  /// Starts listening for share links (cold start and warm resume).
  void _initSharedWaypointLinks() {
    _linkSub?.cancel();
    _linkSub = WaypointLinkService().waypoints.listen((waypoint) {
      _pendingLinks.add(waypoint);
      _flushSharedWaypointLinks();
    });
  }

  void _disposeSharedWaypointLinks() {
    _linkSub?.cancel();
    _linkSub = null;
  }

  /// Shows queued shared waypoints one at a time, once the map is ready.
  Future<void> _flushSharedWaypointLinks() async {
    if (_linkSheetOpen || _pendingLinks.isEmpty) return;
    if (!mounted || _mapboxMap == null || _poiManager == null) return;
    final waypoint = _pendingLinks.removeAt(0);
    _linkSheetOpen = true;
    try {
      await _showSharedWaypoint(waypoint);
    } finally {
      _linkSheetOpen = false;
    }
    if (mounted) _flushSharedWaypointLinks();
  }

  Future<void> _showSharedWaypoint(SharedWaypoint waypoint) async {
    final map = _mapboxMap;
    if (map == null) return;
    _closeMapMenu();
    // A shared waypoint link is an explicit target: don't recentre on GPS.
    _noteStartupExplicitTarget();
    final geometry = Point(
      coordinates: Position(waypoint.longitude, waypoint.latitude),
    );

    // Temporary pin so the user can see where it is before saving.
    final preview = await _poiManager?.create(
      PointAnnotationOptions(
        geometry: geometry,
        iconImage: 'wp-${waypoint.typeId}',
        iconSize: _MapScreenPoi._waypointIconSize,
        iconAnchor: IconAnchor.BOTTOM,
      ),
    );
    if (!mounted) return;
    map.flyTo(
      CameraOptions(
        center: geometry,
        zoom: _mapZoom < 14 ? 15 : _mapZoom,
        padding: MbxEdgeInsets(
          top: MediaQuery.of(context).padding.top,
          left: 0,
          bottom: MediaQuery.sizeOf(context).height * 0.45,
          right: 0,
        ),
      ),
      MapAnimationOptions(duration: 800),
    );

    final alreadySaved = _poiAnnotations.values.any(
      (p) =>
          (p.latitude - waypoint.latitude).abs() < 1e-6 &&
          (p.longitude - waypoint.longitude).abs() < 1e-6,
    );
    final action = await SharedWaypointSheet.show(
      context,
      waypoint,
      alreadySaved: alreadySaved,
    );

    if (preview != null) await _poiManager?.delete(preview);
    if (!mounted) return;
    switch (action) {
      case SharedWaypointAction.save:
        await _dropPoiPin(
          waypoint.typeId,
          waypoint.latitude,
          waypoint.longitude,
          name: waypoint.displayName,
          note: waypoint.note,
        );
        if (!mounted) return;
        AppNotification.success(context, 'Saved "${waypoint.displayName}"');
      case SharedWaypointAction.directions:
        _startInAppDirections(
          waypoint.latitude,
          waypoint.longitude,
          name: waypoint.displayName,
        );
      case SharedWaypointAction.dismiss:
        break;
    }
  }

  /// Opens the native share sheet for a saved pin.
  Future<void> _sharePoi(Poi poi, BuildContext anchor) async {
    final box = anchor.findRenderObject() as RenderBox?;
    final origin = box != null && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    try {
      await const WaypointShareService().share(poi, origin: origin);
    } catch (e) {
      if (!mounted) return;
      AppNotification.error(context, "Couldn't open the share sheet");
    }
  }
}
