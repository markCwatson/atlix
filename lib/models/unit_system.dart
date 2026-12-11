/// Which family of units the app shows for distance, elevation, wind speed,
/// precipitation and pressure. Ballistics ignores this and stays in
/// yd / MOA / in / fps.
enum MeasurementSystem {
  imperial('Imperial'),
  metric('Metric');

  final String label;
  const MeasurementSystem(this.label);

  /// The temperature unit that goes with this system by default.
  TemperatureUnit get defaultTemperature => this == MeasurementSystem.metric
      ? TemperatureUnit.celsius
      : TemperatureUnit.fahrenheit;

  /// Saved name -> value, or null for a missing / unknown name.
  static MeasurementSystem? fromName(Object? name) {
    for (final s in values) {
      if (s.name == name) return s;
    }
    return null;
  }
}

/// Temperature scale, chosen independently of [MeasurementSystem].
enum TemperatureUnit {
  fahrenheit('°F'),
  celsius('°C');

  final String label;
  const TemperatureUnit(this.label);

  /// Saved name -> value, or null for a missing / unknown name.
  static TemperatureUnit? fromName(Object? name) {
    for (final u in values) {
      if (u.name == name) return u;
    }
    return null;
  }
}
