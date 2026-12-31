import 'dart:convert';

import 'package:hive/hive.dart';

import '../models/waypoint_folder.dart';
import 'poi_service.dart';

/// Persists waypoint folders locally using Hive (works fully offline).
class WaypointFolderService {
  static const _boxName = 'waypoint_folders';
  static const _listKey = 'folders';

  Future<Box<String>> _openBox() => Hive.openBox<String>(_boxName);

  /// Load all folders, sorted alphabetically by name.
  Future<List<WaypointFolder>> loadAll() async {
    final box = await _openBox();
    final raw = box.get(_listKey);
    if (raw == null) return [];
    final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
    final folders = list.map(WaypointFolder.fromJson).toList();
    folders.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return folders;
  }

  /// Save a new folder (or replace one with the same id).
  Future<void> save(WaypointFolder folder) async {
    final all = await loadAll();
    final idx = all.indexWhere((f) => f.id == folder.id);
    if (idx >= 0) {
      all[idx] = folder;
    } else {
      all.add(folder);
    }
    await _saveAll(all);
  }

  /// Update an existing folder.
  Future<void> update(WaypointFolder folder) => save(folder);

  /// Delete a folder by id. When [poiService] is provided, any waypoints in
  /// that folder are safely moved to Unfiled rather than deleted.
  Future<void> delete(String id, {PoiService? poiService}) async {
    final all = await loadAll();
    all.removeWhere((f) => f.id == id);
    await _saveAll(all);
    if (poiService != null) {
      await poiService.clearFolder(id);
    }
  }

  Future<void> _saveAll(List<WaypointFolder> folders) async {
    final box = await _openBox();
    await box.put(
      _listKey,
      jsonEncode([for (final f in folders) f.toJson()]),
    );
  }
}
