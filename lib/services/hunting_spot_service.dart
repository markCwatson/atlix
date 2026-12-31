import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

import '../models/gpx_route.dart';
import '../models/hunting_spot.dart';
import '../models/poi.dart';
import 'gpx/gpx_route_service.dart';
import 'poi_service.dart';
import 'stand_wind_service.dart';

class _SpotLock {
  final String prefix;
  final _SpotLock? parent;
  bool active = true;
  _SpotLock(this.prefix, this.parent);
}

/// Hive-backed persistence and migration service for [HuntingSpot] records.
class HuntingSpotService {
  static const String boxName = 'hunting_spots_v1';

  static final HuntingSpotService instance = HuntingSpotService();

  final String _prefix;

  HuntingSpotService({String boxPrefix = ''}) : _prefix = boxPrefix;

  static final Map<String, ValueNotifier<int>> _revisions = {};

  /// Ticks whenever a hunting spot is saved, updated, migrated, or deleted.
  ValueNotifier<int> get revision =>
      _revisions[_prefix] ??= ValueNotifier<int>(0);

  void _notify() => revision.value++;

  static final Object _lockKey = Object();
  static final Map<String, Completer<void>> _queues = {};

  /// Serializes read-modify-write operations, including nested calls.
  Future<T> synchronized<T>(Future<T> Function() action) async {
    var held = Zone.current[_lockKey] as _SpotLock?;
    while (held != null) {
      if (held.active && held.prefix == _prefix) return action();
      held = held.parent;
    }
    final previous = _queues[_prefix];
    final mine = Completer<void>();
    _queues[_prefix] = mine;
    if (previous != null) await previous.future;
    final lock = _SpotLock(_prefix, Zone.current[_lockKey] as _SpotLock?);
    try {
      return await runZoned(action, zoneValues: {_lockKey: lock});
    } finally {
      lock.active = false;
      if (identical(_queues[_prefix], mine)) _queues.remove(_prefix);
      mine.complete();
    }
  }

  /// Never reuse a key held by another spot, including unreadable records.
  static String _freeId(Box<String> box, String standPoiId) {
    final preferred = HuntingSpot.migratedIdFor(standPoiId);
    if (preferred.length <= 255 && !box.containsKey(preferred)) {
      return preferred;
    }
    final stem = preferred.length > 240
        ? preferred.substring(0, 240)
        : preferred;
    var n = 1;
    while (box.containsKey('${stem}_$n')) {
      n++;
    }
    return '${stem}_$n';
  }

  /// Prefers walk-in routes, then the newest route, with a stable id tie-break.
  static Map<String, String> _routesByStand(Iterable<GpxRoute> routes) {
    final sorted = routes.toList()
      ..sort((a, b) {
        if (a.isWalkIn != b.isWalkIn) return a.isWalkIn ? -1 : 1;
        final time = b.importedAt.compareTo(a.importedAt);
        return time != 0 ? time : a.id.compareTo(b.id);
      });
    final result = <String, String>{};
    for (final r in sorted) {
      final target = r.targetPoiId;
      if (target != null && target.isNotEmpty) {
        result.putIfAbsent(target, () => r.id);
      }
    }
    return result;
  }

  Future<Box<String>> _open() async {
    final full = '$_prefix$boxName';
    if (Hive.isBoxOpen(full)) return Hive.box<String>(full);
    return Hive.openBox<String>(full);
  }

  /// Loads all saved hunting spots, newest-updated first.
  Future<List<HuntingSpot>> loadAll() async {
    final box = await _open();
    final spots = <HuntingSpot>[];
    for (final raw in box.values) {
      try {
        spots.add(
          HuntingSpot.fromJson(
            (jsonDecode(raw) as Map).cast<String, dynamic>(),
          ),
        );
      } catch (e) {
        debugPrint('[HuntingSpot] skipped corrupt record: $e');
      }
    }
    spots.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return spots;
  }

  Future<HuntingSpot?> getById(String id) async {
    final box = await _open();
    final raw = box.get(id);
    if (raw == null) return null;
    try {
      return HuntingSpot.fromJson(
        (jsonDecode(raw) as Map).cast<String, dynamic>(),
      );
    } catch (_) {
      return null;
    }
  }

  Future<HuntingSpot?> getByStandPoiId(String standPoiId) async {
    final all = await loadAll();
    for (final s in all) {
      if (s.standPoiId == standPoiId) return s;
    }
    return null;
  }

