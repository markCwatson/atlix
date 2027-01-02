import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../models/gpx_route.dart';
import 'gpx/route_math.dart';
import 'measure_math.dart';

/// Where the elevation numbers stand for the current route.
enum MeasureElevationStatus {
  /// Fewer than two points.
  none,

  /// Some lookups are still in flight.
  loading,

  /// Every point has an elevation.
  ready,

  /// At least one lookup failed (e.g. offline); distance still works.
  unavailable,
}

/// What the tapped points are for.
enum MeasureMode {
  /// Quick distance / bearing / elevation read-out.
  measure,

  /// Tap-to-plan Route Builder: edit, reverse, out & back, save as a route.
  plan,
}

/// Looks up ground elevation in meters, or null if it can't be found.
typedef ElevationLookup = Future<double?> Function(double lat, double lon);

/// State for the map measurement tool and the Plan Route builder: tapped
/// points plus their elevations, with undo, clear, point editing, reverse
/// and out & back. Has no Mapbox dependency.
class MeasureController extends ChangeNotifier {
  MeasureController({ElevationLookup? elevationLookup})
    : _lookup = elevationLookup;

  final ElevationLookup? _lookup;
  final List<_Entry> _entries = [];
  bool _active = false;
  bool _disposed = false;
  int _nextId = 0;
  MeasureMode _mode = MeasureMode.measure;
  String? _tripId;
  String? _tripName;
  String? _targetPoiId;
  String? _targetPoiName;
  int? _selected;
  bool _selectingPoint = false;

  bool get active => _active;
  MeasureMode get mode => _mode;
  bool get isPlanning => _active && _mode == MeasureMode.plan;

  /// Trip the planned route will be added to, if launched from a trip.
  String? get tripId => _tripId;
  String? get tripName => _tripName;

  /// Stand/waypoint this planned walk-in route leads to, if any.
  String? get targetPoiId => _targetPoiId;
  String? get targetPoiName => _targetPoiName;

  /// Index of the vertex picked for moving / deleting, or null.
  int? get selectedIndex => _selected;

  /// Whether Plan Route is waiting for the user to tap an existing vertex
  /// to select it (so normal taps can always place points arbitrarily close).
  bool get isSelectingPoint => _selectingPoint;

  List<MeasurePoint> get points =>
      List.unmodifiable(_entries.map((e) => e.point));

  /// Elevations in meters, null where unknown or still loading.
  List<double?> get elevations =>
      List.unmodifiable(_entries.map((e) => e.elevation));

  bool get canUndo => _entries.isNotEmpty;
  bool get canSave => _entries.length >= 2;

  double get totalMeters => MeasureMath.totalMeters(points);

  List<double> get segmentMeters => MeasureMath.segmentMeters(points);

  /// Length of the most recent segment, or null with fewer than two points.
  double? get lastSegmentMeters {
    final s = segmentMeters;
    return s.isEmpty ? null : s.last;
  }

  /// Bearing of the most recent segment, or null with fewer than two points.
  double? get lastBearingDegrees {
    if (_entries.length < 2) return null;
    return MeasureMath.bearingDegrees(
      _entries[_entries.length - 2].point,
      _entries.last.point,
    );
  }

  MeasureElevationStatus get elevationStatus {
    if (_entries.length < 2) return MeasureElevationStatus.none;
    if (_entries.any((e) => e.failed)) {
      return MeasureElevationStatus.unavailable;
    }
    if (_entries.any((e) => e.elevation == null)) {
      return MeasureElevationStatus.loading;
    }
    return MeasureElevationStatus.ready;
  }

  /// Gain/loss once every elevation is known, else null.
  ElevationChange? get elevationChange =>
      MeasureMath.elevationChange(elevations);

  /// The points as GPX points (elevation where known).
  List<GpxPoint> get gpxPoints => [
    for (final e in _entries)
      GpxPoint(
        lat: e.point.lat,
        lon: e.point.lon,
        elevationMeters: e.elevation,
      ),
  ];

  /// Distance / elevation profile of the current points (for the chart).
  RouteProfile get profile =>
      RouteProfile.fromSegments([gpxPoints], thresholdMeters: 0);

  /// Enters measurement (or Plan Route) mode with an empty route.
  void start({
    MeasureMode mode = MeasureMode.measure,
    String? tripId,
    String? tripName,
    String? targetPoiId,
    String? targetPoiName,
    Iterable<GpxPoint>? initialPoints,
  }) {
    _entries.clear();
    _active = true;
    _mode = mode;
    _tripId = tripId;
    _tripName = tripName;
    _targetPoiId = targetPoiId;
    _targetPoiName = targetPoiName;
    _selected = null;
    _selectingPoint = false;
    if (initialPoints != null) {
      _loadEntries(initialPoints);
    }
    _notify();
  }

