import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

import '../../models/camping_trip.dart';
import '../../models/campsite.dart';
import '../saved_photo_store.dart';
import 'camping_trip_weather_sync.dart';

/// A campsite paired with its straight-line distance in meters from a point.
class CampsiteWithDistance {
  final Campsite site;
  final double distanceMeters;

  const CampsiteWithDistance({
    required this.site,
    required this.distanceMeters,
  });
}

/// Computes Haversine distance in meters between two WGS84 coordinates.
double haversineDistanceMeters(
  double lat1,
  double lon1,
  double lat2,
  double lon2,
) {
  const earthRadiusM = 6371000.0;
  final dLat = _toRad(lat2 - lat1);
  final dLon = _toRad(lon2 - lon1);
  final a =
      math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(_toRad(lat1)) *
          math.cos(_toRad(lat2)) *
          math.sin(dLon / 2) *
          math.sin(dLon / 2);
  final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  return earthRadiusM * c;
}

double _toRad(double deg) => deg * math.pi / 180.0;

/// Sorts [sites] by ascending Haversine distance from ([fromLat], [fromLon]).
List<CampsiteWithDistance> sortCampsitesByDistance(
  Iterable<Campsite> sites, {
  required double fromLat,
  required double fromLon,
  bool excludeIndividualSites = true,
}) {
  final list = <CampsiteWithDistance>[];
  for (final s in sites) {
    if (excludeIndividualSites && s.type == CampsiteType.individualSite) {
      continue;
    }
    list.add(
      CampsiteWithDistance(
        site: s,
        distanceMeters: haversineDistanceMeters(fromLat, fromLon, s.lat, s.lon),
      ),
    );
  }
  list.sort((a, b) => a.distanceMeters.compareTo(b.distanceMeters));
  return list;
}

/// Hive-backed local storage for downloaded offline camping areas, private
/// My Camps pins, and multi-night Camping Trips.
class CampingStorageService {
  static const String areasBoxName = 'camping_offline_areas_v1';
  static const String areaSitesBoxName = 'camping_offline_sites_v1';
  static const String myCampsBoxName = 'camping_my_camps_v1';
  static const String tripsBoxName = 'camping_trips_v1';

  /// Cached Atlix VPS campsite tiles and manifest (build 48).
  static const String cacheBoxName = 'camping_cache_tiles_v1';

  static final CampingStorageService instance = CampingStorageService();

  final String _prefix;

  final SavedPhotoStore? _photoStore;

  CampingStorageService({String boxPrefix = '', SavedPhotoStore? tripPhotos})
    : _prefix = boxPrefix,
      _photoStore = tripPhotos;

  /// Where camping trip photos are kept, beside waypoint photos.
  SavedPhotoStore get tripPhotos => _photoStore ?? SavedPhotoStore.waypoints;

  /// Ticks whenever a trip is saved or deleted.
  static final Map<String, ValueNotifier<int>> _revisions = {};
  ValueNotifier<int> get tripsRevision =>
      _revisions[_prefix] ??= ValueNotifier<int>(0);

  void _tripsChanged() => tripsRevision.value++;

  Future<Box<String>> _open(String name) async {
    final full = '$_prefix$name';
    if (Hive.isBoxOpen(full)) return Hive.box<String>(full);
    return Hive.openBox<String>(full);
  }

  Future<void> saveOfflineArea(
    OfflineCampingArea area,
    List<Campsite> sites,
  ) async {
    final areasBox = await _open(areasBoxName);
    final sitesBox = await _open(areaSitesBoxName);
    final updatedArea = OfflineCampingArea(
      id: area.id,
      name: area.name,
      minLat: area.minLat,
      minLon: area.minLon,
      maxLat: area.maxLat,
      maxLon: area.maxLon,
      siteCount: sites.length,
      downloadedAt: area.downloadedAt,
    );
    await areasBox.put(area.id, jsonEncode(updatedArea.toJson()));
    await sitesBox.put(
      area.id,
      jsonEncode(sites.map((s) => s.toJson()).toList()),
    );
  }