  Future<void> save(HuntingSpot spot) => synchronized(() async {
    final box = await _open();
    for (final other in await loadAll()) {
      if (other.id != spot.id && other.standPoiId == spot.standPoiId) {
        throw StateError(
          'A hunting spot already exists for stand ${spot.standPoiId}.',
        );
      }
    }
    final raw = box.get(spot.id);
    if (raw != null) {
      HuntingSpot? previous;
      try {
        previous = HuntingSpot.fromJson(
          (jsonDecode(raw) as Map).cast<String, dynamic>(),
        );
      } catch (_) {}
      if (previous == null || previous.standPoiId != spot.standPoiId) {
        throw StateError('Hunting spot id ${spot.id} is already in use.');
      }
    }
    await box.put(spot.id, jsonEncode(spot.toJson()));
    _notify();
  });

  Future<void> delete(String id) => synchronized(() async {
    final box = await _open();
    if (!box.containsKey(id)) return;
    await box.delete(id);
    _notify();
  });

  Future<void> deleteByStandPoiId(String standPoiId) => synchronized(() async {
    final existing = await loadAll();
    final box = await _open();
    var changed = false;
    for (final s in existing) {
      if (s.standPoiId == standPoiId) {
        await box.delete(s.id);
        changed = true;
      }
    }
    if (changed) _notify();
  });

  /// Ensures a [HuntingSpot] exists for [stand] (if it is a stand/blind POI).
  /// Returns the existing or newly created spot, or null for non-stand POIs.
  Future<HuntingSpot?> ensureSpotForStand(
    Poi stand, {
    String? walkInRouteId,
    DateTime? now,
  }) => synchronized(() async {
    if (!StandWindService.isStand(stand)) return null;
    final existing = await getByStandPoiId(stand.id);
    if (existing != null) {
      if (walkInRouteId != null &&
          existing.walkInRouteId == null &&
          !existing.walkInRouteDetached) {
        final updated = existing.copyWith(
          walkInRouteId: walkInRouteId,
          updatedAt: now ?? DateTime.now(),
        );
        await save(updated);
        return updated;
      }
      return existing;
    }
    final ts = now ?? stand.timestamp;
    final box = await _open();
    final spot = HuntingSpot(
      id: _freeId(box, stand.id),
      standPoiId: stand.id,
      walkInRouteId: walkInRouteId,
      createdAt: ts,
      updatedAt: ts,
    );
    await save(spot);
    return spot;
  });

  /// Idempotent migration: creates a [HuntingSpot] for every existing stand
  /// [Poi] that does not already have one, automatically attaching any saved
  /// walk-in [GpxRoute] whose [GpxRoute.targetPoiId] points to that stand.
  ///
  /// Also attaches a missing [walkInRouteId] on an existing spot if a route
  /// targeting its stand exists. Returns the number of newly created spots.
  Future<int> migrateExistingStands({
    required List<Poi> pois,
    List<GpxRoute> routes = const [],
  }) => synchronized(() async {
    final existing = await loadAll();
    // loadAll is newest first, matching getByStandPoiId.
    final byStand = <String, HuntingSpot>{};
    for (final s in existing) {
      byStand.putIfAbsent(s.standPoiId, () => s);
    }
    final routeByStand = _routesByStand(routes);

    final box = await _open();
    var created = 0;
    var changed = false;

    for (final poi in pois) {
      if (!StandWindService.isStand(poi)) continue;
      final current = byStand[poi.id];
      final matchingRouteId = routeByStand[poi.id];
      if (current == null) {
        final spot = HuntingSpot(
          id: _freeId(box, poi.id),
          standPoiId: poi.id,
          walkInRouteId: matchingRouteId,
          createdAt: poi.timestamp,
          updatedAt: poi.timestamp,
        );
        await box.put(spot.id, jsonEncode(spot.toJson()));
        byStand[poi.id] = spot;
        created++;
        changed = true;
      } else if (current.walkInRouteId == null &&
          !current.walkInRouteDetached &&
          matchingRouteId != null) {
        final updated = current.copyWith(walkInRouteId: matchingRouteId);
        await box.put(updated.id, jsonEncode(updated.toJson()));
        byStand[poi.id] = updated;
        changed = true;
      }
    }

    if (changed) _notify();
    return created;
  });

