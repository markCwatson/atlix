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
      expect(forecast.morning.factors.length, 5);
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
      expect(forecast!.overallScore, lessThan(50));
      expect(forecast.rating, anyOf(HuntRating.poor, HuntRating.fair));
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

      expect(find.text('Hunt Movement Forecast'), findsOneWidget);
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
      expect(find.textContaining('not a scientific prediction'), findsOneWidget);
    });
  });
}
