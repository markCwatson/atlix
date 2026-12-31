import 'package:hive/hive.dart';

import 'hunt_forecast_service.dart';

/// Remembers the weather view's last Deer/Coyote hunt forecast choice.
///
/// The shared 'settings' box is opened at startup by the units service, so
/// these helpers only touch it when it is already open and never call
/// Hive.openBox (which throws when Hive is not initialised, e.g. in tests).
class HuntForecastPrefs {
  HuntForecastPrefs._();

  static const String key = 'hunt_forecast_species';
  static const String boxName = 'settings';

  /// Last choice seen this session.
  static HuntSpecies? _cached;

  static Box? _box() {
    try {
      return Hive.isBoxOpen(boxName) ? Hive.box(boxName) : null;
    } catch (_) {
      return null;
    }
  }

  static HuntSpecies loadSpecies() {
    if (_cached != null) return _cached!;
    try {
      final v = _box()?.get(key);
      return v == 'coyote' ? HuntSpecies.coyote : HuntSpecies.deer;
    } catch (_) {
      return HuntSpecies.deer;
    }
  }

  static Future<void> saveSpecies(HuntSpecies species) async {
    _cached = species;
    try {
      await _box()?.put(key, species.name);
    } catch (_) {}
  }
}
