import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/models/unit_system.dart';
import 'package:atlix/services/units.dart';
import 'package:atlix/services/units_service.dart';

void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('atlix_hive_');
    Hive.init(dir.path);
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  UnitsCubit cubit(String? country) =>
      UnitsCubit(UnitsService(), countryCode: country);

  group('first launch (nothing saved)', () {
    test('CA -> Metric + °C', () async {
      final c = cubit('CA');
      expect(c.state, Units.metric);
      await c.load();
      expect(c.state.system, MeasurementSystem.metric);
      expect(c.state.temperature, TemperatureUnit.celsius);
      await c.close();
    });

    test('US -> Imperial + °F', () async {
      final c = cubit('US');
      await c.load();
      expect(c.state.system, MeasurementSystem.imperial);
      expect(c.state.temperature, TemperatureUnit.fahrenheit);
      await c.close();
    });

    test('defaults are not written until the user chooses', () async {
      final c = cubit('CA');
      await c.load();
      final box = await Hive.openBox(UnitsService.boxName);
      expect(box.get(UnitsService.systemKey), isNull);
      expect(box.get(UnitsService.temperatureKey), isNull);
      await c.close();
    });
  });

  group('switching', () {
    test('system switch moves the temperature with it', () async {
      final c = cubit('US');
      await c.setSystem(MeasurementSystem.metric);
      expect(c.state, Units.metric);
      await c.setSystem(MeasurementSystem.imperial);
      expect(c.state, Units.imperial);
      await c.close();
    });

    test('temperature override is independent of the system', () async {
      final c = cubit('US');
      await c.setTemperature(TemperatureUnit.celsius);
      expect(c.state.system, MeasurementSystem.imperial);
      expect(c.state.temperature, TemperatureUnit.celsius);

      await c.setSystem(MeasurementSystem.metric);
      expect(c.state.temperature, TemperatureUnit.celsius);

      await c.setTemperature(TemperatureUnit.fahrenheit);
      expect(c.state.system, MeasurementSystem.metric);
      expect(c.state.temperature, TemperatureUnit.fahrenheit);

      // Switching system re-syncs the temperature unit to the new system.
      await c.setSystem(MeasurementSystem.imperial);
      expect(c.state, Units.imperial);
      await c.close();
    });

    test('re-selecting the current choice emits nothing', () async {
      final c = cubit('CA');
      final emitted = <Units>[];
      final sub = c.stream.listen(emitted.add);
      await c.setSystem(MeasurementSystem.metric);
      await c.setTemperature(TemperatureUnit.celsius);
      await c.setTemperature(TemperatureUnit.fahrenheit);
      await c.setTemperature(TemperatureUnit.fahrenheit);
      await Future<void>.delayed(Duration.zero);
      expect(emitted, [
        Units.metric.withTemperature(TemperatureUnit.fahrenheit),
      ]);
      await sub.cancel();
      await c.close();
    });
  });

  group('persistence', () {
    test('choices survive a restart and beat the locale default', () async {
      final c = cubit('US');
      await c.setSystem(MeasurementSystem.metric);
      await c.setTemperature(TemperatureUnit.fahrenheit);
      await c.close();

      await Hive.close();
      Hive.init(dir.path);
      final reloaded = cubit('US'); // locale says imperial
      expect(reloaded.state, Units.imperial);
      await reloaded.load();
      expect(reloaded.state.system, MeasurementSystem.metric);
      expect(reloaded.state.temperature, TemperatureUnit.fahrenheit);
      final box = await Hive.openBox(UnitsService.boxName);
      expect(box.get(UnitsService.systemKey), 'metric');
      expect(box.get(UnitsService.temperatureKey), 'fahrenheit');
      await reloaded.close();
    });

    test('a saved Imperial choice sticks for a Canadian locale', () async {
      final c = cubit('CA');
      await c.setSystem(MeasurementSystem.imperial);
      await c.close();

      await Hive.close();
      Hive.init(dir.path);
      final reloaded = cubit('CA');
      await reloaded.load();
      expect(reloaded.state, Units.imperial);
      await reloaded.close();
    });

    test('garbage or partial saved values fall back sensibly', () async {
      final box = await Hive.openBox(UnitsService.boxName);
      await box.put(UnitsService.systemKey, 'furlongs');
      await box.put(UnitsService.temperatureKey, 'kelvin');
      final c = cubit('CA');
      await c.load();
      expect(c.state, Units.metric); // both unreadable -> locale default
      await c.close();

      await box.put(UnitsService.systemKey, 'metric');
      await box.delete(UnitsService.temperatureKey);
      final d = cubit('US');
      await d.load();
      expect(d.state, Units.metric); // temperature follows the system
      await d.close();
    });
  });
}
