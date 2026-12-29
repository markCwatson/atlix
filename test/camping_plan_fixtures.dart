import 'package:atlix/models/camping_trip.dart';
import 'package:atlix/models/location_weather.dart';

/// Seven-day forecast starting on [first]. Day [i] has a high of 30 + i °F.
LocationWeather campingForecast(DateTime first, {bool hourly = false}) {
  return LocationWeather(
    latitude: 44.5,
    longitude: -63.5,
    utcOffsetSeconds: -14400,
    pressureTrend: PressureTrend.steady,
    current: CurrentWeather(
      time: DateTime(first.year, first.month, first.day, 12),
      temperatureF: 30,
      feelsLikeF: 28,
      weatherCode: 0,
      isDay: true,
      precipitationIn: 0,
      windSpeedMph: 5,
      windDirectionDeg: 180,
      pressureInHg: 29.92,
    ),
    hourly: [
      if (hourly)
        for (var d = 0; d < 7; d++)
          for (var h = 0; h < 24; h++)
            HourlyWeather(
              time: DateTime(first.year, first.month, first.day + d, h),
              dateKey: campingDateKey(campingAddDays(first, d)),
              temperatureF: (h == 5 ? 10.0 : 20.0) + d,
              weatherCode: 0,
              isDay: h > 7 && h < 17,
              precipitationIn: 0,
              rainIn: 0,
              snowfallIn: 0,
              windSpeedMph: 4,
              windDirectionDeg: 90,
            ),
    ],
    daily: [
      for (var d = 0; d < 7; d++)
        DailyWeather(
          dateKey: campingDateKey(campingAddDays(first, d)),
          highF: 30.0 + d,
          lowF: 15.0 + d,
          weatherCode: 0,
          precipitationIn: d == 3 ? 0.25 : 0,
        ),
    ],
  );
}

CampingTripNight campingNight(String id, int n, {double? lat}) =>
    CampingTripNight(
      id: id,
      nightNumber: n,
      campName: 'Camp $id',
      lat: lat ?? 44.0 + n / 10,
      lon: -63.5,
      campsiteId: 'site-$id',
      sourceLabel: 'My Camp',
    );

CampingTrip campingPlan({DateTime? start, int nights = 3}) => CampingTrip(
  id: 'plan-1',
  name: 'Lake Loop',
  startDate: start,
  nights: [for (var i = 1; i <= nights; i++) campingNight('$i', i)],
  packingList: defaultCampingPackingList(),
  createdAt: DateTime(2026, 12, 1),
  updatedAt: DateTime(2026, 12, 1),
);
