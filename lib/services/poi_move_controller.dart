import 'package:flutter/foundation.dart';

import '../ballistics/conversions.dart' show haversineMeters;
import '../models/poi.dart';

/// State for "Move waypoint" mode on the map: which pin is being moved, where
/// it started and where it is now. Has no Mapbox dependency; the map screen
/// feeds it taps and drags and draws the pin from [latitude] / [longitude].
class PoiMoveController extends ChangeNotifier {
  /// A move smaller than this (meters) counts as "not moved".
  static const double minMoveMeters = 0.5;

  Poi? _poi;
  double _lat = 0;
  double _lon = 0;

  /// True while a pin is being moved.
  bool get active => _poi != null;

  /// The pin as saved when move mode started (null when idle).
  Poi? get poi => _poi;

  /// Where the pin is now (its original spot until the user picks another).
  double get latitude => _lat;
  double get longitude => _lon;

  /// Name shown in the move banner.
  String get name => _poi?.displayName ?? '';

  /// How far the pin is from where it started, in meters.
  double get movedMeters {
    final p = _poi;
    if (p == null) return 0;
    return haversineMeters(p.latitude, p.longitude, _lat, _lon);
  }

  /// True once the pin sits somewhere other than where it started.
  bool get hasMoved => active && movedMeters >= minMoveMeters;

  /// Starts moving [poi] (replaces any move already in progress).
  void begin(Poi poi) {
    _poi = poi;
    _lat = poi.latitude;
    _lon = poi.longitude;
    notifyListeners();
  }

  /// Puts the pin at ([lat], [lon]) (a map tap or a drag). Ignored when idle.
  void moveTo(double lat, double lon) {
    if (!active) return;
    if (lat == _lat && lon == _lon) return;
    _lat = lat;
    _lon = lon;
    notifyListeners();
  }

  /// Puts the pin back at its starting spot (still in move mode).
  void reset() {
    final p = _poi;
    if (p == null) return;
    _lat = p.latitude;
    _lon = p.longitude;
    notifyListeners();
  }

  /// Leaves move mode without changing anything saved.
  void end() {
    if (_poi == null) return;
    _poi = null;
    notifyListeners();
  }
}
