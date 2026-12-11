import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

import '../models/track_result.dart';
import 'saved_photo_store.dart';

/// Persists track identification results using Hive + local image files.
///
/// Records keep only the photo's file name; the full path is rebuilt from the
/// current app directory on every load (see [SavedPhotoStore]). Results handed
/// out by this service always carry a ready-to-use absolute `imagePath`.
class TrackService {
  static const _boxName = 'track_results';
  static const _listKey = 'results';

  final SavedPhotoStore _photos;

  TrackService({SavedPhotoStore? photos})
    : _photos = photos ?? SavedPhotoStore.instance;

  Future<Box<String>> _openBox() => Hive.openBox<String>(_boxName);

  /// Save a track result. Copies the image into permanent storage (awaited
  /// before anything is persisted) and stores only its file name.
  Future<TrackResult> saveResult(TrackResult result) async {
    debugPrint('[TrackService] saveResult called for id=${result.id}');
    final name = await _photos.importPhoto(result.imagePath, result.id);

    final results = await _loadAll();
    results.insert(0, result.withImagePath(await _photos.displayPath(name)));
    await _saveAll(results);
    debugPrint('[TrackService] Saved. Total results now: ${results.length}');

    return results.first;
  }

  /// Load all saved results, newest first.
  Future<List<TrackResult>> loadResults() async {
    return _loadAll();
  }

  /// Delete a saved result by ID, together with its stored photo.
  Future<void> deleteResult(String id) async {
    final results = await _loadAll();
    final idx = results.indexWhere((r) => r.id == id);
    if (idx == -1) return;

    await _photos.delete(results[idx].imagePath);

    results.removeAt(idx);
    await _saveAll(results);
  }

  /// File names of the photos that saved records reference. Throws if the
  /// records can't be read, so callers never clean up on a guess.
  Future<Set<String>> referencedPhotoNames() async {
    final results = await _loadAll();
    return {for (final r in results) SavedPhotoStore.fileName(r.imagePath)};
  }

  // ── Private ────────────────────────────────────────────────────────

  Future<List<TrackResult>> _loadAll() async {
    final box = await _openBox();
    final raw = box.get(_listKey);
    if (raw == null) return [];
    final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
    final stored = list.map(TrackResult.fromJson).toList();

    // Bring every photo into permanent storage (old absolute paths, legacy
    // folders, temp) and rebuild display paths from the current directory.
    var changed = false;
    final results = <TrackResult>[];
    for (final r in stored) {
      final adopted = await _photos.adopt(r.imagePath, r.id);
      if (adopted != null && adopted != r.imagePath) changed = true;
      if (adopted == null) {
        debugPrint('[TrackService] photo missing for ${r.id}');
      }
      final display = await _photos.displayPath(adopted ?? r.imagePath);
      results.add(r.withImagePath(display));
    }
    if (changed) await _saveAll(results);
    return results;
  }

  Future<void> _saveAll(List<TrackResult> results) async {
    final box = await _openBox();
    final json = jsonEncode(
      results
          .map(
            (r) =>
                r.withImagePath(SavedPhotoStore.fileName(r.imagePath)).toJson(),
          )
          .toList(),
    );
    await box.put(_listKey, json);
  }
}
