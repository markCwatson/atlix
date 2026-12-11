/// Builds a fake Open-Meteo `/v1/forecast` payload (`timezone=auto`, metric).
Map<String, dynamic> openMeteoFixture({
  String currentTime = '2026-12-11T14:00',
  int days = 7,
  double tempC = 0,
  double Function(int hourIndex)? pressureHpa,
  double Function(int hourIndex)? hourTempC,
  int weatherCode = 3,
  double rainMm = 0,
  double snowCm = 0,
  int utcOffsetSeconds = -14400,
}) {
  final start = DateTime.utc(2026, 12, 11);
  String fmt(DateTime t) => t.toIso8601String().substring(0, 16);
  final n = days * 24;
  return {
    'latitude': 45.36,
    'longitude': -63.28,
    'utc_offset_seconds': utcOffsetSeconds,
    'timezone': 'America/Halifax',
    'current': {
      'time': currentTime,
      'temperature_2m': tempC,
      'apparent_temperature': tempC - 3.5,
      'weather_code': weatherCode,
      'precipitation': 0.5,
      'surface_pressure': 996.0,
      'wind_speed_10m': 17.7, // 11 mph
      'wind_direction_10m': 0,
      'is_day': 1,
    },
    'hourly': {
      'time': [for (var i = 0; i < n; i++) fmt(start.add(Duration(hours: i)))],
      'temperature_2m': [
        for (var i = 0; i < n; i++) hourTempC?.call(i) ?? tempC,
      ],
      'weather_code': [for (var i = 0; i < n; i++) weatherCode],
      'precipitation': [for (var i = 0; i < n; i++) rainMm + snowCm * 10 / 7],
      'rain': [for (var i = 0; i < n; i++) rainMm],
      'snowfall': [for (var i = 0; i < n; i++) snowCm],
      'precipitation_probability': [for (var i = 0; i < n; i++) 40],
      'wind_speed_10m': [for (var i = 0; i < n; i++) 17.7],
      'wind_direction_10m': [for (var i = 0; i < n; i++) 0],
      'surface_pressure': [
        for (var i = 0; i < n; i++) pressureHpa?.call(i) ?? 996.0,
      ],
      'is_day': [
        for (var i = 0; i < n; i++) (i % 24 >= 7 && i % 24 < 17) ? 1 : 0,
      ],
    },
    'daily': {
      'time': [
        for (var d = 0; d < days; d++)
          start.add(Duration(days: d)).toIso8601String().substring(0, 10),
      ],
      'temperature_2m_max': [for (var d = 0; d < days; d++) tempC + 0.5],
      'temperature_2m_min': [for (var d = 0; d < days; d++) tempC - 0.5],
      'weather_code': [for (var d = 0; d < days; d++) weatherCode],
      'precipitation_sum': [for (var d = 0; d < days; d++) 1.524], // 0.06 in
    },
  };
}
