import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

import '../models/poi.dart';
import 'hunting_spot_service.dart';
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

  /// Delete every stored copy of each photo in [paths].
  Future<void> deletePhotos(Iterable<String> paths) async {
    for (final p in paths) {
      await deletePhoto(p);
    }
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
        ? poi.copyWith(photoPaths: poi.photoPaths.skip(1).toList())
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

  /// Sets [poi]'s photos to [keep] (photos it already has, in order) followed
  /// by copies of [newSources] (temporary files from the camera or library),
  /// saves the pin, and only then deletes stored photos that were dropped.
  /// Returns the updated pin.
  Future<Poi> updatePhotos(
    Poi poi, {
    required List<String> keep,
    List<String> newSources = const [],
  }) async {
    final added = <String>[];
    for (final src in newSources) {
      added.add(await savePhoto(src, poi.id));
    }
    final updated = poi.copyWith(photoPaths: [...keep, ...added]);
    await update(updated);
    final kept = {
      for (final p in updated.photoPaths) SavedPhotoStore.fileName(p),
    };
    await deletePhotos(
      poi.photoPaths.where((p) => !kept.contains(SavedPhotoStore.fileName(p))),
    );
    return updated;
  }

  /// Adds copies of [sources] after [poi]'s existing photos.
  Future<Poi> addPhotos(Poi poi, List<String> sources) =>
      updatePhotos(poi, keep: poi.photoPaths, newSources: sources);

  /// Removes one photo from [poi] and deletes its stored copy.
  Future<Poi> removePhoto(Poi poi, String photoPath) => updatePhotos(
    poi,
    keep: [
      for (final p in poi.photoPaths)
        if (SavedPhotoStore.fileName(p) != SavedPhotoStore.fileName(photoPath))
          p,
    ],
  );

  /// File names of the photos saved pins reference. Throws if the pins can't
  /// be read, so callers never clean up on a guess.
  Future<Set<String>> referencedPhotoNames() async {
    final pois = await loadAll();
    return {
      for (final p in pois)
        for (final path in p.photoPaths) SavedPhotoStore.fileName(path),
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
      if (p.photoPaths.isEmpty) {
        pois.add(p);
        continue;
      }
      final paths = <String>[];
      for (final path in p.photoPaths) {
        final adopted = await _photos.adopt(path, p.id);
        if (adopted != null && adopted != path) changed = true;
        if (adopted == null) {
          debugPrint('[PoiService] photo missing for ${p.id}');
        }
        paths.add(await _photos.displayPath(adopted ?? path));
      }
      pois.add(p.copyWith(photoPaths: paths));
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
  Future<void> delete(String id) =>
      HuntingSpotService.instance.synchronized(() async {
        final all = await loadAll();
        final match = all.where((p) => p.id == id).firstOrNull;
        if (match != null) await deletePhotos(match.photoPaths);
        all.removeWhere((p) => p.id == id);
        await _saveAll(all);
        await HuntingSpotService.instance.runSafely(
          () => HuntingSpotService.instance.pruneDeletedPoi(id),
        );
      });

  /// Bulk-move all waypoints whose ids are in [ids] to [folderId]
  /// (or Unfiled when [folderId] is null). Single atomic Hive write.
  Future<int> moveToFolder(Iterable<String> ids, String? folderId) async {
    final target = ids.toSet();
    if (target.isEmpty) return 0;
    final all = await loadAll();
    var count = 0;
    for (var i = 0; i < all.length; i++) {
      if (!target.contains(all[i].id)) continue;
      if (all[i].folderId == folderId) continue;
      all[i] = all[i].copyWith(
        folderId: folderId,
        clearFolder: folderId == null,
      );
      count++;
    }
    if (count > 0) await _saveAll(all);
    return count;
  }

  /// Moves every waypoint in [folderId] back to Unfiled.
  Future<int> clearFolder(String folderId) async {
    final all = await loadAll();
    var count = 0;
    for (var i = 0; i < all.length; i++) {
      if (all[i].folderId != folderId) continue;
      all[i] = all[i].copyWith(clearFolder: true);
      count++;
    }
    if (count > 0) await _saveAll(all);
    return count;
  }

  /// Adds [tag] to every waypoint whose id is in [ids].
  Future<int> addTag(Iterable<String> ids, String tag) async {
    final cleaned = tag.trim();
    if (cleaned.isEmpty) return 0;
    final target = ids.toSet();
    if (target.isEmpty) return 0;
    final all = await loadAll();
    var count = 0;
    for (var i = 0; i < all.length; i++) {
      if (!target.contains(all[i].id)) continue;
      final next = Poi.normalizeTags([...all[i].tags, cleaned]);
      if (next.length == all[i].tags.length) continue;
      all[i] = all[i].copyWith(tags: next);
      count++;
    }
    if (count > 0) await _saveAll(all);
    return count;
  }

  /// Removes [tag] (case-insensitively) from every waypoint in [ids].
  Future<int> removeTag(Iterable<String> ids, String tag) async {
    final lower = tag.trim().toLowerCase();
    if (lower.isEmpty) return 0;
    final target = ids.toSet();
    if (target.isEmpty) return 0;
    final all = await loadAll();
    var count = 0;
    for (var i = 0; i < all.length; i++) {
      if (!target.contains(all[i].id)) continue;
      final next = [
        for (final t in all[i].tags)
          if (t.toLowerCase() != lower) t,
      ];
      if (next.length == all[i].tags.length) continue;
      all[i] = all[i].copyWith(tags: next);
      count++;
    }
    if (count > 0) await _saveAll(all);
    return count;
  }

  /// Distinct tags across all saved waypoints, sorted alphabetically.
  Future<List<String>> allTags() async {
    final all = await loadAll();
    final seen = <String, String>{};
    for (final p in all) {
      for (final t in p.tags) {
        seen.putIfAbsent(t.toLowerCase(), () => t);
      }
    }
    final out = seen.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return out;
  }

  Future<void> _saveAll(List<Poi> pois) async {
    final box = await _openBox();
    final json = jsonEncode(
      pois
          .map(
            (p) => p.photoPaths.isEmpty
                ? p.toJson()
                : p
                      .copyWith(
                        photoPaths: [
                          for (final path in p.photoPaths)
                            SavedPhotoStore.fileName(path),
                        ],
                      )
                      .toJson(),
          )
          .toList(),
    );
    await box.put(_listKey, json);
  }
}
