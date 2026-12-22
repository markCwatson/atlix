import 'dart:convert';
import 'dart:math' as math;

/// One turn-by-turn step for the car screen (CPManeuver / Android Step).
class CarManeuver {
  /// Mapbox maneuver type: depart, turn, arrive, roundabout, ...
  final String type;

  /// Mapbox modifier: left, slight right, uturn, straight, ... (may be '').
  final String modifier;
  final String instruction;

  /// Road name after the maneuver ('' when unnamed).
  final String road;
  final double distanceMeters;
  final double durationSeconds;
  final double lat;
  final double lon;

  /// Simple symbol key both native sides map to an arrow icon.
  final String symbol;

  const CarManeuver({
    required this.type,
    required this.modifier,
    required this.instruction,
    required this.road,
    required this.distanceMeters,
    required this.durationSeconds,
    required this.lat,
    required this.lon,
    required this.symbol,
  });

  Map<String, dynamic> toJson() => {
    'type': type,
    'modifier': modifier,
    'instruction': instruction,
    'road': road,
    'distanceMeters': distanceMeters,
    'durationSeconds': durationSeconds,
    'lat': lat,
    'lon': lon,
    'symbol': symbol,
  };
}

/// A driving route to a target, plus the off-road final leg.
class CarRoute {
  final String targetId;
  final double distanceMeters;
  final double durationSeconds;
  final List<(double, double)> geometry;
  final List<CarManeuver> maneuvers;

  /// Where the road ends; guidance switches to straight-line from here.
  final double endLat;
  final double endLon;

  /// Straight-line metres from the road end to the target (off-road leg).
  final double offRoadMeters;
  final DateTime fetchedAt;

  const CarRoute({
    required this.targetId,
    required this.distanceMeters,
    required this.durationSeconds,
    required this.geometry,
    required this.maneuvers,
    required this.endLat,
    required this.endLon,
    required this.offRoadMeters,
    required this.fetchedAt,
  });

  Map<String, dynamic> toJson() => {
    'targetId': targetId,
    'distanceMeters': distanceMeters,
    'durationSeconds': durationSeconds,
    'geometry': [
      for (final (lat, lon) in geometry) [lat, lon],
    ],
    'maneuvers': [for (final m in maneuvers) m.toJson()],
    'endLat': endLat,
    'endLon': endLon,
    'offRoadMeters': offRoadMeters,
    'fetchedAt': fetchedAt.toUtc().toIso8601String(),
  };
}

/// Off-road legs shorter than this are treated as arriving by road.
const double kOffRoadThresholdMeters = 50;

/// Mapbox Directions URL (live traffic-aware driving by default, full GeoJSON
/// geometry, turn-by-turn steps).
Uri carDirectionsUri({
  required double fromLat,
  required double fromLon,
  required double toLat,
  required double toLon,
  required String token,
  String profile = 'driving-traffic',
}) => Uri.https(
  'api.mapbox.com',
  '/directions/v5/mapbox/$profile/$fromLon,$fromLat;$toLon,$toLat',
  {
    'geometries': 'geojson',
    'overview': 'full',
    'steps': 'true',
    'alternatives': 'false',
    'access_token': token,
  },
);

/// Arrow key for a Mapbox maneuver type + modifier.
String carManeuverSymbol(String type, String modifier) {
  switch (type) {
    case 'arrive':
      return 'arrive';
    case 'depart':
      return 'straight';
    case 'roundabout':
    case 'rotary':
    case 'roundabout turn':
      return 'roundabout';
  }
  switch (modifier) {
    case 'uturn':
      return 'uturn';
    case 'sharp right':
      return 'sharp_right';
    case 'right':
      return 'right';
    case 'slight right':
      return 'slight_right';
    case 'sharp left':
      return 'sharp_left';
    case 'left':
      return 'left';
    case 'slight left':
      return 'slight_left';
    default:
      return 'straight';
  }
}

/// Parses a Mapbox Directions v5 response into a [CarRoute]. Returns null
/// when there is no usable route (code != Ok, no routes, bad JSON).
CarRoute? parseCarDirections(
  String body, {
  required String targetId,
  required double targetLat,
  required double targetLon,
  DateTime? now,
}) {
  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } catch (_) {
    return null;
  }
  if (decoded is! Map || decoded['code'] != 'Ok') return null;
  final routes = decoded['routes'];
  if (routes is! List || routes.isEmpty || routes.first is! Map) return null;
  final r = routes.first as Map;
  final coords = (r['geometry'] as Map?)?['coordinates'];
  if (coords is! List || coords.isEmpty) return null;
  final geometry = <(double, double)>[
    for (final c in coords)
      if (c is List && c.length >= 2 && c[0] is num && c[1] is num)
        ((c[1] as num).toDouble(), (c[0] as num).toDouble()),
  ];
  if (geometry.isEmpty) return null;
  final maneuvers = <CarManeuver>[];
  for (final leg in (r['legs'] as List? ?? const [])) {
    for (final s in ((leg as Map)['steps'] as List? ?? const [])) {
      final step = s as Map;
      final m = (step['maneuver'] as Map?) ?? const {};
      final loc = m['location'];
      final type = (m['type'] as String?) ?? 'turn';
      final mod = (m['modifier'] as String?) ?? '';
      maneuvers.add(
        CarManeuver(
          type: type,
          modifier: mod,
          instruction: (m['instruction'] as String?) ?? '',
          road: (step['name'] as String?) ?? '',
          distanceMeters: (step['distance'] as num?)?.toDouble() ?? 0,
          durationSeconds: (step['duration'] as num?)?.toDouble() ?? 0,
          lat: loc is List && loc.length >= 2 ? (loc[1] as num).toDouble() : 0,
          lon: loc is List && loc.length >= 2 ? (loc[0] as num).toDouble() : 0,
          symbol: carManeuverSymbol(type, mod),
        ),
      );
    }
  }
  final (endLat, endLon) = geometry.last;
  return CarRoute(
    targetId: targetId,
    distanceMeters: (r['distance'] as num?)?.toDouble() ?? 0,
    durationSeconds: (r['duration'] as num?)?.toDouble() ?? 0,
    geometry: geometry,
    maneuvers: maneuvers,
    endLat: endLat,
    endLon: endLon,
    offRoadMeters: haversineMeters(endLat, endLon, targetLat, targetLon),
    fetchedAt: now ?? DateTime.now(),
  );
}

