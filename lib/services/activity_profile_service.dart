import 'package:hive_flutter/hive_flutter.dart';

import '../models/activity_profile.dart';

/// Persists the chosen [ActivityProfile] in the shared `settings` box.
class ActivityProfileService {
  static const boxName = 'settings';
  static const key = 'activity_profile';

  Future<ActivityProfile> load() async {
    try {
      final box = await Hive.openBox(boxName);
      final raw = box.get(key);
      return ActivityProfile.fromName(raw is String ? raw : null);
    } catch (_) {
      return ActivityProfile.all;
    }
  }

  Future<void> save(ActivityProfile profile) async {
    try {
      final box = await Hive.openBox(boxName);
      await box.put(key, profile.name);
    } catch (_) {
      // A preference; ignore storage failures.
    }
  }
}
