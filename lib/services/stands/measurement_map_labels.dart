import 'dart:convert';
import 'dart:math' as math;

import '../../models/hunting_spot.dart';
import '../units.dart';

/// A single positioned label for a saved measurement line on the map.
class MeasurementMapLabel {
  final String measurementId;
  final String text;
  final double lat;
  final double lon;

  const MeasurementMapLabel({
    required this.measurementId,
    required this.text,
    required this.lat,
    required this.lon,
  });
}

/// Formats and positions map overlay labels for [SpotMeasurement] lines
/// (matching the ballistics line-label overlay style, using the user's
/// metric/imperial unit setting, and staggering close midpoints so multiple
/// lines radiating from a stand stay readable).
class MeasurementMapLabels {
  MeasurementMapLabels._();

  static const _fractions = [0.50, 0.62, 0.38, 0.72, 0.28];
  static const _closeDegSq = 0.00018 * 0.00018;

  /// Formats [measurement]'s distance in [units], prefixing its custom name
  /// when it has one (e.g. "Bait Pile · 142 yd" or "142 yd").
  static String formatLabel(SpotMeasurement measurement, Units units) {
    final dist = units.distance(measurement.totalMeters);
    final name = measurement.label?.trim();
    if (name != null && name.isNotEmpty) {
      return '$name · $dist';
    }
    return dist;
  }

  /// Returns the point at [fraction] (0..1) along the arc length of [points].
  static ({double lat, double lon}) pointAlongPolyline(
    List<SpotPoint> points, {
    double fraction = 0.5,
  }) {
    assert(points.length >= 2);
    final f = fraction.clamp(0.0, 1.0);
    if (points.length == 2) {
      return (
        lat: points[0].lat + (points[1].lat - points[0].lat) * f,
        lon: points[0].lon + (points[1].lon - points[0].lon) * f,
      );
    }
    final segLens = <double>[];
    var total = 0.0;
    for (var i = 0; i < points.length - 1; i++) {
      final a = points[i];
      final b = points[i + 1];
      final d = _haversineMeters(a.lat, a.lon, b.lat, b.lon);
      segLens.add(d);
      total += d;
    }
    if (total <= 0) {
      return (lat: points.first.lat, lon: points.first.lon);
    }
    final target = total * f;
    var acc = 0.0;
    for (var i = 0; i < segLens.length; i++) {
      final seg = segLens[i];
      if (acc + seg >= target && seg > 0) {
        final t = ((target - acc) / seg).clamp(0.0, 1.0);
        final a = points[i];
        final b = points[i + 1];
        return (
          lat: a.lat + (b.lat - a.lat) * t,
          lon: a.lon + (b.lon - a.lon) * t,
        );
      }
      acc += seg;
    }
    return (lat: points.last.lat, lon: points.last.lon);
  }

  /// Computes positioned labels for [measurements], staggering anchor
  /// positions along each polyline when two midpoints would sit on top of
  /// each other.
  static List<MeasurementMapLabel> build(
    Iterable<SpotMeasurement> measurements,
    Units units,
  ) {
    final placed = <MeasurementMapLabel>[];
    for (final m in measurements) {
      if (m.points.length < 2) continue;
      var best = pointAlongPolyline(m.points, fraction: _fractions.first);
      for (final f in _fractions) {
        final cand = pointAlongPolyline(m.points, fraction: f);
        final crowded = placed.any((p) {
          final dLat = p.lat - cand.lat;
          final dLon = p.lon - cand.lon;
          return (dLat * dLat + dLon * dLon) < _closeDegSq;
        });
        best = cand;
        if (!crowded) break;
      }
      placed.add(
        MeasurementMapLabel(
          measurementId: m.id,
          text: formatLabel(m, units),
          lat: best.lat,
          lon: best.lon,
        ),
      );
    }
    return placed;
  }

  /// Encodes positioned labels as a GeoJSON Point FeatureCollection for a
  /// Mapbox SymbolLayer.
  static String buildGeoJson(
    Iterable<SpotMeasurement> measurements,
    Units units,
  ) {
    final labels = build(measurements, units);
    return jsonEncode({
      'type': 'FeatureCollection',
      'features': [
        for (final l in labels)
          {
            'type': 'Feature',
            'properties': {'id': l.measurementId, 'label': l.text},
            'geometry': {
              'type': 'Point',
              'coordinates': [l.lon, l.lat],
            },
          },
      ],
    });
  }

  static double _haversineMeters(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const r = 6371000.0;
    final dLat = _rad(lat2 - lat1);
    final dLon = _rad(lon2 - lon1);
    final a =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_rad(lat1)) *
            math.cos(_rad(lat2)) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  static double _rad(double deg) => deg * math.pi / 180.0;
}