/// Great-circle distance in metres.
double haversineMeters(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371000.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1), dLon = rad(lon2 - lon1);
  final a =
      math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(rad(lat1)) *
          math.cos(rad(lat2)) *
          math.sin(dLon / 2) *
          math.sin(dLon / 2);
  return 2 * r * math.asin(math.min(1, math.sqrt(a)));
}

/// Initial bearing (0..360, clockwise from north).
double bearingDegrees(double lat1, double lon1, double lat2, double lon2) {
  double rad(double d) => d * math.pi / 180;
  final y = math.sin(rad(lon2 - lon1)) * math.cos(rad(lat2));
  final x =
      math.cos(rad(lat1)) * math.sin(rad(lat2)) -
      math.sin(rad(lat1)) * math.cos(rad(lat2)) * math.cos(rad(lon2 - lon1));
  return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
}

/// 16-point compass label for a bearing ("N", "NNE", ...).
String compassLabel(double bearing) {
  const pts = [
    'N',
    'NNE',
    'NE',
    'ENE',
    'E',
    'ESE',
    'SE',
    'SSE',
    'S',
    'SSW',
    'SW',
    'WSW',
    'W',
    'WNW',
    'NW',
    'NNW',
  ];
  return pts[((bearing % 360) / 22.5).round() % 16];
}

/// Shortest distance in metres from a point to a polyline (equirectangular
/// approximation, fine at road scale). Used to decide when to reroute.
double distanceToPolylineMeters(
  double lat,
  double lon,
  List<(double, double)> line,
) {
  if (line.isEmpty) return double.infinity;
  if (line.length == 1) {
    return haversineMeters(lat, lon, line[0].$1, line[0].$2);
  }
  const r = 6371000.0;
  final k = math.cos(lat * math.pi / 180);
  (double, double) xy((double, double) p) =>
      ((p.$2 - lon) * math.pi / 180 * r * k, (p.$1 - lat) * math.pi / 180 * r);
  var best = double.infinity;
  for (var i = 0; i < line.length - 1; i++) {
    final (ax, ay) = xy(line[i]);
    final (bx, by) = xy(line[i + 1]);
    final dx = bx - ax, dy = by - ay;
    final len2 = dx * dx + dy * dy;
    final t = len2 == 0 ? 0.0 : (-(ax * dx + ay * dy) / len2).clamp(0.0, 1.0);
    final px = ax + t * dx, py = ay + t * dy;
    best = math.min(best, math.sqrt(px * px + py * py));
  }
  return best;
}

/// Off route when farther than this from the route line.
const double kRerouteThresholdMeters = 60;

/// Remaining road + off-road distance (metres) and time (seconds) while
/// maneuver [stepIndex] is ahead, [toStepMeters] away. Mapbox steps start at
/// their maneuver, so the driver is still on step k-1 approaching maneuver k:
///   distance = toStep + sum(steps[k..].distance) + offRoad
///   seconds  = steps[k-1].duration * min(1, toStep / steps[k-1].distance)
///              + sum(steps[k..].duration) + offRoad / 1.4
/// The native car screens (CarPlaySceneDelegate.swift, AtlixCarAppService.kt)
/// use the same formula.
({double meters, double seconds}) carRemaining(
  List<CarManeuver> steps,
  int stepIndex, {
  required double toStepMeters,
  required double offRoadMeters,
}) {
  final k = stepIndex.clamp(0, steps.length);
  var rest = 0.0, restTime = 0.0;
  for (final s in steps.skip(k)) {
    rest += s.distanceMeters;
    restTime += s.durationSeconds;
  }
  var approach = 0.0;
  if (k > 0 && steps[k - 1].distanceMeters > 0) {
    final prev = steps[k - 1];
    approach =
        prev.durationSeconds *
        math.min(1.0, toStepMeters / prev.distanceMeters);
  }
  return (
    meters: toStepMeters + rest + offRoadMeters,
    seconds: approach + restTime + offRoadMeters / kOffRoadSpeedMps,
  );
}

/// Walking-ish speed used for the off-road leg's time estimate.
const double kOffRoadSpeedMps = 1.4;
