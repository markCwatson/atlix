import 'package:equatable/equatable.dart';

import '../ballistics/conversions.dart' as conv;
import '../models/unit_system.dart';

/// Countries that still use imperial units day to day. Everywhere else
/// (including Canada) defaults to metric.
const imperialCountryCodes = {'US', 'LR', 'MM'};

/// The app's single place for turning stored values into display strings in
/// the user's chosen units.
///
/// Stored data keeps its original units (distances and elevations in meters,
/// weather in °F / mph / inHg / inches); this class only converts for display.
/// It is a plain immutable value, so it doubles as the state of `UnitsCubit`.
///
/// Ballistics (yd / MOA / in / fps) deliberately does not use this class.
class Units extends Equatable {
  final MeasurementSystem system;
  final TemperatureUnit temperature;

  const Units({required this.system, required this.temperature});

  /// Imperial + °F: the app's original behavior and the fallback default.
  static const imperial = Units(
    system: MeasurementSystem.imperial,
    temperature: TemperatureUnit.fahrenheit,
  );

  /// Metric + °C.
  static const metric = Units(
    system: MeasurementSystem.metric,
    temperature: TemperatureUnit.celsius,
  );

  /// A system with its matching temperature unit.
  factory Units.forSystem(MeasurementSystem system) =>
      Units(system: system, temperature: system.defaultTemperature);

  /// First-launch default from a locale country code: Imperial + °F for the
  /// US (and LR / MM), Metric + °C for everywhere else. An unknown country
  /// keeps the app's original imperial behavior.
  factory Units.forCountry(String? countryCode) {
    final code = countryCode?.trim().toUpperCase();
    if (code == null || code.isEmpty) return imperial;
    return imperialCountryCodes.contains(code) ? imperial : metric;
  }

  bool get isMetric => system == MeasurementSystem.metric;

  /// Same system with another temperature unit.
  Units withTemperature(TemperatureUnit unit) =>
      Units(system: system, temperature: unit);

  /// Switching the system also resets the temperature unit to match it; the
  /// user can then override it again.
  Units withSystem(MeasurementSystem next) => Units.forSystem(next);

  @override
  List<Object?> get props => [system, temperature];

  // --- Conversions -------------------------------------------------------

  static const double metersPerMile = 1609.344;
  static const double metersPerFoot = 0.3048;
  static const double metersPerYard = 0.9144;
  static const double mmPerInch = 25.4;

  static double metersToMiles(double m) => m / metersPerMile;
  static double metersToFeet(double m) => m / metersPerFoot;
  static double yardsToMeters(double yd) => yd * metersPerYard;
  static double fahrenheitToCelsius(double f) => (f - 32.0) * 5.0 / 9.0;
  static double inchesToMm(double inches) => inches * mmPerInch;
  // Inverses of the factors the weather models used to store imperial values
  // (hpaToInHg, kmhToMph), so a value round-trips to the number the API sent.
  static double inHgToHpa(double inHg) => inHg / conv.hpaToInHg(1);
  static double mphToKmh(double mph) => mph / conv.kmhToMph(1);
  static const double lbPerKg = 2.20462262185;
  static double kgToLb(double kg) => kg * lbPerKg;
  static double lbToKg(double lb) => lb / lbPerKg;

  // --- Numeric values in the chosen units -------------------------------

  /// Wind / ground speed from mph.
  double speedValueFromMph(double mph) => isMetric ? mphToKmh(mph) : mph;

  /// Temperature from °F.
  double temperatureValueFromF(double f) =>
      temperature == TemperatureUnit.celsius ? fahrenheitToCelsius(f) : f;

  /// Elevation / short vertical distance from meters.
  double elevationValue(double meters) =>
      isMetric ? meters : metersToFeet(meters);

  /// Precipitation depth from inches.
  double precipitationValueFromInches(double inches) =>
      isMetric ? inchesToMm(inches) : inches;

  /// Pressure from inHg.
  double pressureValueFromInHg(double inHg) =>
      isMetric ? inHgToHpa(inHg) : inHg;

  // --- Unit labels -------------------------------------------------------

  String get speedUnit => isMetric ? 'km/h' : 'mph';
  String get temperatureUnit => temperature.label;
  String get elevationUnit => isMetric ? 'm' : 'ft';
  String get precipitationUnit => isMetric ? 'mm' : 'in';
  String get pressureUnit => isMetric ? 'hPa' : 'inHg';
  String get paceUnit => isMetric ? '/km' : '/mi';
  String get weightUnit => isMetric ? 'kg' : 'lb';

