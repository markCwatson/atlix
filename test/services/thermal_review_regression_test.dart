import 'dart:math' as math;

import 'package:atlix/models/location_weather.dart';
import 'package:atlix/services/sky/astronomy_engine.dart';
import 'package:atlix/services/sun_moon_calc.dart';
import 'package:atlix/services/thermals/thermal_dem_service.dart';
import 'package:atlix/services/thermals/thermal_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Plane implements ElevationGridSource {
  @override
  Future<bool> ensureCoverage({
    required double minMx,
    required double maxMx,
    required double minMy,
    required double maxMy,
    required int demZoom,
  }) async => true;

  @override
  double elevationAtMercator(double mx, double my, int demZoom) {
    final m = 40075016.686 * math.cos(45.1 * math.pi / 180.0);
    final east = (mx - lonToMercatorX(-64.3)) * m;
    final north = (latToMercatorY(45.1) - my) * m;
    return 1000 + north * 0.3 + east * 0.1;
  }
}

void main() {
  test('forecast uses the hourly slot matching the location wall clock', () {
    // UTC-4 location; 22:00 UTC is 18:00 at the location.
    final hours = [for (var h = 0; h < 24; h++) h];
    final weather = LocationWeather.fromOpenMeteo({
      'latitude': 45.1,
      'longitude': -64.3,
      'utc_offset_seconds': -4 * 3600,
      'current': {
        'time': '2028-01-10T00:00',
        'temperature_2m': 0,
        'weather_code': 0,
        'wind_speed_10m': 99,
        'wind_direction_10m': 0,
      },
      'hourly': {
        'time': [
          for (final h in hours)
            '2028-01-10T${h.toString().padLeft(2, '0')}:00',
        ],
        'temperature_2m': [for (final _ in hours) 0],
        'weather_code': [for (final _ in hours) 0],
        'wind_speed_10m': [for (final h in hours) h + 1],
        'wind_direction_10m': [for (final _ in hours) 90],
        'cloud_cover': [for (final h in hours) h * 2],
      },
    })!;

    for (final utcHour in [8, 16, 22]) {
      final slice = ThermalWeatherSlice.fromLocationWeather(
        weather,
        DateTime.utc(2028, 1, 10, utcHour, 10),
      );
      final localHour = utcHour - 4;
      expect(slice.cloudCoverPercent, localHour * 2);
      expect(slice.windSpeedKmh, closeTo(localHour + 1, 0.001));
    }
  });

  test('time shortcuts find the next event across UTC date boundaries', () {
    // Hawaii afternoon: UTC has already moved to the next day.
    final hawaiiNow = DateTime.utc(2027, 1, 1, 2);
    final hawaii = ThermalModel.computeTimeShortcuts(
      nowUtc: hawaiiNow,
      lat: 21.3,
      lon: -157.8,
    );
    final dusk = SunMoonCalc.sunTimes(
      DateTime.utc(2026, 12, 31),
      21.3,
      -157.8,
    ).civilDusk!;
    final expectedDusk =
        ((dusk.difference(hawaiiNow).inMinutes / 60.0) * 2).round() / 2.0;
    expect(
      hawaii.where((s) => s.id == 'last_light').map((s) => s.offsetHours),
      [expectedDusk],
    );

    // New Zealand midday: the next dawn is two UTC calendar dates ahead.
    final nzNow = DateTime.utc(2027, 1, 1, 23, 30);
    final nz = ThermalModel.computeTimeShortcuts(
      nowUtc: nzNow,
      lat: -36.8,
      lon: 175.0,
    );
    final dawn = SunMoonCalc.sunTimes(
      DateTime.utc(2027, 1, 3),
      -36.8,
      175.0,
    ).civilDawn!;
    final expectedDawn =
        ((dawn.difference(nzNow).inMinutes / 60.0) * 2).round() / 2.0;
    expect(nz.where((s) => s.id == 'first_light').map((s) => s.offsetHours), [
      expectedDawn,
    ]);

    final sun = AstronomyEngine.bodyPosition(
      body: CelestialBody.sun,
      utc: dusk,
      latDeg: 21.3,
      lonDeg: -157.8,
    );
    expect(sun.horizontal.trueAltitudeDeg, lessThan(0));
  });

  test('grid edges and corners match interior flow on a uniform slope', () async {
    for (final size in [
      [390.0, 844.0],
      [1200.0, 400.0],
    ]) {
      final field = await ThermalFieldBuilder.build(
        camera: const ThermalCamera(
          centerLat: 45.1,
          centerLon: -64.3,
          zoom: 14,
        ),
        viewportWidth: size[0],
        viewportHeight: size[1],
        utcTime: DateTime.utc(2026, 12, 15, 3),
        elevationSource: _Plane(),
        targetCols: 20,
      );
      // Nocturnal flow goes downslope, opposite the uphill gradient (0.1, 0.3).
      final len = math.sqrt(0.1 * 0.1 + 0.3 * 0.3);
      for (var j = 0; j < field.ny; j++) {
        for (var i = 0; i < field.nx; i++) {
          final edge =
              i == 0 || j == 0 || i == field.nx - 1 || j == field.ny - 1;
          if (!edge && !(i == 10 && j == 8)) continue;
          final q = j * field.nx + i;
          final x = field.tx[q];
          final y = field.ty[q];
          final speed = math.sqrt(x * x + y * y);
          expect(speed, greaterThan(0), reason: 'cell $i,$j');
          expect(x / speed, closeTo(-0.1 / len, 0.002), reason: 'cell $i,$j');
          expect(y / speed, closeTo(-0.3 / len, 0.002), reason: 'cell $i,$j');
        }
      }
    }
  });
}
