import 'dart:async';
import 'dart:convert';

/// Geometry for drawing ballistics / shot lines in the air in 3D.
///
/// In 2D a shot line is a flat map line. With 3D terrain on, that flat line
/// drapes over the ground, so a shot across a valley follows the valley
/// floor. In 3D the line should instead be the straight line of sight from
/// the shooter's eye (ground + [eyeHeightMeters]) to the target on the
/// ground, spanning the valley.
///
/// The 3D line is a Mapbox elevated line: a GeoJSON source with
/// `lineMetrics` and a `line-z-offset` expression that interpolates an
/// `elevation` array along the line (`line-progress`), referenced to sea
/// level. Mapbox scales sea-referenced elevations by the terrain
/// exaggeration when `line-elevation-ground-scale` is 1, so the endpoints
/// stay on the (exaggerated) ground at any exaggeration.
class ShotLine3d {
  ShotLine3d._();

  /// Shooter eye height above the ground, in metres.
  static const double eyeHeightMeters = 1.5;

  /// Source / layer ids of the elevated shot lines.
  static const String sourceId = 'shot-lines-3d-src';
  static const String layerId = 'shot-lines-3d-layer';

  static const String emptyCollection =
      '{"type":"FeatureCollection","features":[]}';

  /// Whether a shot line is drawn in the air: only in 3D, and only when both
  /// endpoint ground elevations are known. Otherwise the flat 2D line stays.
  static bool liftIn3d({
    required bool is3D,
    required double? shooterGroundM,
    required double? targetGroundM,
  }) =>
      is3D &&
      shooterGroundM != null &&
      targetGroundM != null &&
      shooterGroundM.isFinite &&
      targetGroundM.isFinite;

  /// True ground elevation in metres from a Mapbox terrain query.
  ///
  /// Mapbox `getElevation` returns the terrain height already multiplied by
  /// the terrain exaggeration. Sea-referenced elevated lines with
  /// `line-elevation-ground-scale` 1 are scaled by the exaggeration when
  /// drawn, so they need unexaggerated metres: divide by [exaggeration].
  ///
  /// Returns null when the exaggeration is missing, zero or invalid: the
  /// true height cannot be recovered then, so the caller uses the elevation
  /// service instead.
  static double? trueGroundFromMapQuery(
    double? mapElevationM,
    double? exaggeration,
  ) {
    if (mapElevationM == null || !mapElevationM.isFinite) return null;
    if (exaggeration == null || !exaggeration.isFinite || exaggeration <= 0) {
      return null;
    }
    final value = mapElevationM / exaggeration;
    return value.isFinite ? value : null;
  }

  /// Removes the elevated layer and its source. Each is attempted separately
  /// so a failure removing one does not leave the other behind unnoticed.
  /// Returns false if either could not be removed.
  static Future<bool> removeElevatedLayers({
    required Future<bool> Function(String) layerExists,
    required Future<void> Function(String) removeLayer,
    required Future<bool> Function(String) sourceExists,
    required Future<void> Function(String) removeSource,
  }) async {
    var ok = true;
    try {
      if (await layerExists(layerId)) await removeLayer(layerId);
    } catch (_) {
      ok = false;
    }
    try {
      if (await sourceExists(sourceId)) await removeSource(sourceId);
    } catch (_) {
      ok = false;
    }
    return ok;
  }

  /// Straight line-of-sight heights (metres above sea level) at [samples]
  /// evenly spaced points from the shooter to the target, inclusive.
  ///
  /// The first value is [shooterGroundM] + [eyeHeightMeters]; the last is
  /// [targetGroundM]; the ones between are linearly interpolated.
  static List<double> lineOfSightElevations({
    required double shooterGroundM,
    required double targetGroundM,
    int samples = 2,
    double eyeHeightMeters = ShotLine3d.eyeHeightMeters,
  }) {
    final n = samples < 2 ? 2 : samples;
    final start = shooterGroundM + eyeHeightMeters;
    return <double>[
      for (var i = 0; i < n; i++)
        i == n - 1
            ? targetGroundM
            : start + (targetGroundM - start) * (i / (n - 1)),
    ];
  }

