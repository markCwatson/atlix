import 'package:hive/hive.dart';

import 'hunt_forecast_service.dart';

/// Remembers the weather view's last Deer/Coyote hunt forecast choice.
class HuntForecastPrefs {
  HuntForecastPrefs._();

  static const String key = 'hunt_forecast_species';
  static const String boxName = 'settings';

  /// Last choice seen this session, so the toggle is consistent even if the
  /// settings box is not open yet.
  static HuntSpecies? _cached;

  static HuntSpecies loadSpecies() {
    if (_cached != null) return _cached!;
    try {
      if (!Hive.isBoxOpen(boxName)) return HuntSpecies.deer;
      final v = Hive.box(boxName).get(key);
      return v == 'coyote' ? HuntSpecies.coyote : HuntSpecies.deer;
    } catch (_) {
      return HuntSpecies.deer;
    }
  }

  /// Opens the settings box if needed and returns the saved choice.
  static Future<HuntSpecies> loadSpeciesAsync() async {
    if (_cached != null) return _cached!;
    try {
      final box = Hive.isBoxOpen(boxName)
          ? Hive.box(boxName)
          : await Hive.openBox(boxName);
      final v = box.get(key);
      return _cached = v == 'coyote' ? HuntSpecies.coyote : HuntSpecies.deer;
    } catch (_) {
      return HuntSpecies.deer;
    }
  }

  static Future<void> saveSpecies(HuntSpecies species) async {
    _cached = species;
    try {
      final box = Hive.isBoxOpen(boxName)
          ? Hive.box(boxName)
          : await Hive.openBox(boxName);
      await box.put(key, species.name);
    } catch (_) {}
  }
}
