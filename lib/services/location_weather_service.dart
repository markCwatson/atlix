import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/location_weather.dart';

/// Current conditions + 10-day hourly & daily forecast for any spot, from Open-Meteo
/// (free, no API key). Results are cached per ~2 km grid cell for
/// [cacheTtl] so panning the map or re-opening the sheet doesn't spam the
/// API. Returns null when offline or on any error.
class LocationWeatherService {
  static const baseUrl = 'https://api.open-meteo.com/v1/forecast';

  /// Default forecast window (10 days) shown in the weather sheet.
  static const int defaultForecastDays = 10;

  /// Grid cell size (degrees) for the cache key, ~2 km.
  static const double gridDeg = 0.02;
  static const Duration cacheTtl = Duration(minutes: 10);
  static const Duration timeout = Duration(seconds: 5);

  /// Shared instance so the map pill and the sheet share one cache.
  static final LocationWeatherService instance = LocationWeatherService();

  final http.Client? _client;
  final DateTime Function() _clock;
  final Map<String, ({DateTime at, LocationWeather data})> _cache = {};
  final Map<String, Future<LocationWeather?>> _inFlight = {};

  LocationWeatherService({http.Client? client, DateTime Function()? clock})
    : _client = client,
      _clock = clock ?? DateTime.now;

  static String cacheKey(
    double lat,
    double lon, {
    int forecastDays = defaultForecastDays,
  }) =>
      '${(lat / gridDeg).round()}:${(lon / gridDeg).round()}'
      '${forecastDays == defaultForecastDays ? '' : ':d$forecastDays'}';

  static Uri buildUri(
    double lat,
    double lon, {
    int forecastDays = defaultForecastDays,
  }) => Uri.parse(
    '$baseUrl?latitude=${lat.toStringAsFixed(4)}'
    '&longitude=${lon.toStringAsFixed(4)}'
    '&current=temperature_2m,apparent_temperature,weather_code,precipitation,'
    'surface_pressure,wind_speed_10m,wind_direction_10m,is_day'
    '&hourly=temperature_2m,weather_code,precipitation,rain,snowfall,'
    'precipitation_probability,wind_speed_10m,wind_direction_10m,'
    'surface_pressure,cloud_cover,is_day'
    '&daily=temperature_2m_max,temperature_2m_min,weather_code,'
    'precipitation_sum'
    '&forecast_days=$forecastDays&timezone=auto',
  );

  /// Fresh cached weather for the cell containing [lat]/[lon], if any.
  LocationWeather? peek(
    double lat,
    double lon, {
    int forecastDays = defaultForecastDays,
  }) {
    final hit = _cache[cacheKey(lat, lon, forecastDays: forecastDays)];
    if (hit == null) return null;
    if (_clock().difference(hit.at) >= cacheTtl) return null;
    return hit.data;
  }

  /// Fetches (or returns cached) weather. Null when offline / on error.
  /// [forecastDays] is 10 by default; Open-Meteo allows up to 16. Camping
  /// trips ask for 16.
  Future<LocationWeather?> fetch(
    double lat,
    double lon, {
    int forecastDays = defaultForecastDays,
  }) {
    final cached = peek(lat, lon, forecastDays: forecastDays);
    if (cached != null) return Future.value(cached);
    final key = cacheKey(lat, lon, forecastDays: forecastDays);
    return _inFlight[key] ??= _load(lat, lon, key, forecastDays: forecastDays)
        .whenComplete(() {
      // Block body: returning the removed Future would deadlock.
      _inFlight.remove(key);
    });
  }

  Future<LocationWeather?> _load(
    double lat,
    double lon,
    String key, {
    int forecastDays = defaultForecastDays,
  }) async {
    try {
      final uri = buildUri(lat, lon, forecastDays: forecastDays);
      final client = _client;
      final response = await (client != null ? client.get(uri) : http.get(uri))
          .timeout(timeout);
      if (response.statusCode != 200) return null;
      final json = jsonDecode(response.body);
      if (json is! Map<String, dynamic>) return null;
      final data = LocationWeather.fromOpenMeteo(json);
      if (data != null) _cache[key] = (at: _clock(), data: data);
      return data;
    } catch (e) {
      debugPrint('[LocationWeather] fetch failed: $e');
      return null;
    }
  }

  /// Drops all cached entries (tests / pull-to-refresh).
  void clearCache() => _cache.clear();
}
