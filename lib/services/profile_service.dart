import 'dart:convert';

import 'package:hive/hive.dart';

import '../models/weapon_profile.dart';

/// Persists weapon profiles (rifle or shotgun) using Hive.
///
/// Free users: single profile only (index 0).
/// Pro users: unlimited profiles with an active selection.
class ProfileService {
  static const _boxName = 'profiles';
  static const _listKey = 'profile_list';
  static const _activeIndexKey = 'active_index';

  Future<Box<String>> _openBox() => Hive.openBox<String>(_boxName);

  // ── Multi-profile API ──────────────────────────────────────────────

  /// Load all saved profiles.
  Future<List<WeaponProfile>> loadProfiles() async {
    final box = await _openBox();
    final raw = box.get(_listKey);
    if (raw != null) {
      final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
      return list.map(WeaponProfile.fromJson).toList();
    }
    return [];
  }

  /// Save the full profile list.
  Future<void> saveProfiles(List<WeaponProfile> profiles) async {
    final box = await _openBox();
    await _saveList(box, profiles);
  }

  /// Get the active profile index (defaults to 0).
  Future<int> loadActiveIndex() async {
    final box = await _openBox();
    final raw = box.get(_activeIndexKey);
    return raw != null ? int.parse(raw) : 0;
  }

  /// Set the active profile index.
  Future<void> saveActiveIndex(int index) async {
    final box = await _openBox();
    await box.put(_activeIndexKey, index.toString());
  }

  Future<void> _saveList(Box<String> box, List<WeaponProfile> profiles) async {
    final json = jsonEncode(profiles.map((p) => p.toJson()).toList());
    await box.put(_listKey, json);
  }

  // ── Legacy single-profile API (still used by free tier) ────────────

  /// Save [profile] back to its own slot.
  ///
  /// Matches by profile id first (so editing a non-active profile never
  /// overwrites the active one), then by [index] when given, and only falls
  /// back to the active slot for legacy callers with an unknown id. A
  /// profile whose id isn't stored yet is appended.
  Future<void> saveProfile(WeaponProfile profile, {int? index}) async {
    final profiles = await loadProfiles();
    final byId = profiles.indexWhere((p) => p.id == profile.id);
    if (byId >= 0) {
      profiles[byId] = profile;
    } else if (index != null && index >= 0 && index < profiles.length) {
      profiles[index] = profile;
    } else {
      profiles.add(profile);
    }
    await saveProfiles(profiles);
  }

  /// Load the active profile. Returns null if none saved.
  Future<WeaponProfile?> loadProfile() async {
    final profiles = await loadProfiles();
    if (profiles.isEmpty) return null;
    final idx = await loadActiveIndex();
    return idx < profiles.length ? profiles[idx] : profiles.first;
  }

  /// Delete the active profile. Returns the removed profile (if any) so
  /// callers can cascade-delete its calibration.
  Future<WeaponProfile?> deleteProfile() async {
    final profiles = await loadProfiles();
    if (profiles.isEmpty) return null;
    final idx = await loadActiveIndex();
    WeaponProfile? removed;
    if (idx < profiles.length) {
      removed = profiles.removeAt(idx);
    }
    await saveProfiles(profiles);
    if (profiles.isNotEmpty) {
      await saveActiveIndex(0);
    }
    return removed;
  }
}