  /// Replaces the current route points while staying in the active mode
  /// (used when auto-planning a walk-in route from the Route Builder).
  void replacePoints(Iterable<GpxPoint> points) {
    if (!_active) return;
    _entries.clear();
    _selected = null;
    _selectingPoint = false;
    _loadEntries(points);
    _notify();
  }

  void _loadEntries(Iterable<GpxPoint> points) {
    for (final p in points) {
      final entry = _Entry(_nextId++, MeasurePoint(p.lat, p.lon));
      if (p.elevationMeters != null) {
        entry.elevation = p.elevationMeters;
      }
      _entries.add(entry);
    }
    // Look up elevation for endpoints/key vertices when missing (throttled
    // to avoid flooding online lookups on dense walking polylines).
    final missing = [for (final e in _entries) if (e.elevation == null) e];
    if (missing.length <= 25) {
      for (final e in missing) {
        _fetchElevation(e);
      }
    } else {
      final step = (missing.length / 20).ceil();
      for (var i = 0; i < missing.length; i += step) {
        _fetchElevation(missing[i]);
      }
      if (missing.last.elevation == null) _fetchElevation(missing.last);
    }
  }

  /// Turns the current measurement into a route plan, keeping the points.
  void switchToPlan() {
    if (!_active || _mode == MeasureMode.plan) return;
    _mode = MeasureMode.plan;
    _notify();
  }

  /// Leaves measurement mode and drops the route.
  void stop() {
    _entries.clear();
    _active = false;
    _mode = MeasureMode.measure;
    _tripId = null;
    _tripName = null;
    _targetPoiId = null;
    _targetPoiName = null;
    _selected = null;
    _selectingPoint = false;
    _notify();
  }

  /// Adds a point (ignored when not active) and looks up its elevation.
  void addPoint(double lat, double lon) {
    if (!_active) return;
    final entry = _Entry(_nextId++, MeasurePoint(lat, lon));
    _entries.add(entry);
    _selected = null;
    _selectingPoint = false;
    _notify();
    _fetchElevation(entry);
  }

  /// Removes the last point.
  void undo() {
    if (_entries.isEmpty) return;
    _entries.removeLast();
    _selected = null;
    _selectingPoint = false;
    _notify();
  }

  /// Removes every point but stays in measurement mode.
  void clear() {
    if (_entries.isEmpty) return;
    _entries.clear();
    _selected = null;
    _selectingPoint = false;
    _notify();
  }

  /// Picks a vertex for moving / deleting (null deselects).
  void select(int? index) {
    final next = (index != null && index >= 0 && index < _entries.length)
        ? index
        : null;
    if (next == _selected && !_selectingPoint) return;
    _selected = next;
    _selectingPoint = false;
    _notify();
  }

  /// Enters or leaves "tap a point to select it" mode in Plan Route.
  void setSelectingPoint(bool value) {
    final next = value && _entries.isNotEmpty;
    if (next == _selectingPoint && (next || _selected == null)) return;
    _selectingPoint = next;
    if (next || !value) _selected = null;
    _notify();
  }

  /// Toggles "tap a point to select it" mode (or clears an active selection).
  void toggleSelectingPoint() {
    if (_selected != null || _selectingPoint) {
      setSelectingPoint(false);
    } else {
      setSelectingPoint(true);
    }
  }

  /// Handles a map tap while in Plan Route mode.
  ///
  /// - If a vertex is already selected, the tap moves it there.
  /// - If [isSelectingPoint] is active, a tap near a vertex selects it (a tap
  ///   away cancels selection mode without adding a point).
  /// - Otherwise, the tap ALWAYS adds a new point, even directly next to an
  ///   existing vertex.
  void handlePlanTap(
    double lat,
    double lon, {
    required double zoom,
    double selectTolerancePx = 28.0,
  }) {
    if (!isPlanning) return;
    final sel = _selected;
    if (sel != null) {
      movePoint(sel, lat, lon);
      return;
    }
    if (_selectingPoint) {
      final tol = metersPerPixel(lat, zoom) * selectTolerancePx;
      final hit = nearestPointIndex(lat, lon, maxMeters: tol);
      if (hit != null) {
        select(hit);
      } else {
        setSelectingPoint(false);
      }
      return;
    }
    addPoint(lat, lon);
  }

