import '../../models/camp_target.dart';
import '../../models/poi.dart';

/// Version of the JSON the car screens read. Native code ignores unknown
/// fields, so new optional fields don't need a bump.
const int kCarSnapshotVersion = 1;

/// Max points sent per route line (the car map only needs the shape).
const int kCarMaxRoutePoints = 400;

/// A saved waypoint as the car screen sees it: no notes, photos or AI data.
class CarWaypoint {
  final String id;
  final String name;
  final String typeLabel;

  /// Waypoint type id (e.g. "coyote"), which picks the app's pin glyph.
  final String typeId;
  final double lat;
  final double lon;
  final String colorHex;

  const CarWaypoint({
    required this.id,
    required this.name,
    required this.typeLabel,
    this.typeId = '',
    required this.lat,
    required this.lon,
    required this.colorHex,
  });

  factory CarWaypoint.fromPoi(Poi p) => CarWaypoint(
    id: p.id,
    name: p.displayName,
    typeLabel: p.waypointType.label,
    typeId: p.typeId,
    lat: p.latitude,
    lon: p.longitude,
    colorHex: p.colorHex ?? '#EF6C00',
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'type': typeLabel,
    'typeId': typeId,
    'lat': lat,
    'lon': lon,
    'color': colorHex,
  };

  static CarWaypoint? fromJson(Map<String, dynamic> j) {
    final lat = j['lat'], lon = j['lon'], id = j['id'];
    if (lat is! num || lon is! num || id is! String) return null;
    return CarWaypoint(
      id: id,
      name: (j['name'] as String?) ?? '',
      typeLabel: (j['type'] as String?) ?? '',
      typeId: (j['typeId'] as String?) ?? '',
      lat: lat.toDouble(),
      lon: lon.toDouble(),
      colorHex: (j['color'] as String?) ?? '#EF6C00',
    );
  }
}

/// The Back to Truck / Camp point.
Map<String, dynamic> carCampJson(CampTarget t) => {
  'kind': t.kind.name,
  'label': t.label,
  'lat': t.latitude,
  'lon': t.longitude,
  if (t.poiId != null) 'poiId': t.poiId,
};

enum CarRecordingStatus { idle, recording, paused, stopped }

/// Hike recording state for the car's Start / Stop button.
class CarRecording {
  final CarRecordingStatus status;

  /// Whether Start can run from the car (Pro, location already allowed).
  final bool canStart;
  final double distanceMeters;
  final int durationSeconds;

  const CarRecording({
    this.status = CarRecordingStatus.idle,
    this.canStart = false,
    this.distanceMeters = 0,
    this.durationSeconds = 0,
  });

  Map<String, dynamic> toJson() => {
    'status': status.name,
    'canStart': canStart,
    'distanceMeters': distanceMeters,
    'durationSeconds': durationSeconds,
  };

  static CarRecording fromJson(Map<String, dynamic> j) => CarRecording(
    status: CarRecordingStatus.values.firstWhere(
      (s) => s.name == j['status'],
      orElse: () => CarRecordingStatus.idle,
    ),
    canStart: j['canStart'] == true,
    distanceMeters: (j['distanceMeters'] as num?)?.toDouble() ?? 0,
    durationSeconds: (j['durationSeconds'] as num?)?.toInt() ?? 0,
  );
}

/// A line to draw on the car map (active GPX route or trip route).
class CarRouteLine {
  final String id;
  final String name;
  final List<(double, double)> points;
  const CarRouteLine(this.id, this.name, this.points);

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'points': [
      for (final (lat, lon) in downsample(points, kCarMaxRoutePoints))
        [lat, lon],
    ],
  };
}

/// Evenly thins [points] to at most [max], always keeping the last point.
List<T> downsample<T>(List<T> points, int max) {
  if (points.length <= max || max < 2) return points;
  final step = (points.length - 1) / (max - 1);
  return [for (var i = 0; i < max; i++) points[(i * step).round()]];
}

/// Everything the car screens show, sent over the bridge and saved by the
/// native side so CarPlay / Android Auto can start without the phone UI.
/// It never carries the Mapbox token: native reads that from its own build
/// config (iOS MBXAccessToken, Android string resource).
class CarSnapshot {
  final List<CarWaypoint> waypoints;
  final Map<String, dynamic>? camp;
  final CarRecording recording;
  final List<CarRouteLine> routes;
  final String? activeTripName;
  final bool metric;
  final DateTime generatedAt;

  const CarSnapshot({
    required this.waypoints,
    required this.recording,
    required this.metric,
    required this.generatedAt,
    this.camp,
    this.routes = const [],
    this.activeTripName,
  });

  Map<String, dynamic> toJson() => {
    'version': kCarSnapshotVersion,
    'generatedAt': generatedAt.toUtc().toIso8601String(),
    'metric': metric,
    'waypoints': [for (final w in waypoints) w.toJson()],
    'camp': camp,
    'recording': recording.toJson(),
    'routes': [for (final r in routes) r.toJson()],
    if (activeTripName != null) 'activeTrip': activeTripName,
  };
}
