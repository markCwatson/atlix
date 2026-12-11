import 'package:hive_flutter/hive_flutter.dart';

import '../models/unit_system.dart';

/// What the user explicitly chose. Null fields mean "never chose".
typedef SavedUnits = ({
  MeasurementSystem? system,
  TemperatureUnit? temperature,
});

/// Persists the Units settings in the shared `settings` box.
class UnitsService {
  static const boxName = 'settings';
  static const systemKey = 'units_system';
  static const temperatureKey = 'units_temperature';

  Future<SavedUnits> load() async {
    try {
      final box = await Hive.openBox(boxName);
      return (
        system: MeasurementSystem.fromName(box.get(systemKey)),
        temperature: TemperatureUnit.fromName(box.get(temperatureKey)),
      );
    } catch (_) {
      return (system: null, temperature: null);
    }
  }

  Future<void> save(
    MeasurementSystem system,
    TemperatureUnit temperature,
  ) async {
    try {
      final box = await Hive.openBox(boxName);
      await box.put(systemKey, system.name);
      await box.put(temperatureKey, temperature.name);
    } catch (_) {
      // A preference; ignore storage failures.
    }
  }
}