  /// Handles a map long-press while in Plan Route mode: selects the nearest
  /// vertex within [selectTolerancePx] logical pixels so the user can drag or
  /// tap-to-move it without blocking close point placement on normal taps.
  bool handlePlanLongPress(
    double lat,
    double lon, {
    required double zoom,
    double selectTolerancePx = 28.0,
  }) {
    if (!isPlanning) return false;
    final tol = metersPerPixel(lat, zoom) * selectTolerancePx;
    final hit = nearestPointIndex(lat, lon, maxMeters: tol);
    if (hit == null) return false;
    select(hit);
    return true;
  }

  /// Moves vertex [index] and re-looks-up its elevation.
  void movePoint(int index, double lat, double lon) {
    if (index < 0 || index >= _entries.length) return;
    final entry = _Entry(_nextId++, MeasurePoint(lat, lon));
    _entries[index] = entry;
    _selected = null;
    _selectingPoint = false;
    _notify();
    _fetchElevation(entry);
  }

  /// Deletes vertex [index].
  void removePoint(int index) {
    if (index < 0 || index >= _entries.length) return;
    _entries.removeAt(index);
    _selected = null;
    _selectingPoint = false;
    _notify();
  }

  /// Reverses the route direction (elevations travel with their points).
  void reverse() {
    if (_entries.length < 2) return;
    final reversed = _entries.reversed.toList();
    _entries
      ..clear()
      ..addAll(reversed);
    _selected = null;
    _selectingPoint = false;
    _notify();
  }

  /// Out & back: appends the route in reverse so it returns to the start.
  void outAndBack() {
    if (_entries.length < 2) return;
    final back = [for (final e in _entries.reversed.skip(1)) e.copy(_nextId++)];
    _entries.addAll(back);
    _selected = null;
    _selectingPoint = false;
    _notify();
    for (final e in back) {
      if (e.elevation == null && !e.failed) _fetchElevation(e);
    }
  }

  /// Index of the vertex closest to (lat, lon) within [maxMeters], or null.
  int? nearestPointIndex(double lat, double lon, {required double maxMeters}) {
    int? best;
    var bestD = double.infinity;
    final p = MeasurePoint(lat, lon);
    for (var i = 0; i < _entries.length; i++) {
      final d = MeasureMath.distanceMeters(p, _entries[i].point);
      if (d <= maxMeters && d < bestD) {
        bestD = d;
        best = i;
      }
    }
    return best;
  }

  /// The planned route as a [GpxRoute] (one segment), ready to save with
  /// the normal route storage.
  GpxRoute toGpxRoute({
    required String id,
    required String name,
    required DateTime now,
  }) {
    final trimmed = name.trim();
    return GpxRoute(
      id: id,
      name: trimmed.isEmpty
          ? defaultRouteName(now, tripName: _tripName)
          : trimmed,
      description: 'Planned in Atlix',
      segments: [gpxPoints],
      importedAt: now,
      targetPoiId: _targetPoiId,
      isWalkIn: _targetPoiId != null,
    );
  }

  /// "Elk camp route" for a trip, else "Route Dec 11".
  static String defaultRouteName(DateTime now, {String? tripName}) {
    if (tripName != null && tripName.trim().isNotEmpty) {
      return '${tripName.trim()} route';
    }
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec', //
    ];
    return 'Route ${months[now.month - 1]} ${now.day}';
  }

  /// Ground meters per logical screen pixel at [zoom] (Mapbox 512 px tiles),
  /// used to turn a finger-sized tap radius into meters.
  static double metersPerPixel(double lat, double zoom) =>
      78271.517 * math.cos(lat * math.pi / 180) / math.pow(2, zoom);

  Future<void> _fetchElevation(_Entry entry) async {
    final lookup = _lookup;
    if (lookup == null) {
      entry.failed = true;
      _notify();
      return;
    }
    double? value;
    try {
      value = await lookup(entry.point.lat, entry.point.lon);
    } catch (_) {
      value = null;
    }
    // Ignore results for points removed by undo/clear meanwhile.
    if (_disposed || !_entries.any((e) => e.id == entry.id)) return;
    if (value == null) {
      entry.failed = true;
    } else {
      entry.elevation = value;
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class _Entry {
  final int id;
  final MeasurePoint point;
  double? elevation;
  bool failed = false;

  _Entry(this.id, this.point);

  _Entry copy(int newId) => _Entry(newId, point)
    ..elevation = elevation
    ..failed = failed;
}
