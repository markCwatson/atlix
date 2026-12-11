import 'package:flutter/foundation.dart';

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

/// Looks up ground elevation in meters, or null if it can't be found.
typedef ElevationLookup = Future<double?> Function(double lat, double lon);

/// State for the map measurement tool: tapped points plus their
/// elevations, with undo and clear. Has no Mapbox dependency.
class MeasureController extends ChangeNotifier {
  MeasureController({ElevationLookup? elevationLookup})
    : _lookup = elevationLookup;

  final ElevationLookup? _lookup;
  final List<_Entry> _entries = [];
  bool _active = false;
  bool _disposed = false;
  int _nextId = 0;

  bool get active => _active;

  List<MeasurePoint> get points =>
      List.unmodifiable(_entries.map((e) => e.point));

  /// Elevations in meters, null where unknown or still loading.
  List<double?> get elevations =>
      List.unmodifiable(_entries.map((e) => e.elevation));

  bool get canUndo => _entries.isNotEmpty;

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

  /// Enters measurement mode with an empty route.
  void start() {
    _entries.clear();
    _active = true;
    _notify();
  }

  /// Leaves measurement mode and drops the route.
  void stop() {
    _entries.clear();
    _active = false;
    _notify();
  }

  /// Adds a point (ignored when not active) and looks up its elevation.
  void addPoint(double lat, double lon) {
    if (!_active) return;
    final entry = _Entry(_nextId++, MeasurePoint(lat, lon));
    _entries.add(entry);
    _notify();
    _fetchElevation(entry);
  }

  /// Removes the last point.
  void undo() {
    if (_entries.isEmpty) return;
    _entries.removeLast();
    _notify();
  }

  /// Removes every point but stays in measurement mode.
  void clear() {
    if (_entries.isEmpty) return;
    _entries.clear();
    _notify();
  }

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
}