  /// Points evenly spaced along the straight segment from shooter to target
  /// (inclusive), as (lat, lon). Used to sample the terrain under the line.
  static List<(double, double)> interpolatePoints({
    required double sLat,
    required double sLon,
    required double tLat,
    required double tLon,
    int samples = 2,
  }) {
    final n = samples < 2 ? 2 : samples;
    return <(double, double)>[
      for (var i = 0; i < n; i++)
        i == n - 1
            ? (tLat, tLon)
            : (
                sLat + (tLat - sLat) * (i / (n - 1)),
                sLon + (tLon - sLon) * (i / (n - 1)),
              ),
    ];
  }

  /// `line-z-offset` expression: the feature's `elevation` array sampled at
  /// the position along the line, linearly interpolated between samples.
  static List<Object> get zOffsetExpression => <Object>[
    'at-interpolated',
    <Object>[
      '*',
      <Object>['line-progress'],
      <Object>[
        '-',
        <Object>[
          'length',
          <Object>['get', 'elevation'],
        ],
        1,
      ],
    ],
    <Object>['get', 'elevation'],
  ];

  /// One feature per shooter-to-target pair. Repeated shots between the same
  /// points, or a shot also saved on the open hunting spot, draw as one line.
  static List<ShotLine3dFeature> unique(Iterable<ShotLine3dFeature> lines) {
    final seen = <(double, double, double, double)>{};
    final out = <ShotLine3dFeature>[];
    for (final l in lines) {
      if (seen.add((l.sLat, l.sLon, l.tLat, l.tLon))) out.add(l);
    }
    return out;
  }

  /// GeoJSON FeatureCollection of elevated shot lines.
  static String featureCollection(Iterable<ShotLine3dFeature> lines) =>
      jsonEncode(<String, Object>{
        'type': 'FeatureCollection',
        'features': [for (final l in unique(lines)) l.toJson()],
      });
}

/// Runs saved-shot restores one at a time, in the order they were requested.
class ShotLineRestoreQueue {
  Future<void> _tail = Future<void>.value();

  Future<void> run(Future<void> Function() task) {
    final result = _tail.then((_) => task());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }
}

/// One shot line drawn in the air in 3D.
class ShotLine3dFeature {
  const ShotLine3dFeature({
    required this.sLat,
    required this.sLon,
    required this.tLat,
    required this.tLon,
    required this.elevations,
    required this.color,
    required this.width,
  });

  final double sLat;
  final double sLon;
  final double tLat;
  final double tLon;

  /// Heights above sea level along the line, shooter first, target last.
  final List<double> elevations;

  /// CSS colour string, e.g. `#f44336`.
  final String color;
  final double width;

  Map<String, Object> toJson() => <String, Object>{
    'type': 'Feature',
    'properties': <String, Object>{
      'elevation': elevations,
      'color': color,
      'width': width,
    },
    'geometry': <String, Object>{
      'type': 'LineString',
      'coordinates': <List<double>>[
        for (final p in ShotLine3d.interpolatePoints(
          sLat: sLat,
          sLon: sLon,
          tLat: tLat,
          tLon: tLon,
          samples: elevations.length,
        ))
          <double>[p.$2, p.$1],
      ],
    },
  };
}


/// Cached true ground height of one endpoint, for regular shots and for
/// saved shots of a hunting spot.
class ShotLineGround {
  ShotLineGround(this.lat, this.lon);

  final double lat;
  final double lon;
  double? meters;
  bool fromFallback = false;
  DateTime? _failedAt;

  /// Minimum time before asking the elevation service again after a failure.
  static const retryDelay = Duration(seconds: 10);

  /// Whether the rendered terrain should still be queried on a later idle.
  bool get needsMap => meters == null || fromFallback;

  bool canRetryService(DateTime now) {
    final failed = _failedAt;
    return failed == null || now.difference(failed) >= retryDelay;
  }

  Future<void> fill({
    required Future<double?> Function(double lat, double lon) map,
    required Future<double?> Function(double lat, double lon) service,
    DateTime Function()? now,
  }) async {
    if (!needsMap) return;
    final fromMap = await map(lat, lon);
    if (fromMap != null && fromMap.isFinite) {
      meters = fromMap;
      fromFallback = false;
      _failedAt = null;
      return;
    }
    if (meters != null) return;
    final t = (now ?? DateTime.now)();
    if (!canRetryService(t)) return;
    final value = await service(lat, lon);
    if (value != null && value.isFinite) {
      meters = value;
      fromFallback = true;
      _failedAt = null;
    } else {
      _failedAt = t;
    }
  }
}
