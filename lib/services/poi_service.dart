import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

import '../models/poi.dart';
import 'saved_photo_store.dart';

/// Persists point-of-interest pins using Hive.
///
/// Waypoint photos live in [SavedPhotoStore.waypoints]; records keep only the
/// photo's file name and the full path is rebuilt from the current documents
/// directory on every load (iOS can move the app container on update).
/// Pins handed out by this service carry a ready-to-use absolute photoPath.
class PoiService {
  static const _boxName = 'poi_pins';
  static const _listKey = 'pins';

  /// Copy of the raw pin list taken once, before the waypoint-type migration.
  static const _legacyBackupKey = 'pins_pre_waypoint_types';

  final SavedPhotoStore _photos;

  PoiService({SavedPhotoStore? photos})
    : _photos = photos ?? SavedPhotoStore.waypoints;

  Future<Box<String>> _openBox() => Hive.openBox<String>(_boxName);

  /// Copy a photo into permanent storage (awaited and verified non-empty) and
  /// return its absolute path for the in-memory pin. Each photo gets a unique
  /// name, so replacing a photo never overwrites the old one before the pin
  /// has been updated.
  Future<String> savePhoto(String sourcePath, String poiId) async {
    final name = await _photos.importPhoto(
      sourcePath,
      '${poiId}_${DateTime.now().microsecondsSinceEpoch}',
    );
    return _photos.displayPath(name);
  }

  /// Delete every stored copy of a photo (store, legacy folder, old path).
  Future<void> deletePhoto(String? photoPath) async {
    if (photoPath == null) return;
    await _photos.delete(photoPath);
  }

  /// Point [poi] at a new photo (or none, when [sourcePath] is null), save it,
  /// and only then delete the previous photo. Returns the updated pin.
  Future<Poi> replacePhoto(Poi poi, String? sourcePath) async {
    final newPath = sourcePath == null
        ? null
        : await savePhoto(sourcePath, poi.id);
    final updated = newPath == null
        ? poi.copyWith(clearPhoto: true)
        : poi.copyWith(photoPath: newPath);
    await update(updated);
    final old = poi.photoPath;
    if (old != null &&
        SavedPhotoStore.fileName(old) !=
            SavedPhotoStore.fileName(newPath ?? '')) {
      await deletePhoto(old);
    }
    return updated;
  }

  /// File names of the photos saved pins reference. Throws if the pins can't
  /// be read, so callers never clean up on a guess.
  Future<Set<String>> referencedPhotoNames() async {
    final pois = await loadAll();
    return {
      for (final p in pois)
        if (p.photoPath != null) SavedPhotoStore.fileName(p.photoPath!),
    };
  }

  /// Load all saved POIs.
  Future<List<Poi>> loadAll() async {
    final box = await _openBox();
    final raw = box.get(_listKey);
    if (raw == null) return [];
    final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
    final stored = list.map(Poi.fromJson).toList();
    var changed = false;
    // One-time migration: pins saved before waypoint types get a typeId.
    // The untouched original list is kept under a backup key first.
    if (list.any(Poi.isLegacyJson)) {
      if (box.get(_legacyBackupKey) == null) {
        await box.put(_legacyBackupKey, raw);
      }
      changed = true;
    }
    // Bring photos into permanent storage (old absolute paths, the old pois/
    // folder, temp) and rebuild display paths from the current directory.
    final pois = <Poi>[];
    for (final p in stored) {
      final path = p.photoPath;
      if (path == null) {
        pois.add(p);
        continue;
      }
      final adopted = await _photos.adopt(path, p.id);
      if (adopted != null && adopted != path) changed = true;
      if (adopted == null) debugPrint('[PoiService] photo missing for ${p.id}');
      pois.add(
        p.copyWith(photoPath: await _photos.displayPath(adopted ?? path)),
      );
    }
    if (changed) await _saveAll(pois);
    return pois;
  }

  /// Save a new POI.
  Future<void> save(Poi poi) async {
    final all = await loadAll();
    all.insert(0, poi);
    await _saveAll(all);
  }

  /// Update an existing POI (matched by id).
  Future<void> update(Poi poi) async {
    final all = await loadAll();
    final idx = all.indexWhere((p) => p.id == poi.id);
    if (idx >= 0) {
      all[idx] = poi;
      await _saveAll(all);
    }
  }

  /// Move the pin [id] to ([latitude], [longitude]) and save it. Returns the
  /// moved pin, or null if it no longer exists. Only the position changes.
  Future<Poi?> moveTo(String id, double latitude, double longitude) async {
    final all = await loadAll();
    final idx = all.indexWhere((p) => p.id == id);
    if (idx < 0) return null;
    final moved = all[idx].movedTo(latitude, longitude);
    all[idx] = moved;
    await _saveAll(all);
    return moved;
  }

  /// Delete a POI by ID.
  Future<void> delete(String id) async {
    final all = await loadAll();
    final match = all.where((p) => p.id == id).firstOrNull;
    if (match != null) await deletePhoto(match.photoPath);
    all.removeWhere((p) => p.id == id);
    await _saveAll(all);
  }

  Future<void> _saveAll(List<Poi> pois) async {
    final box = await _openBox();
    final json = jsonEncode(
      pois
          .map(
            (p) => p.photoPath == null
                ? p.toJson()
                : p
                      .copyWith(
                        photoPath: SavedPhotoStore.fileName(p.photoPath!),
                      )
                      .toJson(),
          )
          .toList(),
    );
    await box.put(_listKey, json);
  }
}
