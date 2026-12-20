import 'dart:convert';

import 'package:hive/hive.dart';

import '../models/weather_profile.dart';

/// Persists saved weather profiles (legacy wind samples and v2 forecast
/// snapshots) using Hive.
class WeatherProfileService {
  static const _boxName = 'weather_profiles';
  static const _listKey = 'profiles';

  Future<Box<String>> _openBox() => Hive.openBox<String>(_boxName);

  /// Load all saved weather profiles, newest first. Records that can't be
  /// read are skipped rather than failing the whole list.
  Future<List<WeatherProfile>> loadAll() async {
    final box = await _openBox();
    final raw = box.get(_listKey);
    if (raw == null) return [];
    final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
    final out = <WeatherProfile>[];
    for (final m in list) {
      try {
        out.add(WeatherProfile.fromJson(m));
      } catch (_) {
        // Skip unreadable records.
      }
    }
    return out;
  }

  /// Save a new weather profile.
  Future<void> save(WeatherProfile profile) async {
    final all = await loadAll();
    all.insert(0, profile);
    await _saveAll(all);
  }

  /// Replace the stored profile with the same id (rename / refresh).
  Future<void> update(WeatherProfile profile) async {
    final all = await loadAll();
    final i = all.indexWhere((p) => p.id == profile.id);
    if (i < 0) {
      all.insert(0, profile);
    } else {
      all[i] = profile;
    }
    await _saveAll(all);
  }

  /// Delete a weather profile by ID.
  Future<void> delete(String id) async {
    final all = await loadAll();
    all.removeWhere((p) => p.id == id);
    await _saveAll(all);
  }

  Future<void> _saveAll(List<WeatherProfile> profiles) async {
    final box = await _openBox();
    final json = jsonEncode(profiles.map((p) => p.toJson()).toList());
    await box.put(_listKey, json);
  }
}
