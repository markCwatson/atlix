import 'dart:convert';

import 'package:atlix/models/hunting_spot.dart';
import 'package:atlix/services/stands/measurement_map_labels.dart';
import 'package:atlix/services/units.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  SpotMeasurement make({
    required String id,
    String? label,
    required List<SpotPoint> points,
    required double meters,
  }) => SpotMeasurement(
    id: id,
    label: label,
    points: points,
    totalMeters: meters,
    createdAt: DateTime.utc(2027, 1, 2),
  );

  test('formatLabel includes name when present and respects metric/imperial units', () {
    final named = make(
      id: 'm1',
      label: 'Bait Pile',
      points: const [SpotPoint(lat: 44.65, lon: -63.57), SpotPoint(lat: 44.651, lon: -63.57)],
      meters: 150.0,
    );
    final unnamed = make(
      id: 'm2',
      label: '   ',
      points: const [SpotPoint(lat: 44.65, lon: -63.57), SpotPoint(lat: 44.651, lon: -63.57)],
      meters: 150.0,
    );

    expect(MeasurementMapLabels.formatLabel(named, Units.metric), 'Bait Pile · 150 m');
    expect(MeasurementMapLabels.formatLabel(unnamed, Units.metric), '150 m');
    expect(
      MeasurementMapLabels.formatLabel(named, Units.imperial),
      'Bait Pile · ${Units.imperial.distance(150.0)}',
    );
    expect(
      MeasurementMapLabels.formatLabel(unnamed, Units.imperial),
      Units.imperial.distance(150.0),
    );
  });

  test('pointAlongPolyline finds true arc-length midpoint on multi-segment line', () {
    final pts = const [
      SpotPoint(lat: 44.6500, lon: -63.5700),
      SpotPoint(lat: 44.6510, lon: -63.5700),
      SpotPoint(lat: 44.6510, lon: -63.5680),
    ];
    final mid = MeasurementMapLabels.pointAlongPolyline(pts, fraction: 0.5);
    expect(mid.lat, closeTo(44.6510, 0.0005));
    expect(mid.lon, greaterThan(-63.5700));
    expect(mid.lon, lessThan(-63.5680));
  });

  test('build staggers overlapping midpoints and buildGeoJson encodes Point features', () {
    final m1 = make(
      id: 'm1',
      label: 'North Lane',
      points: const [
        SpotPoint(lat: 44.6500, lon: -63.5700),
        SpotPoint(lat: 44.6520, lon: -63.5700),
      ],
      meters: 222.0,
    );
    final m2 = make(
      id: 'm2',
      label: 'Ridge Shot',
      points: const [
        SpotPoint(lat: 44.6500, lon: -63.5700),
        SpotPoint(lat: 44.6520, lon: -63.57005),
      ],
      meters: 223.0,
    );

    final labels = MeasurementMapLabels.build([m1, m2], Units.metric);
    expect(labels.length, 2);
    expect(labels[0].lat, closeTo(44.6510, 1e-6));
    // Second label should be staggered away from the first midpoint
    expect((labels[1].lat - labels[0].lat).abs(), greaterThan(0.0001));

    final decoded = jsonDecode(
      MeasurementMapLabels.buildGeoJson([m1, m2], Units.metric),
    ) as Map<String, dynamic>;
    final features = decoded['features'] as List;
    expect(features.length, 2);
    expect(features[0]['properties']['label'], 'North Lane · 222 m');
    expect(features[1]['properties']['label'], 'Ridge Shot · 223 m');
    expect(features[0]['geometry']['type'], 'Point');
  });
}
