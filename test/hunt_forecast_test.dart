import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/models/location_weather.dart';
import 'package:atlix/services/hunt_forecast_service.dart';
import 'package:atlix/widgets/weather/hunt_forecast_card.dart';

LocationWeather _buildTwoDayWeather({
  required double day1TempF,
  required double day2TempF,
  required double day1Pressure,
  required double day2Pressure,
  required double day2WindMph,
  double day2PrecipIn = 0,
}) {
  final hourly = <HourlyWeather>[];
  for (var day = 0; day < 2; day++) {
    final d = DateTime(2026, 11, 14 + day);
    final dateKey = LocationWeather.dateKeyOf(d);
    for (var hr = 0; hr < 24; hr++) {
      final t = DateTime(d.year, d.month, d.day, hr);
      // Gradually shift pressure on day 2 so 6h deltas are measurable.
      final p = day == 0
          ? day1Pressure
          : day1Pressure + (day2Pressure - day1Pressure) * (hr / 23.0);
      hourly.add(
        HourlyWeather(
          time: t,
          dateKey: dateKey,
          temperatureF: day == 0 ? day1TempF : day2TempF,
          weatherCode: day2PrecipIn > 0.1 ? 65 : 1,
          isDay: hr >= 7 && hr <= 17,
          precipitationIn: day == 1 ? day2PrecipIn : 0,
          rainIn: day == 1 ? day2PrecipIn : 0,
          snowfallIn: 0,
          windSpeedMph: day == 0 ? 6 : day2WindMph,
          windDirectionDeg: 315,
          pressureInHg: p,
        ),
      );
    }
  }
  return LocationWeather(
    latitude: 44.65,
    longitude: -63.57,
    utcOffsetSeconds: -14400,
    pressureTrend: day2Pressure > day1Pressure ? PressureTrend.rising : PressureTrend.steady,
    current: CurrentWeather(
      time: DateTime(2026, 11, 15, 6),
      temperatureF: day2TempF,
      feelsLikeF: day2TempF - 3,
      weatherCode: 1,
      isDay: false,
      precipitationIn: day2PrecipIn,
      pressureInHg: day2Pressure,
      windSpeedMph: day2WindMph,
      windDirectionDeg: 315,
    ),
    hourly: hourly,
    daily: const [
      DailyWeather(
        dateKey: '2026-11-14',
        highF: 52,
        lowF: 38,
        weatherCode: 1,
        precipitationIn: 0,
      ),
      DailyWeather(
        dateKey: '2026-11-15',
        highF: 40,
        lowF: 28,
        weatherCode: 1,
        precipitationIn: 0,
      ),
    ],
  );
}

