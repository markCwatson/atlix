import 'dart:convert';

import 'package:hive/hive.dart';
import 'package:uuid/uuid.dart';

import '../models/stand_group.dart';

/// Persists [StandGroup] collections locally using Hive (works offline).
class StandGroupService {
  static const boxName = 'stand_groups';
  static const listKey = 'groups';

  static final StandGroupService instance = StandGroupService();
  static const _uuid = Uuid();

  Future<Box<String>> _openBox() => Hive.openBox<String>(boxName);

  /// Load all stand groups sorted alphabetically by name.
  Future<List<StandGroup>> loadAll() async {
    final box = await _openBox();
    final raw = box.get(listKey);
    if (raw == null || raw.isEmpty) return [];
    final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
    final groups = list.map(StandGroup.fromJson).toList();
    groups.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return groups;
  }

  Future<StandGroup?> getById(String id) async {
    final all = await loadAll();
    return all.where((g) => g.id == id).firstOrNull;
  }

  /// Create and persist a new stand group.
  Future<StandGroup> create(
    String name, {
    List<String> standPoiIds = const [],
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('Stand group name cannot be empty');
    }
    final now = DateTime.now().toUtc();
    final group = StandGroup(
      id: _uuid.v4(),
      name: trimmed,
      standPoiIds: standPoiIds,
      createdAt: now,
      updatedAt: now,
    );
    await save(group);
    return group;
  }

  /// Save or replace a stand group.
  Future<void> save(StandGroup group) async {
    final all = await loadAll();
    final idx = all.indexWhere((g) => g.id == group.id);
    if (idx >= 0) {
      all[idx] = group;
    } else {
      all.add(group);
    }
    await _saveAll(all);
  }

  /// Rename an existing group.
  Future<StandGroup?> rename(String id, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return null;
    final all = await loadAll();
    final idx = all.indexWhere((g) => g.id == id);
    if (idx < 0) return null;
    final updated = all[idx].copyWith(
      name: trimmed,
      updatedAt: DateTime.now().toUtc(),
    );
    all[idx] = updated;
    await _saveAll(all);
    return updated;
  }

  /// Delete a group (stands themselves are kept untouched).
  Future<void> delete(String id) async {
    final all = await loadAll();
    all.removeWhere((g) => g.id == id);
    await _saveAll(all);
  }

  /// Add a stand POI ID to a group.
  Future<StandGroup?> addStand(String groupId, String standPoiId) async {
    final all = await loadAll();
    final idx = all.indexWhere((g) => g.id == groupId);
    if (idx < 0) return null;
    final g = all[idx];
    if (g.standPoiIds.contains(standPoiId)) return g;
    final updated = g.copyWith(
      standPoiIds: [...g.standPoiIds, standPoiId],
      updatedAt: DateTime.now().toUtc(),
    );
    all[idx] = updated;
    await _saveAll(all);
    return updated;
  }

  /// Remove a stand POI ID from a group.
  Future<StandGroup?> removeStand(String groupId, String standPoiId) async {
    final all = await loadAll();
    final idx = all.indexWhere((g) => g.id == groupId);
    if (idx < 0) return null;
    final g = all[idx];
    final updated = g.copyWith(
      standPoiIds: g.standPoiIds.where((id) => id != standPoiId).toList(),
      updatedAt: DateTime.now().toUtc(),
    );
    all[idx] = updated;
    await _saveAll(all);
    return updated;
  }

  /// Set the exact membership of [standPoiId] across all groups.
  Future<void> setStandGroups(
    String standPoiId,
    Set<String> selectedGroupIds,
  ) async {
    final all = await loadAll();
    final now = DateTime.now().toUtc();
    var changed = false;
    for (var i = 0; i < all.length; i++) {
      final g = all[i];
      final has = g.standPoiIds.contains(standPoiId);
      final want = selectedGroupIds.contains(g.id);
      if (has == want) continue;
      changed = true;
      all[i] = g.copyWith(
        standPoiIds: want
            ? [...g.standPoiIds, standPoiId]
            : g.standPoiIds.where((id) => id != standPoiId).toList(),
        updatedAt: now,
      );
    }
    if (changed) await _saveAll(all);
  }

  /// Returns all groups that contain [standPoiId].
  Future<List<StandGroup>> groupsForStand(String standPoiId) async {
    final all = await loadAll();
    return all.where((g) => g.standPoiIds.contains(standPoiId)).toList();
  }

  /// Removes a deleted stand POI from every group.
  Future<void> removeStandFromAll(String standPoiId) async {
    await setStandGroups(standPoiId, const {});
  }

  Future<void> _saveAll(List<StandGroup> groups) async {
    final box = await _openBox();
    await box.put(
      listKey,
      jsonEncode([for (final g in groups) g.toJson()]),
    );
  }
}
