/// A plain latitude/longitude pair used by the startup camera logic.
class LatLonPoint {
  final double lat;
  final double lon;
  const LatLonPoint(this.lat, this.lon);

  /// Whether the coordinates are finite and within valid ranges.
  bool get isValid =>
      lat.isFinite &&
      lon.isFinite &&
      lat.abs() <= 90 &&
      lon.abs() <= 180 &&
      !(lat == 0 && lon == 0);

  @override
  bool operator ==(Object other) =>
      other is LatLonPoint && other.lat == lat && other.lon == lon;

  @override
  int get hashCode => Object.hash(lat, lon);

  @override
  String toString() => 'LatLonPoint($lat, $lon)';
}

/// The map camera (centre + zoom) the user was last looking at.
class MapViewport {
  final LatLonPoint center;
  final double zoom;
  const MapViewport(this.center, this.zoom);

  bool get isValid =>
      center.isValid && zoom.isFinite && zoom >= 0 && zoom <= 25.5;

  @override
  bool operator ==(Object other) =>
      other is MapViewport && other.center == center && other.zoom == zoom;

  @override
  int get hashCode => Object.hash(center, zoom);

  @override
  String toString() => 'MapViewport($center, zoom: $zoom)';
}

/// What the map should do for the startup camera right now.
enum StartupCameraMove {
  /// Nothing to do.
  none,

  /// Restore the saved map viewport (centre + zoom) from the last session.
  restoreViewport,

  /// Jump (no animation) to the last known / saved GPS location.
  jumpToLastKnown,

  /// Move to the live GPS fix (startup centring is then complete).
  centerOnLiveFix,
}

/// Decides where the map camera goes when the app opens.
///
/// Priority:
/// 1. The saved map viewport from the previous session (where the user was
///    last looking). When one exists, neither the last known location nor a
///    live GPS fix moves the camera; the recenter button still does.
/// 2. Otherwise (first launch), the last known location (persisted or OS
///    cached), then the first live GPS fix, exactly once per startup.
///
/// Automatic startup moves are suppressed once the user has panned/zoomed or
/// the app opened a specific target (shared waypoint link, GPX route, shown
/// hike, ...). An explicit target always wins.
///
/// The first GPS fix can arrive before or after the map exists, so every
/// event is recorded and [takeNextMove] answers "what should the camera do
/// now?" regardless of ordering. Pure Dart so every race is unit testable.
class StartupCameraController {
  bool _mapReady = false;
  MapViewport? _savedViewport;
  LatLonPoint? _lastKnown;
  LatLonPoint? _liveFix;
  bool _viewportApplied = false;
  bool _lastKnownApplied = false;
  bool _liveApplied = false;
  bool _userMovedMap = false;
  bool _explicitTarget = false;

  bool get mapReady => _mapReady;
  MapViewport? get savedViewport => _savedViewport;
  LatLonPoint? get lastKnown => _lastKnown;
  LatLonPoint? get liveFix => _liveFix;
  bool get centeredOnLiveFix => _liveApplied;
  bool get restoredViewport => _viewportApplied;

  /// Whether automatic startup camera moves are suppressed.
  bool get suppressed => _userMovedMap || _explicitTarget;

  bool get userMovedMap => _userMovedMap;
  bool get explicitTarget => _explicitTarget;

  /// Whether the camera is (or was restored to) a real place rather than the
  /// untouched middle-of-USA fallback. Only then may the viewport be saved.
  bool get showingRealPlace =>
      _viewportApplied ||
      _lastKnownApplied ||
      _liveApplied ||
      _userMovedMap ||
      _explicitTarget;

  /// The centre the map should open at, if anything is known yet.
  LatLonPoint? get initialCenter =>
      _savedViewport?.center ?? _liveFix ?? _lastKnown;

  /// The zoom the map should open at when restoring a saved viewport.
  double? get initialZoom => _savedViewport?.zoom;

  /// Records the saved viewport from the previous session.
  void setSavedViewport(MapViewport? viewport) {
    if (viewport == null || !viewport.isValid) return;
    _savedViewport ??= viewport;
  }

  /// Records a last known location (persisted or OS cached).
  void setLastKnown(LatLonPoint? point) {
    if (point == null || !point.isValid) return;
    _lastKnown ??= point;
  }

  /// Records the first live GPS fix. Later fixes do not move the camera.
  void setLiveFix(LatLonPoint point) {
    if (!point.isValid) return;
    _liveFix ??= point;
  }

  void markMapReady() => _mapReady = true;

  /// The user panned, zoomed or otherwise moved the map by hand.
  void markUserMovedMap() => _userMovedMap = true;

  /// The app centred the map on a specific target (shared waypoint link,
  /// GPX route, shown hike, ...).
  void markExplicitTarget() => _explicitTarget = true;

  /// Marks the camera as showing a real place (e.g. the map opened directly
  /// on the initial centre, or the recenter button was used).
  void markShowingRealPlace() => _lastKnownApplied = true;

  /// Returns the move the camera should make now and marks it as applied.
  StartupCameraMove takeNextMove() {
    if (!_mapReady || suppressed) return StartupCameraMove.none;
    if (_savedViewport != null) {
      // The saved viewport wins over last known location and live GPS.
      _liveApplied = true;
      _lastKnownApplied = true;
      if (_viewportApplied) return StartupCameraMove.none;
      _viewportApplied = true;
      return StartupCameraMove.restoreViewport;
    }
    if (_liveFix != null) {
      if (_liveApplied) return StartupCameraMove.none;
      _liveApplied = true;
      _lastKnownApplied = true;
      return StartupCameraMove.centerOnLiveFix;
    }
    if (_lastKnown != null && !_lastKnownApplied) {
      _lastKnownApplied = true;
      return StartupCameraMove.jumpToLastKnown;
    }
    return StartupCameraMove.none;
  }

  /// The centre of the last startup move that was applied, for re-applying
  /// after the style finishes loading (camera changes made before the style
  /// loads or before the iOS platform view is sized can be dropped).
  /// Returns null when nothing was applied or moves are suppressed.
  LatLonPoint? get appliedTarget {
    if (suppressed) return null;
    if (_viewportApplied) return _savedViewport?.center;
    if (_liveApplied) return _liveFix;
    if (_lastKnownApplied) return _lastKnown;
    return null;
  }

  /// Whether [viewport] is worth saving as "where the user was looking".
  /// Rejects the untouched default fallback (middle of the USA, zoom 4).
  bool shouldSaveViewport(MapViewport viewport) {
    if (!viewport.isValid) return false;
    if (!showingRealPlace) return false;
    final isFallback =
        (viewport.center.lat - 39.8283).abs() < 0.01 &&
        (viewport.center.lon + 98.5795).abs() < 0.01 &&
        viewport.zoom <= 4.5;
    return !isFallback;
  }
}