  Future<List<OfflineCampingArea>> listOfflineAreas() async {
    final areasBox = await _open(areasBoxName);
    final out = <OfflineCampingArea>[];
    for (final raw in areasBox.values) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          out.add(OfflineCampingArea.fromJson(decoded));
        }
      } catch (_) {}
    }
    out.sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
    return out;
  }

  Future<void> deleteOfflineArea(String areaId) async {
    final areasBox = await _open(areasBoxName);
    final sitesBox = await _open(areaSitesBoxName);
    await areasBox.delete(areaId);
    await sitesBox.delete(areaId);
  }

  Future<List<Campsite>> loadAllOfflineSites() async {
    final sitesBox = await _open(areaSitesBoxName);
    final byId = <String, Campsite>{};
    for (final raw in sitesBox.values) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              final s = Campsite.fromJson(Map<String, dynamic>.from(item));
              byId[s.id] = s;
            }
          }
        }
      } catch (_) {}
    }
    return byId.values.toList();
  }

  Future<List<Campsite>> loadOfflineSitesInBounds({
    required double minLat,
    required double minLon,
    required double maxLat,
    required double maxLon,
  }) async {
    final all = await loadAllOfflineSites();
    return all
        .where(
          (s) =>
              s.lat >= minLat &&
              s.lat <= maxLat &&
              s.lon >= minLon &&
              s.lon <= maxLon,
        )
        .toList();
  }

  /// True once My Camps have been loaded in this session.
  bool get myCampsLoaded => Hive.isBoxOpen('$_prefix$myCampsBoxName');

  Future<List<Campsite>> loadMyCamps() async {
    final box = await _open(myCampsBoxName);
    final out = <Campsite>[];
    for (final raw in box.values) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          out.add(Campsite.fromJson(decoded));
        }
      } catch (_) {}
    }
    out.sort(
      (a, b) => (b.createdAt ?? DateTime(2000)).compareTo(
        a.createdAt ?? DateTime(2000),
      ),
    );
    return out;
  }

  Future<void> saveMyCamp(Campsite camp) async {
    final box = await _open(myCampsBoxName);
    await box.put(camp.id, jsonEncode(camp.toJson()));
  }

  Future<void> deleteMyCamp(String campId) async {
    final box = await _open(myCampsBoxName);
    await box.delete(campId);
  }

  Future<Set<String>> referencedPhotoNames() async {
    final camps = await loadMyCamps();
    final names = <String>{};
    for (final c in camps) {
      final p = c.photoPath;
      if (p != null && p.isNotEmpty) {
        names.add(SavedPhotoStore.fileName(p));
      }
    }
    // Read trips directly: an unreadable trip throws, so cleanup stops
    // rather than deleting photos it could not see.
    final trips = await _open(tripsBoxName);
    for (final raw in trips.values) {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) continue;
      for (final p in campingIdList(decoded['photoPaths'])) {
        names.add(SavedPhotoStore.fileName(p));
      }
    }
    return names;
  }

  Future<List<CampingTrip>> loadTrips() async {
    final box = await _open(tripsBoxName);
    final out = <CampingTrip>[];
    for (final raw in box.values) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          out.add(CampingTrip.fromJson(decoded));
        }
      } catch (_) {}
    }
    out.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return out;
  }

  /// The saved trip with [tripId], or null when it is gone or unreadable.
  Future<CampingTrip?> loadTrip(String tripId) async {
    for (final t in await loadTrips()) {
      if (t.id == tripId) return t;
    }
    return null;
  }

  /// Applies [change] to the latest saved copy and stores the result.
  Future<CampingTrip?> updateTrip(
    String tripId,
    CampingTrip Function(CampingTrip) change,
  ) async {
    final current = await loadTrip(tripId);
    if (current == null) return null;
    final next = change(current);
    await saveTrip(next);
    return next;
  }

  Future<void> saveTrip(CampingTrip trip) => _writeTrips(() async {
    final box = await _open(tripsBoxName);
    final toSave = _keepNewerStoredWeather(trip, _decodeTrip(box.get(trip.id)));
    await box.put(toSave.id, jsonEncode(toSave.toJson()));
    _tripsChanged();
    // New or changed trips get their forecast in the background.
    CampingTripWeatherSync.instance.onTripSaved(this, toSave);
  });

  /// Trip writes run one at a time, so a background forecast save and an
  /// edit can't read the same copy and overwrite each other.
  Future<void> _tripWrites = Future<void>.value();

  Future<T> _writeTrips<T>(Future<T> Function() write) {
    final result = _tripWrites.then((_) => write());
    _tripWrites = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  static CampingTrip? _decodeTrip(Object? raw) {
    if (raw is! String) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic>
          ? CampingTrip.fromJson(decoded)
          : null;
    } catch (_) {
      return null;
    }
  }

  /// Keeps saved night forecasts that were stored after [trip] was loaded,
  /// for nights whose camp and date still match, so a background forecast
  /// isn't lost when a caller saves an older copy.
  static CampingTrip _keepNewerStoredWeather(
    CampingTrip trip,
    CampingTrip? stored,
  ) {
    if (stored == null || stored.weatherByNight.isEmpty) return trip;
    final merged = <CampingNightWeather>[];
    var changed = false;
    for (var i = 0; i < trip.nights.length; i++) {
      final mine = trip.savedWeather(i);
      CampingNightWeather? theirs;
      final date = trip.nightDate(i);
      if (date != null) {
        final key = campingDateKey(date);
        for (final w in stored.weatherByNight) {
          if (w.matches(trip.nights[i], key)) theirs = w;
        }
      }
      CampingNightWeather? chosen = mine;
      if (theirs != null &&
          (mine == null || theirs.fetchedAt.isAfter(mine.fetchedAt))) {
        chosen = theirs;
      }
      if (!identical(chosen, mine)) changed = true;
      if (chosen != null) merged.add(chosen);
    }
    if (!changed) return trip;
    return trip.copyWith(weatherByNight: merged, updatedAt: trip.updatedAt);
  }

  /// Applies [change] to the latest saved copy of trip [tripId] and stores
  /// it, without starting another background forecast fetch.
  Future<CampingTrip?> updateTripWeather(
    String tripId,
    CampingTrip Function(CampingTrip latest) change,
  ) => _writeTrips(() async {
    final box = await _open(tripsBoxName);
    final current = _decodeTrip(box.get(tripId));
    if (current == null) return null;
    final next = change(current);
    if (next == current) return current;
    await box.put(next.id, jsonEncode(next.toJson()));
    _tripsChanged();
    return next;
  });

  /// Deletes a trip and its photos.
  Future<void> deleteTrip(String tripId) async {
    final box = await _open(tripsBoxName);
    final trip = await loadTrip(tripId);
    await box.delete(tripId);
    _tripsChanged();
    await deleteUnusedTripPhotos(trip?.photoPaths ?? const []);
  }

  /// Removes photo files that no saved camp or trip still uses.
  Future<void> deleteUnusedTripPhotos(Iterable<String> photos) async {
    if (photos.isEmpty) return;
    try {
      final used = await referencedPhotoNames();
      for (final p in photos) {
        final name = SavedPhotoStore.fileName(p);
        if (!used.contains(name)) await tripPhotos.delete(name);
      }
    } catch (e) {
      debugPrint('[Camping] photo cleanup skipped: $e');
    }
  }

  /// The trip that is underway, or null.
  Future<CampingTrip?> activeTrip() async {
    for (final t in await loadTrips()) {
      if (t.isActive) return t;
    }
    return null;
  }

  // ---------------------------------------------------------------------
  // Atlix VPS campsite cache (manifest + tiles), stored as JSON strings.
  // ---------------------------------------------------------------------

  Future<String?> readCacheEntry(String key) async {
    final box = await _open(cacheBoxName);
    return box.get(key);
  }

  Future<void> writeCacheEntry(String key, String value) async {
    final box = await _open(cacheBoxName);
    await box.put(key, value);
  }

  Future<void> deleteCacheEntries(Iterable<String> keys) async {
    final box = await _open(cacheBoxName);
    await box.deleteAll(keys);
  }

  Future<List<String>> cacheEntryKeys() async {
    final box = await _open(cacheBoxName);
    return box.keys.map((k) => k.toString()).toList();
  }
}
