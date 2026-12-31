import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../models/unit_system.dart';
import '../services/units.dart';
import '../services/units_service.dart';

/// Holds the user's display [Units] (measurement system + temperature unit).
///
/// Starts from the device locale (Metric + °C in Canada and most of the
/// world, Imperial + °F in the US) until the user picks something in
/// Settings; [load] then restores that choice. Ballistics ignores this.
class UnitsCubit extends Cubit<Units> {
  final UnitsService _service;

  /// [countryCode] overrides the device locale's country (tests).
  UnitsCubit(this._service, {String? countryCode})
    : super(
        Units.forCountry(
          countryCode ?? PlatformDispatcher.instance.locale.countryCode,
        ),
      );

  Future<void> load() async {
    final saved = await _service.load();
    if (isClosed) return;
    final system = saved.system;
    final temperature = saved.temperature;
    if (system == null && temperature == null) return; // keep locale default
    final resolvedSystem = system ?? state.system;
    emit(
      Units(
        system: resolvedSystem,
        temperature: temperature ?? resolvedSystem.defaultTemperature,
      ),
    );
  }

  /// Switch the measurement system. The temperature unit follows it
  /// (Imperial -> °F, Metric -> °C); override it afterwards with
  /// [setTemperature].
  Future<void> setSystem(MeasurementSystem system) async {
    if (system == state.system &&
        state.temperature == system.defaultTemperature) {
      return;
    }
    await _apply(state.withSystem(system));
  }

  /// Pick °F / °C without touching the measurement system.
  Future<void> setTemperature(TemperatureUnit unit) async {
    if (unit == state.temperature) return;
    await _apply(state.withTemperature(unit));
  }

  Future<void> _apply(Units next) async {
    emit(next);
    await _service.save(next.system, next.temperature);
  }
}

/// `context.units` for widgets: the current [Units], rebuilding on change.
///
/// Falls back to [Units.imperial] when no [UnitsCubit] is provided, so
/// widgets stay usable in isolation (previews, tests).
extension UnitsContext on BuildContext {
  Units get units {
    try {
      return watch<UnitsCubit>().state;
    } on ProviderNotFoundException {
      return Units.imperial;
    }
  }

  /// The current [Units] without subscribing, for callbacks, async functions
  /// and other code that runs outside of build.
  Units get readUnits {
    try {
      return read<UnitsCubit>().state;
    } on ProviderNotFoundException {
      return Units.imperial;
    }
  }
}
