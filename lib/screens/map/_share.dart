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

  /// Lets the user pick how to share a saved pin.
  Future<void> _choosePoiShare(
    BuildContext sheet,
    Poi poi,
    BuildContext anchor,
  ) async {
    final isStand = StandWindService.isStand(poi);
    final choice = await showModalBottomSheet<String>(
      context: sheet,
      backgroundColor: Colors.grey[900],
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isStand)
              ListTile(
                key: const Key('share-item-hunting-spot'),
                leading: const Icon(
                  Icons.forest_outlined,
                  color: Colors.amberAccent,
                ),
                title: const Text('Share hunting spot (opens in Atlix)'),
                subtitle: const Text(
                  'Stand, good winds, walk-in route, parking, linked POIs & measurements',
                ),
                onTap: () => Navigator.pop(c, 'spot'),
              ),
            ListTile(
              key: const Key('share-item-waypoints'),
              leading: const Icon(
                Icons.share_outlined,
                color: Colors.tealAccent,
              ),
              title: const Text('Share waypoint file (opens in Atlix)'),
              subtitle: const Text('Atlix file with photos and notes'),
              onTap: () => Navigator.pop(c, 'file'),
            ),
            ListTile(
              key: const Key('share-more-waypoints'),
              leading: const Icon(Icons.checklist, color: Colors.tealAccent),
              title: const Text('Share several waypoints'),
              subtitle: const Text('Pick more waypoints to send together'),
              onTap: () => Navigator.pop(c, 'many'),
            ),
            ListTile(
              key: const Key('share-waypoint-link'),
              leading: const Icon(Icons.link, color: Colors.white70),
              title: const Text('Share as a link'),
              subtitle: const Text('Location and notes only'),
              onTap: () => Navigator.pop(c, 'link'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'spot':
        if (sheet.mounted) Navigator.pop(sheet);
        final spot = await HuntingSpotService.instance.ensureSpotForStand(poi);
        if (!mounted || spot == null) return;
        await openShareItems(
          context,
          ShareSelection.of('hunting_spots', [spot.id]),
        );
      case 'file':
        if (sheet.mounted) Navigator.pop(sheet);
        await openShareItems(context, ShareSelection.of('waypoints', [poi.id]));
      case 'many':
        _openWaypoints(context, preselect: poi.id);
      case 'link':
        await _sharePoi(poi, anchor.mounted ? anchor : context);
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