  /// Body or pack weight value in the user's unit (kg or lb).
  double weightValueFromKg(double kg) => isMetric ? kg : kgToLb(kg);

  /// Convert a user-entered weight in the current unit back to kg.
  double weightToKg(double value) => isMetric ? value : lbToKg(value);

  // --- Formatters --------------------------------------------------------

  /// A horizontal distance given in meters.
  ///
  /// Imperial: miles from 0.1 mi up (one decimal, none from 10 mi), feet
  /// below. Metric: kilometres from 1 km up (same decimals), meters below.
  /// [precise] shows two decimals for the long unit (measure tool, hikes).
  String distance(double meters, {bool precise = false}) {
    if (meters.isNaN || meters.isInfinite) return '--';
    final m = meters < 0 ? 0.0 : meters;
    if (isMetric) {
      final km = m / 1000.0;
      if (km >= 1) {
        return '${km.toStringAsFixed(_longDecimals(km, precise))} km';
      }
      return '${m.round()} m';
    }
    final mi = metersToMiles(m);
    if (mi >= 0.1) {
      return '${mi.toStringAsFixed(_longDecimals(mi, precise))} mi';
    }
    return '${metersToFeet(m).round()} ft';
  }

  /// A horizontal distance given in yards (waypoint / back-to-camp readouts).
  ///
  /// Imperial keeps the app's yd / mi style; metric shows m / km.
  String distanceYards(double yards) {
    if (yards.isNaN || yards.isInfinite) return '--';
    if (isMetric) return distance(yardsToMeters(yards < 0 ? 0 : yards));
    if (yards < 1760) {
      if (yards < 10) return '${yards.toStringAsFixed(1)} yd';
      return '${yards.round()} yd';
    }
    final miles = yards / 1760.0;
    return '${miles.toStringAsFixed(miles < 10 ? 2 : 1)} mi';
  }

  /// Elevation, gain or loss given in meters: "394 ft" / "120 m".
  String elevation(double meters) =>
      '${elevationValue(meters).round()} $elevationUnit';

  /// Wind speed from mph: "11 mph" / "18 km/h".
  String speedFromMph(double mph) =>
      '${speedValueFromMph(mph).round()} $speedUnit';

  /// Temperature from °F: "32°F" / "0°C".
  String temperatureFromF(double f) =>
      '${temperatureValueFromF(f).round()}$temperatureUnit';

  /// Temperature from °C: "0°C" / "32°F".
  String temperatureFromC(double c) =>
      temperatureFromF(conv.celsiusToFahrenheit(c));

  /// Precipitation depth from inches: "0.12 in" / "3.0 mm".
  String precipitationFromInches(double inches) =>
      '${precipitationNumberFromInches(inches)} $precipitationUnit';

  /// Just the number of [precipitationFromInches], for tight spaces.
  String precipitationNumberFromInches(double inches) =>
      precipitationValueFromInches(inches).toStringAsFixed(isMetric ? 1 : 2);

  /// Pressure from inHg: "29.92 inHg" / "1013 hPa".
  String pressureFromInHg(double inHg) => isMetric
      ? '${inHgToHpa(inHg).round()} hPa'
      : '${inHg.toStringAsFixed(2)} inHg';

  /// Average pace as "m:ss /mi" or "m:ss /km", from minutes per kilometre.
  String paceFromMinPerKm(double? minPerKm) {
    if (minPerKm == null || minPerKm.isNaN || minPerKm.isInfinite) {
      return '-- $paceUnit';
    }
    final perUnit = isMetric ? minPerKm : minPerKm * metersPerMile / 1000.0;
    var mins = perUnit.floor();
    var secs = ((perUnit - mins) * 60).round();
    if (secs == 60) {
      mins += 1;
      secs = 0;
    }
    return '$mins:${secs.toString().padLeft(2, '0')} $paceUnit';
  }

  /// Body or pack weight from kilograms: "176 lb" / "80 kg" (or 1 decimal if
  /// [decimals] > 0).
  String weightFromKg(double kg, {int decimals = 0}) {
    if (kg.isNaN || kg.isInfinite) return '-- $weightUnit';
    final v = weightValueFromKg(kg < 0 ? 0 : kg);
    return '${v.toStringAsFixed(decimals)} $weightUnit';
  }

  static int _longDecimals(double value, bool precise) =>
      precise ? 2 : (value >= 10 ? 0 : 1);
}
