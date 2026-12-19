import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

import 'startup_camera_controller.dart';

/// A persisted location with the time it was recorded.
class SavedLocation {
  final LatLonPoint point;
  final DateTime? recordedAt;
  const SavedLocation(this.point, [this.recordedAt]);
}

/// Remembers the user's last known location and the last map viewport in the
/// shared Hive `settings` box so a cold launch can open the map where the
/// user left it (or near them) before GPS locks.
class LastLocationStore {
  static const boxName = 'settings';
  static const key = 'last_known_location';
  static const viewportKey = 'last_map_viewport';

  const LastLocationStore();

  Future<Box?> _box() async {
    try {
      return await Hive.openBox(boxName);
    } catch (e) {
      debugPrint('[LastLocation] open failed: $e');
      return null;
    }
  }

  Future<SavedLocation?> load() async {
    try {
      final box = await _box();
      final raw = box?.get(key);
      if (raw is! String) return null;
      final json = jsonDecode(raw);
      if (json is! Map) return null;
      final lat = (json['lat'] as num?)?.toDouble();
      final lon = (json['lon'] as num?)?.toDouble();
      if (lat == null || lon == null) return null;
      final point = LatLonPoint(lat, lon);
      if (!point.isValid) return null;
      final ms = json['at'];
      return SavedLocation(
        point,
        ms is int ? DateTime.fromMillisecondsSinceEpoch(ms) : null,
      );
    } catch (e) {
      debugPrint('[LastLocation] load failed: $e');
      return null;
    }
  }

  Future<void> save(LatLonPoint point, {DateTime? recordedAt}) async {
    if (!point.isValid) return;
    try {
      final box = await _box();
      await box?.put(
        key,
        jsonEncode({
          'lat': point.lat,
          'lon': point.lon,
          'at': (recordedAt ?? DateTime.now()).millisecondsSinceEpoch,
        }),
      );
    } catch (e) {
      debugPrint('[LastLocation] save failed: $e');
    }
  }

  /// Loads the last map viewport (centre + zoom), or null if none/invalid.
  Future<MapViewport?> loadViewport() async {
    try {
      final box = await _box();
      final raw = box?.get(viewportKey);
      if (raw is! String) return null;
      final json = jsonDecode(raw);
      if (json is! Map) return null;
      final lat = (json['lat'] as num?)?.toDouble();
      final lon = (json['lon'] as num?)?.toDouble();
      final zoom = (json['zoom'] as num?)?.toDouble();
      if (lat == null || lon == null || zoom == null) return null;
      final viewport = MapViewport(LatLonPoint(lat, lon), zoom);
      return viewport.isValid ? viewport : null;
    } catch (e) {
      debugPrint('[LastLocation] viewport load failed: $e');
      return null;
    }
  }

  Future<void> saveViewport(MapViewport viewport) async {
    if (!viewport.isValid) return;
    try {
      final box = await _box();
      await box?.put(
        viewportKey,
        jsonEncode({
          'lat': viewport.center.lat,
          'lon': viewport.center.lon,
          'zoom': viewport.zoom,
        }),
      );
    } catch (e) {
      debugPrint('[LastLocation] viewport save failed: $e');
    }
  }
}

/// Picks the best "last known" location for startup: the newer of the
/// persisted location and the OS cached position.
SavedLocation? newestSavedLocation(SavedLocation? a, SavedLocation? b) {
  if (a == null) return b;
  if (b == null) return a;
  final at = a.recordedAt;
  final bt = b.recordedAt;
  if (at == null) return b;
  if (bt == null) return a;
  return bt.isAfter(at) ? b : a;
}
