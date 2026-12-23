import 'dart:convert';

import 'package:http/http.dart' as http;

/// Fetches elevation data from Open-Meteo elevation API.
class ElevationService {
  static const _baseUrl = 'https://api.open-meteo.com/v1/elevation';

  /// Get elevation in meters for a single point. Returns 0 on failure.
  Future<double> getElevationMeters(double lat, double lon) async =>
      await getElevationMetersOrNull(lat, lon) ?? 0;

  /// Elevation in meters for a single point, or null on failure (offline,
  /// timeout, bad response) so callers can tell "unknown" from sea level.
  Future<double?> getElevationMetersOrNull(double lat, double lon) async {
    try {
      final uri = Uri.parse('$_baseUrl?latitude=$lat&longitude=$lon');
      final response = await http.get(uri).timeout(const Duration(seconds: 3));
      if (response.statusCode != 200) return null;

      final json = jsonDecode(response.body) as Map<String, dynamic>;
      final elevList = json['elevation'] as List<dynamic>;
      if (elevList.isEmpty) return null;
      return (elevList.first as num).toDouble();
    } catch (_) {
      return null;
    }
  }

  /// Get elevation in feet for a single point.
  Future<double> getElevationFeet(double lat, double lon) async {
    final meters = await getElevationMeters(lat, lon);
    return meters * 3.28084;
  }

  /// Elevations for two points in feet, or null when the lookup fails
  /// (offline, timeout, bad response) so callers can tell "unknown" from
  /// sea level.
  Future<(double, double)?> getElevationPairFeetOrNull(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) async {
    try {
      final uri = Uri.parse(
        '$_baseUrl?latitude=$lat1,$lat2&longitude=$lon1,$lon2',
      );
      final response = await http.get(uri).timeout(const Duration(seconds: 3));
      if (response.statusCode != 200) return null;

      final json = jsonDecode(response.body) as Map<String, dynamic>;
      final elevList = json['elevation'] as List<dynamic>;
      if (elevList.length < 2) return null;
      final e1 = (elevList[0] as num).toDouble() * 3.28084;
      final e2 = (elevList[1] as num).toDouble() * 3.28084;
      return (e1, e2);
    } catch (_) {
      return null;
    }
  }

  /// Get elevations for two points. Returns (elev1Ft, elev2Ft), or (0, 0)
  /// when the lookup fails.
  Future<(double, double)> getElevationPairFeet(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) async =>
      await getElevationPairFeetOrNull(lat1, lon1, lat2, lon2) ?? (0.0, 0.0);

  /// Batch elevation lookup in meters for a sequence of `(lat, lon)` points.
  /// Downsamples evenly to at most [maxSamples] points to fit a single API
  /// request. Returns null when offline or the lookup fails.
  Future<List<double>?> getElevationsMetersOrNull(
    List<(double, double)> points, {
    int maxSamples = 80,
  }) async {
    if (points.isEmpty) return const [];
    final sampled = sampleTrailPoints(points, maxSamples: maxSamples);
    try {
      final lats = sampled.map((p) => p.$1.toStringAsFixed(5)).join(',');
      final lons = sampled.map((p) => p.$2.toStringAsFixed(5)).join(',');
      final uri = Uri.parse('$_baseUrl?latitude=$lats&longitude=$lons');
      final response = await http.get(uri).timeout(const Duration(seconds: 6));
      if (response.statusCode != 200) return null;
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      final elevList = json['elevation'] as List<dynamic>?;
      if (elevList == null || elevList.length != sampled.length) return null;
      return elevList.map((e) => (e as num).toDouble()).toList(growable: false);
    } catch (_) {
      return null;
    }
  }

  /// Evenly downsamples [points] to at most [maxSamples], preserving start and end.
  static List<(double, double)> sampleTrailPoints(
    List<(double, double)> points, {
    int maxSamples = 80,
  }) {
    if (points.length <= maxSamples || maxSamples < 2) return points;
    final out = <(double, double)>[];
    final last = points.length - 1;
    for (var i = 0; i < maxSamples; i++) {
      final idx = ((i * last) / (maxSamples - 1)).round().clamp(0, last);
      out.add(points[idx]);
    }
    return out;
  }
}
