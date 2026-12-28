import 'package:hive_flutter/hive_flutter.dart';

import '../models/hike_calorie_profile.dart';

/// Persists hike calorie profile settings (body weight, default pack weight,
/// default terrain) in the shared `settings` Hive box.
class HikeCaloriePrefsService {
  static const boxName = 'settings';
  static const bodyWeightKgKey = 'hike_calorie_body_weight_kg';
  static const packWeightKgKey = 'hike_calorie_pack_weight_kg';
  static const terrainKey = 'hike_calorie_terrain';

  Future<HikeCalorieProfile> load() async {
    try {
      final box = await Hive.openBox(boxName);
      final rawBody = box.get(bodyWeightKgKey);
      final rawPack = box.get(packWeightKgKey);
      final rawTerrain = box.get(terrainKey);

      final bodyKg = rawBody is num ? rawBody.toDouble() : null;
      final packKg = rawPack is num ? rawPack.toDouble() : 0.0;
      final terrain = HikeTerrain.fromName(rawTerrain);

      return HikeCalorieProfile(
        bodyWeightKg: bodyKg != null && bodyKg.isFinite
            ? bodyKg.clamp(
                HikeCalorieProfile.minBodyWeightKg,
                HikeCalorieProfile.maxBodyWeightKg,
              )
            : null,
        packWeightKg: packKg.isFinite
            ? packKg.clamp(0.0, HikeCalorieProfile.maxPackWeightKg)
            : 0.0,
        terrain: terrain,
      );
    } catch (_) {
      return HikeCalorieProfile.defaults;
    }
  }

  Future<void> save(HikeCalorieProfile profile) async {
    try {
      final box = await Hive.openBox(boxName);
      if (profile.bodyWeightKg == null) {
        await box.delete(bodyWeightKgKey);
      } else {
        await box.put(bodyWeightKgKey, profile.bodyWeightKg);
      }
      await box.put(packWeightKgKey, profile.packWeightKg);
      await box.put(terrainKey, profile.terrain.name);
    } catch (_) {
      // Preference save is best-effort.
    }
  }
}
