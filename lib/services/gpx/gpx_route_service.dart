import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

import '../../models/gpx_route.dart';
import '../hunting_spot_service.dart';

/// Persists imported GPX routes using Hive.
///
/// Routes are stored as JSON strings in their own `gpx_routes` box (no
/// TypeAdapters, so no typeIds), one key per route so a large track only
/// rewrites itself. The active route id lives under [_activeKey].
class GpxRouteService {
  static const boxName = 'gpx_routes';
  static const _routePrefix = 'route:';
  static const _activeKey = 'active_route_id';

  Future<Box<String>> _openBox() => Hive.openBox<String>(boxName);

  /// All saved routes, newest import first. Unreadable entries are skipped.
  Future<List<GpxRoute>> loadAll() async {
    final box = await _openBox();
    final routes = <GpxRoute>[];
    for (final key in box.keys) {
      if (key is! String || !key.startsWith(_routePrefix)) continue;
      final raw = box.get(key);
      if (raw == null) continue;
      try {
        routes.add(
          GpxRoute.fromJson((jsonDecode(raw) as Map).cast<String, dynamic>()),
        );
      } catch (e) {
        debugPrint('[GpxRouteService] Skipping unreadable route $key: $e');
      }
    }
    routes.sort((a, b) => b.importedAt.compareTo(a.importedAt));
    return routes;
  }

  /// Insert or replace a route (matched by id).
  Future<void> save(GpxRoute route) async {
    final box = await _openBox();
    await box.put('$_routePrefix${route.id}', jsonEncode(route.toJson()));
  }

  Future<void> delete(String id) =>
      HuntingSpotService.instance.synchronized(() async {
        final box = await _openBox();
        await box.delete('$_routePrefix$id');
        if (box.get(_activeKey) == id) await box.delete(_activeKey);
        await HuntingSpotService.instance.runSafely(
          () => HuntingSpotService.instance.pruneDeletedRoute(id),
        );
      });

  Future<String?> loadActiveId() async {
    final box = await _openBox();
    return box.get(_activeKey);
  }

  Future<void> saveActiveId(String? id) async {
    final box = await _openBox();
    if (id == null) {
      await box.delete(_activeKey);
    } else {
      await box.put(_activeKey, id);
    }
  }
}