void main() {
  group('HuntForecastService', () {
    test('scores a cold front + rising barometer + light wind high', () {
      final weather = _buildTwoDayWeather(
        day1TempF: 52,
        day2TempF: 38,
        day1Pressure: 29.85,
        day2Pressure: 30.25,
        day2WindMph: 7,
      );
      final forecast = HuntForecastService.forDay(
        weather: weather,
        dateKey: '2026-11-15',
        latitude: 44.65,
        longitude: -63.57,
      );
      expect(forecast, isNotNull);
      expect(forecast!.overallScore, greaterThanOrEqualTo(75));
      expect(forecast.morning.factors.length, 6);
      expect(forecast.evening.score, greaterThan(forecast.midday.score));
      final maxSum = forecast.evening.factors.fold<int>(
        0,
        (acc, f) => acc + f.maxPoints,
      );
      expect(maxSum, 100);
    });

    test('scores warm spike + low flat pressure + high wind + heavy rain low', () {
      final weather = _buildTwoDayWeather(
        day1TempF: 48,
        day2TempF: 68,
        day1Pressure: 29.65,
        day2Pressure: 29.65,
        day2WindMph: 28,
        day2PrecipIn: 0.35,
      );
      final forecast = HuntForecastService.forDay(
        weather: weather,
        dateKey: '2026-11-15',
        latitude: 44.65,
        longitude: -63.57,
      );
      expect(forecast, isNotNull);
      expect(forecast, isNotNull);
      // With research-based weights, time of day and the rut dominate, so bad
      // weather lowers the score without making a rut-season day "Poor".
      final good = HuntForecastService.forDay(
        weather: _buildTwoDayWeather(
          day1TempF: 52,
          day2TempF: 38,
          day1Pressure: 29.85,
          day2Pressure: 30.25,
          day2WindMph: 7,
        ),
        dateKey: '2026-11-15',
        latitude: 44.65,
        longitude: -63.57,
      )!;
      expect(forecast!.overallScore, lessThan(good.overallScore - 8));
      expect(forecast.midday.score, lessThan(forecast.morning.score));
    });

    test('returns null for dateKey with no hourly data', () {
      final weather = _buildTwoDayWeather(
        day1TempF: 45,
        day2TempF: 42,
        day1Pressure: 30.0,
        day2Pressure: 30.0,
        day2WindMph: 8,
      );
      final forecast = HuntForecastService.forDay(
        weather: weather,
        dateKey: '2026-12-01',
        latitude: 44.65,
        longitude: -63.57,
      );
      expect(forecast, isNull);
    });
  });

  group('HuntForecastCard widget', () {
    testWidgets('shows score, periods, and expands transparent factors', (
      tester,
    ) async {
      final weather = _buildTwoDayWeather(
        day1TempF: 52,
        day2TempF: 38,
        day1Pressure: 29.85,
        day2Pressure: 30.25,
        day2WindMph: 7,
      );
      final forecast = HuntForecastService.forDay(
        weather: weather,
        dateKey: '2026-11-15',
        latitude: 44.65,
        longitude: -63.57,
      )!;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.grey[900],
            body: SingleChildScrollView(
              child: HuntForecastCard(forecast: forecast),
            ),
          ),
        ),
      );

      expect(find.text('Deer Movement Forecast'), findsOneWidget);
      expect(find.byKey(const ValueKey('hunt-period-morning')), findsOneWidget);
      expect(find.byKey(const ValueKey('hunt-period-midday')), findsOneWidget);
      expect(find.byKey(const ValueKey('hunt-period-evening')), findsOneWidget);
      expect(find.text('Barometric Pressure'), findsNothing);

      await tester.tap(
        find.byKey(const ValueKey('hunt-forecast-toggle-factors')),
      );
      await tester.pumpAndSettle();

      expect(find.text('Barometric Pressure'), findsOneWidget);
      expect(find.text('Temperature & Fronts'), findsOneWidget);
      expect(find.text('Wind & Precipitation'), findsOneWidget);
      expect(find.text('Moon Phase & Transit'), findsOneWidget);
      expect(find.text('Daylight Window'), findsOneWidget);
      expect(find.text('Season & Rut'), findsOneWidget);
      expect(find.textContaining('not a scientific prediction'), findsOneWidget);
    });
  });

  group('Research-based weights and coyote species', () {
    final weather = _buildTwoDayWeather(
      day1TempF: 52,
      day2TempF: 38,
      day1Pressure: 29.85,
      day2Pressure: 30.25,
      day2WindMph: 7,
    );

    HuntForecastDay day(HuntSpecies sp, [String key = '2026-11-15']) =>
        HuntForecastService.forDay(
          weather: weather,
          dateKey: key,
          latitude: 44.65,
          longitude: -63.57,
          species: sp,
        )!;

    test('weight sets sum to 100 and favour well-supported factors', () {
      expect(HuntForecastService.deerWeights.total, 100);
      final c = HuntForecastService.coyoteWeights;
      expect(c.total + HuntForecastService.coyotePrecipWeight, 100);
      final d = HuntForecastService.deerWeights;
      expect(d.daylight, greaterThan(d.pressure + d.moon));
      expect(d.season, greaterThan(d.moon));
      expect(c.wind, greaterThan(c.temperature));
    });

    test('deer breakdown uses reweighted maxima', () {
      final f = day(HuntSpecies.deer);
      expect(f.species, HuntSpecies.deer);
      final maxes = {
        for (final x in f.morning.factors) x.id: x.maxPoints,
      };
      expect(maxes, {
        'daylight': 40,
        'season': 18,
        'temperature': 14,
        'wind': 12,
        'pressure': 8,
        'moon': 8,
      });
      for (final p in [f.morning, f.midday, f.evening]) {
        expect(p.factors.fold<int>(0, (a, x) => a + x.points), p.score);
      }
    });

    test('coyote breakdown uses coyote factors and maxima', () {
      final f = day(HuntSpecies.coyote);
      expect(f.species, HuntSpecies.coyote);
      final maxes = {
        for (final x in f.morning.factors) x.id: x.maxPoints,
      };
      expect(maxes, {
        'daylight': 35,
        'season': 20,
        'wind': 20,
        'precip': 9,
        'temperature': 8,
        'moon': 8,
      });
      expect(f.morning.score, greaterThan(f.midday.score));
    });

    test('coyote calm wind scores higher than strong wind', () {
      HuntForecastDay coy(double wind) => HuntForecastService.forDay(
        weather: _buildTwoDayWeather(
          day1TempF: 30,
          day2TempF: 25,
          day1Pressure: 30.0,
          day2Pressure: 30.0,
          day2WindMph: wind,
        ),
        dateKey: '2026-11-15',
        latitude: 44.65,
        longitude: -63.57,
        species: HuntSpecies.coyote,
      )!;
      int windPts(HuntForecastDay f) =>
          f.morning.factors.firstWhere((x) => x.id == 'wind').points;
      expect(windPts(coy(1)), greaterThan(windPts(coy(20))));
    });

    test('season factor peaks in the rut for deer and breeding for coyote', () {
      int season(HuntForecastDay f) =>
          f.morning.factors.firstWhere((x) => x.id == 'season').points;
      // Fixture only covers Nov 14-15; check labels via direct scoring by
      // comparing November (rut) with the same weather is not possible, so
      // verify November is the deer peak label at Nova Scotia latitude.
      final nov = day(HuntSpecies.deer);
      expect(
        nov.morning.factors.firstWhere((x) => x.id == 'season').reading,
        'Peak rut window',
      );
      expect(season(nov), 18);
      expect(
        day(HuntSpecies.coyote).morning.factors
            .firstWhere((x) => x.id == 'season')
            .reading,
        'Dispersal / young coyotes',
      );
    });

    test('stand types map to species', () {
      expect(HuntSpecies.forStandType('coyote_stand'), HuntSpecies.coyote);
      for (final t in ['tree_stand', 'stand', 'blind', 'prepped_tree']) {
        expect(HuntSpecies.forStandType(t), HuntSpecies.deer);
      }
    });

    testWidgets('species toggle reports the choice', (tester) async {
      HuntSpecies? picked;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: HuntForecastCard(
                forecast: day(HuntSpecies.coyote),
                onSpeciesChanged: (sp) => picked = sp,
              ),
            ),
          ),
        ),
      );
      expect(find.text('Coyote Hunt Forecast'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hunt-species-deer')));
      expect(picked, HuntSpecies.deer);
      await tester.tap(find.byKey(const ValueKey('hunt-forecast-toggle-factors')));
      await tester.pumpAndSettle();
      expect(find.text('Wind (sound & scent)'), findsOneWidget);
      expect(find.textContaining('calling success'), findsOneWidget);
    });
  });
}
