import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/models/unit_system.dart';
import 'package:atlix/services/gpx/route_math.dart';
import 'package:atlix/services/pin_directions_math.dart';
import 'package:atlix/services/units.dart';

void main() {
  group('defaults by country', () {
    test('Canada defaults to Metric + °C', () {
      final u = Units.forCountry('CA');
      expect(u.system, MeasurementSystem.metric);
      expect(u.temperature, TemperatureUnit.celsius);
    });

    test('US, Liberia and Myanmar default to Imperial + °F', () {
      for (final code in ['US', 'LR', 'MM']) {
        final u = Units.forCountry(code);
        expect(u.system, MeasurementSystem.imperial, reason: code);
        expect(u.temperature, TemperatureUnit.fahrenheit, reason: code);
      }
    });

    test('other countries are metric, case-insensitively', () {
      for (final code in ['GB', 'DE', 'AU', 'mx', ' ca ']) {
        expect(Units.forCountry(code), Units.metric, reason: code);
      }
      expect(Units.forCountry('us'), Units.imperial);
    });

    test('unknown country keeps the original imperial behavior', () {
      expect(Units.forCountry(null), Units.imperial);
      expect(Units.forCountry(''), Units.imperial);
    });
  });

  group('system / temperature coupling', () {
    test('forSystem pairs the matching temperature', () {
      expect(Units.forSystem(MeasurementSystem.imperial), Units.imperial);
      expect(Units.forSystem(MeasurementSystem.metric), Units.metric);
    });

    test('withSystem resets temperature, withTemperature overrides it', () {
      final metricF = Units.metric.withTemperature(TemperatureUnit.fahrenheit);
      expect(metricF.system, MeasurementSystem.metric);
      expect(metricF.temperature, TemperatureUnit.fahrenheit);
      expect(metricF.withSystem(MeasurementSystem.imperial), Units.imperial);
      expect(metricF.withSystem(MeasurementSystem.metric), Units.metric);
    });

    test('enum names round-trip and reject junk', () {
      expect(MeasurementSystem.fromName('metric'), MeasurementSystem.metric);
      expect(TemperatureUnit.fromName('celsius'), TemperatureUnit.celsius);
      expect(MeasurementSystem.fromName('bogus'), isNull);
      expect(TemperatureUnit.fromName(null), isNull);
      expect(TemperatureUnit.fahrenheit.label, '°F');
    });
  });

  group('distance (meters)', () {
    test('imperial: feet under 0.1 mi, then miles', () {
      expect(Units.imperial.distance(0), '0 ft');
      expect(Units.imperial.distance(30), '98 ft');
      expect(Units.imperial.distance(160), '525 ft'); // just under 0.1 mi
      expect(Units.imperial.distance(161), '0.1 mi');
      expect(Units.imperial.distance(1609.34), '1.0 mi');
      expect(Units.imperial.distance(20000), '12 mi');
    });

    test('metric: meters under 1 km, then kilometres', () {
      expect(Units.metric.distance(0), '0 m');
      expect(Units.metric.distance(30), '30 m');
      expect(Units.metric.distance(999.4), '999 m');
      expect(Units.metric.distance(1000), '1.0 km');
      expect(Units.metric.distance(1609.34), '1.6 km');
      expect(Units.metric.distance(20000), '20 km');
    });

    test('precise shows two decimals for the long unit', () {
      expect(Units.imperial.distance(1609.344, precise: true), '1.00 mi');
      expect(Units.metric.distance(1609.344, precise: true), '1.61 km');
      expect(Units.metric.distance(350, precise: true), '350 m');
    });

    test('bad values never throw', () {
      expect(Units.metric.distance(double.nan), '--');
      expect(Units.imperial.distance(double.infinity), '--');
      expect(Units.metric.distance(-5), '0 m');
    });
  });

  group('distance (yards)', () {
    test('imperial keeps the yd / mi style', () {
      expect(Units.imperial.distanceYards(842.4), '842 yd');
      expect(Units.imperial.distanceYards(4.26), '4.3 yd');
      expect(Units.imperial.distanceYards(1760 * 2.345), '2.35 mi');
      expect(Units.imperial.distanceYards(1760 * 12.34), '12.3 mi');
    });

    test('metric shows meters / kilometres', () {
      expect(Units.metric.distanceYards(100), '91 m');
      expect(Units.metric.distanceYards(1760), '1.6 km');
    });

    test('PinDirectionsMath delegates and defaults to imperial', () {
      expect(PinDirectionsMath.formatDistance(842.4), '842 yd');
      expect(PinDirectionsMath.formatDistance(842.4, Units.metric), '770 m');
    });
  });

  group('elevation', () {
    test('feet vs meters', () {
      expect(Units.imperial.elevation(100), '328 ft');
      expect(Units.imperial.elevation(0), '0 ft');
      expect(Units.metric.elevation(100), '100 m');
      expect(Units.metric.elevation(-12.4), '-12 m');
    });

    test('route helpers default to imperial and accept units', () {
      expect(formatRouteDistance(1609.34), '1.0 mi');
      expect(formatRouteElevation(100), '328 ft');
      expect(formatRouteDistance(1609.34, Units.metric), '1.6 km');
      expect(formatRouteElevation(100, Units.metric), '100 m');
    });
  });

  group('speed', () {
    test('mph vs km/h', () {
      expect(Units.imperial.speedFromMph(11), '11 mph');
      expect(Units.metric.speedFromMph(11), '18 km/h');
      expect(Units.metric.speedFromMph(0), '0 km/h');
      expect(Units.metric.speedValueFromMph(10), closeTo(16.09, 0.01));
    });

    test('values from Open-Meteo km/h round-trip', () {
      // 17.7 km/h is stored as 11.0 mph.
      expect(Units.metric.speedFromMph(17.7 * 0.621371), '18 km/h');
    });
  });

  group('temperature', () {
    test('from °F', () {
      expect(Units.imperial.temperatureFromF(32), '32°F');
      expect(Units.metric.temperatureFromF(32), '0°C');
      expect(Units.metric.temperatureFromF(212), '100°C');
      expect(Units.metric.temperatureFromF(-40), '-40°C');
      expect(Units.metric.temperatureFromF(14), '-10°C');
    });

    test('from °C', () {
      expect(Units.metric.temperatureFromC(21), '21°C');
      expect(Units.imperial.temperatureFromC(0), '32°F');
      expect(Units.imperial.temperatureFromC(100), '212°F');
    });

    test('independent of the measurement system', () {
      final metricF = Units.metric.withTemperature(TemperatureUnit.fahrenheit);
      expect(metricF.temperatureFromF(32), '32°F');
      expect(metricF.speedFromMph(11), '18 km/h');
      final imperialC = Units.imperial.withTemperature(TemperatureUnit.celsius);
      expect(imperialC.temperatureFromF(32), '0°C');
      expect(imperialC.speedFromMph(11), '11 mph');
    });

    test('a tiny negative value never prints -0', () {
      expect(Units.metric.temperatureFromF(31.9), '0°C');
    });
  });

  group('precipitation', () {
    test('inches vs millimetres', () {
      expect(Units.imperial.precipitationFromInches(0.06), '0.06 in');
      expect(Units.metric.precipitationFromInches(0.06), '1.5 mm');
      expect(Units.metric.precipitationFromInches(0), '0.0 mm');
      expect(Units.imperial.precipitationNumberFromInches(0.2), '0.20');
      expect(Units.metric.precipitationNumberFromInches(0.2), '5.1');
    });
  });

  group('pressure', () {
    test('inHg vs hPa', () {
      expect(Units.imperial.pressureFromInHg(29.92), '29.92 inHg');
      expect(Units.metric.pressureFromInHg(29.92), '1013 hPa');
      // Open-Meteo 996 hPa is stored as 29.41 inHg.
      expect(Units.metric.pressureFromInHg(996 * 0.02953), '996 hPa');
    });
  });

  group('pace', () {
    test('min/km vs min/mi', () {
      expect(Units.metric.paceFromMinPerKm(6.0), '6:00 /km');
      expect(Units.imperial.paceFromMinPerKm(6.0), '9:39 /mi');
      expect(Units.metric.paceFromMinPerKm(5.999), '6:00 /km'); // no 5:60
      expect(Units.metric.paceFromMinPerKm(null), '-- /km');
      expect(Units.imperial.paceFromMinPerKm(double.infinity), '-- /mi');
    });
  });

  test('labels', () {
    expect(Units.imperial.speedUnit, 'mph');
    expect(Units.metric.speedUnit, 'km/h');
    expect(Units.metric.pressureUnit, 'hPa');
    expect(Units.imperial.precipitationUnit, 'in');
    expect(Units.metric.elevationUnit, 'm');
    expect(Units.imperial.temperatureUnit, '°F');
  });
}
