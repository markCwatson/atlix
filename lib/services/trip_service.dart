import 'dart:convert';

import 'package:hive/hive.dart';
import 'package:uuid/uuid.dart';

import '../models/trip.dart';

/// Persists trips as one JSON list in a `Box<String>`, like the other
/// services (no TypeAdapters, so no Hive typeIds are used).
class TripService {
  static const defaultBoxName = 'trips';
  static const _listKey = 'trips';
  static const _uuid = Uuid();

  final String _boxName;

  TripService({String boxName = defaultBoxName}) : _boxName = boxName;

  Future<Box<String>> _openBox() => Hive.openBox<String>(_boxName);

  String newId() => _uuid.v4();

  /// All trips, newest start date first.
  Future<List<Trip>> loadAll() async {
    final trips = await _loadAll();
    final indexed = trips.asMap().entries.toList()
      ..sort((a, b) {
        final c = b.value.startDate.compareTo(a.value.startDate);
        return c != 0 ? c : a.key.compareTo(b.key);
      });
    return [for (final e in indexed) e.value];
  }

  Future<Trip?> load(String id) async {
    for (final t in await _loadAll()) {
      if (t.id == id) return t;
    }
    return null;
  }

  /// Creates and saves a trip, optionally seeded from a packing template.
  Future<Trip> create({
    required String name,
    required DateTime startDate,
    DateTime? endDate,
    String notes = '',
    PackingTemplate? template,
  }) async {
    var trip = Trip(
      id: newId(),
      name: name.trim().isEmpty ? 'Untitled trip' : name.trim(),
      startDate: startDate,
      endDate: endDate,
      notes: notes.trim(),
    );
    if (template != null) trip = trip.withTemplate(template, newId);
    await save(trip);
    return trip;
  }

  /// Inserts or replaces (matched by id).
  Future<void> save(Trip trip) async {
    final all = await _loadAll();
    final idx = all.indexWhere((t) => t.id == trip.id);
    if (idx >= 0) {
      all[idx] = trip;
    } else {
      all.insert(0, trip);
    }
    await _saveAll(all);
  }

  Future<void> delete(String id) async {
    final all = await _loadAll();
    all.removeWhere((t) => t.id == id);
    await _saveAll(all);
  }

  /// Loads the trip, applies [change], saves and returns it (null if gone).
  Future<Trip?> update(String id, Trip Function(Trip trip) change) async {
    final trip = await load(id);
    if (trip == null) return null;
    final updated = change(trip);
    if (updated != trip) await save(updated);
    return updated;
  }

  Future<Trip?> attachHike(String tripId, String hikeId) =>
      update(tripId, (t) => t.withHike(hikeId));
  Future<Trip?> detachHike(String tripId, String hikeId) =>
      update(tripId, (t) => t.withoutHike(hikeId));
  Future<Trip?> attachWaypoint(String tripId, String poiId) =>
      update(tripId, (t) => t.withWaypoint(poiId));
  Future<Trip?> detachWaypoint(String tripId, String poiId) =>
      update(tripId, (t) => t.withoutWaypoint(poiId));
  Future<Trip?> attachRoute(String tripId, String routeId) =>
      update(tripId, (t) => t.withRoute(routeId));
  Future<Trip?> detachRoute(String tripId, String routeId) =>
      update(tripId, (t) => t.withoutRoute(routeId));

  /// Ids of the trips that include waypoint [poiId].
  Future<Set<String>> tripsForWaypoint(String poiId) async => {
    for (final t in await _loadAll())
      if (t.waypointIds.contains(poiId)) t.id,
  };

  /// Makes waypoint [poiId] belong to exactly [tripIds]: attaches it to
  /// those trips and detaches it from every other trip.
  Future<void> setWaypointTrips(String poiId, Set<String> tripIds) async {
    final all = await _loadAll();
    var changed = false;
    for (var i = 0; i < all.length; i++) {
      final t = all[i];
      final next = tripIds.contains(t.id)
          ? t.withWaypoint(poiId)
          : t.withoutWaypoint(poiId);
      if (next != t) {
        all[i] = next;
        changed = true;
      }
    }
    if (changed) await _saveAll(all);
  }

  Future<Trip?> attachRegion(String tripId, String name) =>
      update(tripId, (t) => t.withRegion(name));
  Future<Trip?> detachRegion(String tripId, String name) =>
      update(tripId, (t) => t.withoutRegion(name));

  Future<Trip?> addItem(String tripId, String name, {String? category}) =>
      update(tripId, (t) => t.withItem(name, newId(), category: category));
  Future<Trip?> toggleItem(String tripId, String itemId) =>
      update(tripId, (t) => t.withItemToggled(itemId));
  Future<Trip?> removeItem(String tripId, String itemId) =>
      update(tripId, (t) => t.withoutItem(itemId));
  Future<Trip?> applyTemplate(String tripId, PackingTemplate template) =>
      update(tripId, (t) => t.withTemplate(template, newId));

  Future<List<Trip>> _loadAll() async {
    final box = await _openBox();
    final raw = box.get(_listKey);
    if (raw == null) return [];
    final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
    return list.map(Trip.fromJson).toList();
  }

  Future<void> _saveAll(List<Trip> trips) async {
    final box = await _openBox();
    await box.put(_listKey, jsonEncode(trips.map((t) => t.toJson()).toList()));
  }
}