  /// Migrates from persisted waypoints and routes, independent of map state.
  /// Missing assets never cause automatic deletion: a spot whose stand is
  /// missing stays stored and becomes visible again if that stand returns.
  Future<int> syncFromStorage() => synchronized(() async {
    final pois = await PoiService().loadAll();
    final routes = await GpxRouteService().loadAll();
    return migrateExistingStands(pois: pois, routes: routes);
  });

  /// Spots to show on the map or in lists: those whose stand currently exists
  /// and is still a hunting stand. Orphaned spots remain stored and hidden.
  Future<List<HuntingSpot>> loadVisible({List<Poi>? pois}) async {
    final current = pois ?? await PoiService().loadAll();
    final stands = {
      for (final p in current)
        if (StandWindService.isStand(p)) p.id,
    };
    return [
      for (final s in await loadAll())
        if (stands.contains(s.standPoiId)) s,
    ];
  }

  /// Runs a map update without letting a hunting-spot storage error stop the
  /// waypoint itself from appearing, refreshing or disappearing.
  Future<void> runSafely(Future<Object?> Function() action) async {
    try {
      await action();
    } catch (e) {
      debugPrint('[HuntingSpot] storage update failed: $e');
    }
  }

  /// Prepares a stand for sharing, including its saved walk-in route.
  Future<HuntingSpot?> prepareForSharing(Poi stand) => synchronized(() async {
    if (!StandWindService.isStand(stand)) return null;
    final current = await PoiService().loadAll();
    final saved = current.where((p) => p.id == stand.id).firstOrNull;
    if (saved == null || !StandWindService.isStand(saved)) return null;
    final routes = await GpxRouteService().loadAll();
    await migrateExistingStands(pois: [saved], routes: routes);
    return getByStandPoiId(stand.id);
  });

  /// Sets or clears the parking POI on [spotId].
  Future<HuntingSpot?> setParkingPoi(
    String spotId,
    String? parkingPoiId, {
    DateTime? now,
  }) => synchronized(() async {
    final spot = await getById(spotId);
    if (spot == null) return null;
    final updated = spot.copyWith(
      parkingPoiId: parkingPoiId,
      clearParkingPoiId: parkingPoiId == null,
      updatedAt: now ?? DateTime.now(),
    );
    await save(updated);
    return updated;
  });

  /// Sets or clears the walk-in route on [spotId].
  Future<HuntingSpot?> setWalkInRoute(
    String spotId,
    String? walkInRouteId, {
    DateTime? now,
  }) => synchronized(() async {
    final spot = await getById(spotId);
    if (spot == null) return null;
    final updated = spot.copyWith(
      walkInRouteId: walkInRouteId,
      clearWalkInRouteId: walkInRouteId == null,
      walkInRouteDetached: walkInRouteId == null,
      updatedAt: now ?? DateTime.now(),
    );
    await save(updated);
    return updated;
  });

  /// Links [poiId] to [spotId] (no-op if it is the stand itself or already linked).
  Future<HuntingSpot?> linkPoi(String spotId, String poiId, {DateTime? now}) =>
      synchronized(() async {
        final spot = await getById(spotId);
        if (spot == null) return null;
        if (poiId == spot.standPoiId || spot.linkedPoiIds.contains(poiId)) {
          return spot;
        }
        final updated = spot.copyWith(
          linkedPoiIds: [...spot.linkedPoiIds, poiId],
          updatedAt: now ?? DateTime.now(),
        );
        await save(updated);
        return updated;
      });

  /// Unlinks [poiId] from [spotId].
  Future<HuntingSpot?> unlinkPoi(
    String spotId,
    String poiId, {
    DateTime? now,
  }) => synchronized(() async {
    final spot = await getById(spotId);
    if (spot == null) return null;
    if (!spot.linkedPoiIds.contains(poiId)) return spot;
    final updated = spot.copyWith(
      linkedPoiIds: [
        for (final id in spot.linkedPoiIds)
          if (id != poiId) id,
      ],
      updatedAt: now ?? DateTime.now(),
    );
    await save(updated);
    return updated;
  });

  /// Adds (or replaces by id) a distance measurement on [spotId].
  Future<HuntingSpot?> addMeasurement(
    String spotId,
    SpotMeasurement measurement, {
    DateTime? now,
  }) => synchronized(() async {
    final spot = await getById(spotId);
    if (spot == null) return null;
    final next = [
      for (final m in spot.measurements)
        if (m.id != measurement.id) m,
      measurement,
    ];
    final updated = spot.copyWith(
      measurements: next,
      updatedAt: now ?? DateTime.now(),
    );
    await save(updated);
    return updated;
  });

