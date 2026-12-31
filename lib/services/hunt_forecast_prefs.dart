import 'package:hive/hive.dart';

import 'hunt_forecast_service.dart';

/// Remembers the weather view's last Deer/Coyote hunt forecast choice.
class HuntForecastPrefs {
  HuntForecastPrefs._();

  static const String key = 'hunt_forecast_species';

  static HuntSpecies loadSpecies() {
    try {
      if (!Hive.isBoxOpen('settings')) return HuntSpecies.deer;
      final v = Hive.box('settings').get(key);
      return v == 'coyote' ? HuntSpecies.coyote : HuntSpecies.deer;
    } catch (_) {
      return HuntSpecies.deer;
    }
  }

  static Future<void> saveSpecies(HuntSpecies species) async {
    try {
      if (!Hive.isBoxOpen('settings')) return;
      await Hive.box('settings').put(key, species.name);
    } catch (_) {}
  }
}
