import 'dart:math' as math;
import 'dart:ui' show VoidCallback;

import '../../models/camping_trip.dart';
import '../../models/gpx_route.dart';
import '../../models/hike_track.dart';
import '../../models/poi.dart';
import '../startup_camera_controller.dart' show LatLonPoint;
import 'camping_storage_service.dart' show haversineDistanceMeters;

/// Map actions a camping trip can hand to the main map.
enum CampingTripMapAction { showOnMap, planRoute, dropWaypoint }

class CampingTripMapRequest {
  final CampingTripMapAction action;
  final CampingTrip trip;

  /// Waypoint type to start the editor with for [CampingTripMapAction.dropWaypoint].
  final String? waypointTypeId;

  const CampingTripMapRequest(this.action, this.trip, {this.waypointTypeId});
}

/// What the main map offers a camping trip screen.
class CampingTripMapHooks {
  final void Function(CampingTripMapRequest request) onAction;
  final Future<GpxRoute?> Function()? onImportGpx;

  /// The main map's current centre.
  final Future<LatLonPoint?> Function()? mapCenter;

  /// The user's location as the main map shows it, when known.
  final LatLonPoint? Function()? userLocation;

  /// Called after the trip screen saves a new My Camp.
  final VoidCallback? onMyCampsChanged;

  const CampingTripMapHooks({
    required this.onAction,
    this.onImportGpx,
    this.mapCenter,
    this.userLocation,
    this.onMyCampsChanged,
  });
}

/// Returns the items for [ids] in that order, skipping ids that no longer
/// exist (a deleted route or waypoint never breaks the trip).
List<T> resolveCampingLinks<T>(
  Iterable<String> ids,
  Iterable<T> all,
  String Function(T) idOf,
) {
  final byId = {for (final x in all) idOf(x): x};
  return [for (final id in ids) ?byId[id]];
}

/// Length of a route along its segments, in metres.
double campingRouteLength(GpxRoute route) {
  var total = 0.0;
  for (final s in route.segments) {
    for (var i = 1; i < s.length; i++) {
      total += _haversine(s[i - 1].lat, s[i - 1].lon, s[i].lat, s[i].lon);
    }
  }
  return total;
}

double _haversine(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371000.0;
  final dLat = (lat2 - lat1) * math.pi / 180;
  final dLon = (lon2 - lon1) * math.pi / 180;
  final a =
      math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * math.pi / 180) *
          math.cos(lat2 * math.pi / 180) *
          math.sin(dLon / 2) *
          math.sin(dLon / 2);
  return 2 * r * math.asin(math.sqrt(a.clamp(0.0, 1.0)));
}

/// One camp marker on the map; nights at the same spot share a marker.
class CampingMapCamp {
  final String name;
  final double lat;
  final double lon;
  final List<int> nights;
  const CampingMapCamp(this.name, this.lat, this.lon, this.nights);

  String get label => 'N${nights.join(',')} $name';
}

/// Everything a trip draws on the map, with missing links left out.
class CampingTripMapContent {
  final CampingTrip trip;
  final List<CampingMapCamp> camps;
  final List<GpxRoute> routes;
  final List<HikeTrack> hikes;
  final List<Poi> waypoints;

  CampingTripMapContent._(
    this.trip,
    this.camps,
    this.routes,
    this.hikes,
    this.waypoints,
  );

  factory CampingTripMapContent.of(
    CampingTrip trip, {
    Iterable<GpxRoute> routes = const [],
    Iterable<HikeTrack> hikes = const [],
    Iterable<Poi> waypoints = const [],
  }) {
    final camps = <String, CampingMapCamp>{};
    for (final n in trip.nights) {
      final key = '${n.lat.toStringAsFixed(5)},${n.lon.toStringAsFixed(5)}';
      camps
          .putIfAbsent(key, () => CampingMapCamp(n.campName, n.lat, n.lon, []))
          .nights
          .add(n.nightNumber);
    }
    final routeIds = campingIdList([
      ...trip.routeIds,
      for (final d in trip.days) ...d.routeIds,
    ]);
    final hikeIds = campingIdList([
      ...trip.hikeIds,
      for (final d in trip.days) ...d.hikeIds,
    ]);
    return CampingTripMapContent._(
      trip,
      camps.values.toList(),
      resolveCampingLinks(routeIds, routes, (r) => r.id),
      resolveCampingLinks(hikeIds, hikes, (h) => h.id),
      resolveCampingLinks(trip.waypointIds, waypoints, (p) => p.id),
    );
  }

  List<(double, double)> get coords => [
    for (final c in camps) (c.lat, c.lon),
    for (final r in routes)
      for (final p in r.points) (p.lat, p.lon),
    for (final h in hikes)
      for (final p in h.points) (p.lat, p.lon),
    for (final w in waypoints) (w.latitude, w.longitude),
  ];

  bool get isEmpty => coords.isEmpty;

  String get summary {
    String part(int n, String one, String many) => '$n ${n == 1 ? one : many}';
    final lines = routes.length + hikes.length;
    final parts = [
      if (camps.isNotEmpty) part(camps.length, 'camp', 'camps'),
      if (lines > 0) part(lines, 'route', 'routes'),
      if (waypoints.isNotEmpty) part(waypoints.length, 'waypoint', 'waypoints'),
    ];
    return parts.isEmpty ? 'Nothing to show yet' : parts.join(' · ');
  }
}

/// Label for a trip waypoint on the map.
String campingWaypointLabel(Poi w) => w.displayName == w.waypointType.label
    ? w.displayName
    : '${w.displayName} (${w.waypointType.label})';

/// Label for a trip camp on the map.
String campingCampLabel(CampingMapCamp c) =>
    c.nights.length > 1 ? '${c.name} · N${c.nights.join(',')}' : c.name;

/// Labels for the trip's camps and waypoints, in the order of [c.camps] and
/// [c.waypoints]. A label that repeats the name of a marker within
/// [nearMeters] is left empty; camp labels win over waypoint labels.
({List<String> camps, List<String> waypoints}) campingMapLabels(
  CampingTripMapContent c, {
  double nearMeters = 250,
}) {
  final kept = <(String, double, double)>[];
  String keep(String name, String label, double lat, double lon) {
    final key = name.trim().toLowerCase();
    for (final (k, la, lo) in kept) {
      if (k == key && haversineDistanceMeters(la, lo, lat, lon) <= nearMeters) {
        return '';
      }
    }
    kept.add((key, lat, lon));
    return label;
  }

  return (
    camps: [
      for (final camp in c.camps)
        keep(camp.name, campingCampLabel(camp), camp.lat, camp.lon),
    ],
    waypoints: [
      for (final w in c.waypoints)
        keep(w.displayName, campingWaypointLabel(w), w.latitude, w.longitude),
    ],
  );
}

/// Whether [trip] has anything to show on the map.
bool campingTripHasMapContent(CampingTrip trip) =>
    trip.nights.isNotEmpty ||
    trip.routeIds.isNotEmpty ||
    trip.hikeIds.isNotEmpty ||
    trip.waypointIds.isNotEmpty;

/// Room above a fitted camping trip for what is drawn over the map there:
/// the Plan Route panel or the drop-waypoint banner.
double campingTripTopClearance({bool planning = false, bool picking = false}) {
  if (planning) return 160;
  if (picking) return 40;
  return 0;
}