  /// Removes a distance measurement by [measurementId] from [spotId].
  Future<HuntingSpot?> removeMeasurement(
    String spotId,
    String measurementId, {
    DateTime? now,
  }) => synchronized(() async {
    final spot = await getById(spotId);
    if (spot == null) return null;
    final next = [
      for (final m in spot.measurements)
        if (m.id != measurementId) m,
    ];
    if (next.length == spot.measurements.length) return spot;
    final updated = spot.copyWith(
      measurements: next,
      updatedAt: now ?? DateTime.now(),
    );
    await save(updated);
    return updated;
  });

  /// Adds (or replaces by id) a ballistics solution on [spotId].
  Future<HuntingSpot?> addBallisticSolution(
    String spotId,
    SpotBallisticSolution solution, {
    DateTime? now,
  }) => synchronized(() async {
    final spot = await getById(spotId);
    if (spot == null) return null;
    final next = [
      for (final s in spot.ballisticSolutions)
        if (s.id != solution.id) s,
      solution,
    ];
    final updated = spot.copyWith(
      ballisticSolutions: next,
      updatedAt: now ?? DateTime.now(),
    );
    await save(updated);
    return updated;
  });

  /// Removes a ballistics solution by [solutionId] from [spotId].
  Future<HuntingSpot?> removeBallisticSolution(
    String spotId,
    String solutionId, {
    DateTime? now,
  }) => synchronized(() async {
    final spot = await getById(spotId);
    if (spot == null) return null;
    final next = [
      for (final s in spot.ballisticSolutions)
        if (s.id != solutionId) s,
    ];
    if (next.length == spot.ballisticSolutions.length) return spot;
    final updated = spot.copyWith(
      ballisticSolutions: next,
      updatedAt: now ?? DateTime.now(),
    );
    await save(updated);
    return updated;
  });

  /// Updates visibility flags on [spotId].
  Future<HuntingSpot?> updateVisibility(
    String spotId,
    HuntingSpotVisibility visibility, {
    DateTime? now,
  }) => synchronized(() async {
    final spot = await getById(spotId);
    if (spot == null) return null;
    if (spot.visibility == visibility) return spot;
    final updated = spot.copyWith(
      visibility: visibility,
      updatedAt: now ?? DateTime.now(),
    );
    await save(updated);
    return updated;
  });

  /// Cleans up references after a [Poi] is deleted:
  /// - deletes any spot whose [HuntingSpot.standPoiId] is [poiId]
  /// - clears [HuntingSpot.parkingPoiId] if it was [poiId]
  /// - removes [poiId] from [HuntingSpot.linkedPoiIds]
  Future<void> pruneDeletedPoi(String poiId, {DateTime? now}) =>
      synchronized(() async {
        final all = await loadAll();
        final box = await _open();
        var changed = false;
        for (final s in all) {
          if (s.standPoiId == poiId) {
            await box.delete(s.id);
            changed = true;
            continue;
          }
          final clearParking = s.parkingPoiId == poiId;
          final hadLink = s.linkedPoiIds.contains(poiId);
          if (clearParking || hadLink) {
            final updated = s.copyWith(
              clearParkingPoiId: clearParking,
              linkedPoiIds: hadLink
                  ? [
                      for (final id in s.linkedPoiIds)
                        if (id != poiId) id,
                    ]
                  : null,
              updatedAt: now ?? DateTime.now(),
            );
            await box.put(updated.id, jsonEncode(updated.toJson()));
            changed = true;
          }
        }
        if (changed) _notify();
      });

  /// Clears [HuntingSpot.walkInRouteId] on any spot referencing a deleted route.
  Future<void> pruneDeletedRoute(String routeId, {DateTime? now}) =>
      synchronized(() async {
        final all = await loadAll();
        final box = await _open();
        var changed = false;
        for (final s in all) {
          if (s.walkInRouteId == routeId) {
            final updated = s.copyWith(
              clearWalkInRouteId: true,
              updatedAt: now ?? DateTime.now(),
            );
            await box.put(updated.id, jsonEncode(updated.toJson()));
            changed = true;
          }
        }
        if (changed) _notify();
      });
}
