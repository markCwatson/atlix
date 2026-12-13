import 'dart:math';

import 'package:equatable/equatable.dart';

enum WeatherSource { live, cached, estimated }

class WeatherData extends Equatable {
  final double temperatureF;
  final double humidityPercent;
  final double pressureInHg; // station pressure
  final double windSpeedMph;
  final double windDirectionDeg; // meteorological "from" direction, 0=N
  final double altitudeFt; // station altitude above sea level
  final WeatherSource source;

  const WeatherData({
    required this.temperatureF,
    required this.humidityPercent,
    required this.pressureInHg,
    required this.windSpeedMph,
    required this.windDirectionDeg,
    this.altitudeFt = 0,
    required this.source,
  });

  /// Standard atmosphere defaults at station altitude [altitudeFt].
  ///
  /// Uses standard lapse rate (-3.566 °F / 1000 ft) and barometric formula
  /// to provide realistic station temperature and absolute pressure.
  factory WeatherData.standard({double altitudeFt = 0}) {
    if (altitudeFt == 0) {
      return const WeatherData(
        temperatureF: 59.0,
        humidityPercent: 50.0,
        pressureInHg: 29.92,
        windSpeedMph: 0,
        windDirectionDeg: 0,
        altitudeFt: 0,
        source: WeatherSource.estimated,
      );
    }
    // Lapse rate: -0.0019812 K/ft = -0.00356616 °F/ft
    final tempF = 59.0 - 0.00356616 * altitudeFt;
    // Pressure ratio: (1 - 0.0019812 * h / 288.15)^5.255876
    final pRatio = pow(
      1.0 - 0.0019812 * altitudeFt / 288.15,
      5.255876,
    ).toDouble();
    final pressureInHg = 29.92 * pRatio;
    return WeatherData(
      temperatureF: tempF,
      humidityPercent: 50.0,
      pressureInHg: pressureInHg,
      windSpeedMph: 0,
      windDirectionDeg: 0,
      altitudeFt: altitudeFt,
      source: WeatherSource.estimated,
    );
  }

  /// Return a copy with wind values replaced.
  WeatherData withWind({
    required double windSpeedMph,
    required double windDirectionDeg,
  }) => WeatherData(
    temperatureF: temperatureF,
    humidityPercent: humidityPercent,
    pressureInHg: pressureInHg,
    windSpeedMph: windSpeedMph,
    windDirectionDeg: windDirectionDeg,
    altitudeFt: altitudeFt,
    source: source,
  );

  @override
  List<Object?> get props => [
    temperatureF,
    humidityPercent,
    pressureInHg,
    windSpeedMph,
    windDirectionDeg,
    altitudeFt,
    source,
  ];
}
