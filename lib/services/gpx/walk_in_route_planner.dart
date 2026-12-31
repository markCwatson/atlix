import 'package:uuid/uuid.dart';

import '../../models/gpx_route.dart';
import '../../models/poi.dart';
import '../car/car_directions.dart' show haversineMeters;
import '../waypoint_directions_service.dart';
import 'route_math.dart';

/// Result of planning a walk-in route to a stand or waypoint.
class WalkInPlanResult {
  final List<GpxPoint> points;

  /// True when Mapbox walking/trail directions supplied the initial path;
  /// false when built directly through the woods (e.g. offline or no trail).
  final bool usedWalkingDirections;

  final double distanceMeters;
  final double? elevationGainMeters;

  const WalkInPlanResult({
    required this.points,
    required this.usedWalkingDirections,
    required this.distanceMeters,
    this.elevationGainMeters,
  });
}

/// Plans a walk-in route from a starting point (e.g. truck/parking or current
/// GPS fix) to a stand/waypoint.
///
/// Uses Mapbox walking directions where trail/road data exists and appends
/// the final off-trail woods leg straight to the stand. When offline or when
/// no walking route is available, falls back cleanly to a direct woods line
/// that the user can adjust by hand.
class WalkInRoutePlanner {
  static const _uuid = Uuid();

  /// If the walking route already ends within this distance of the stand,
  /// don't append a redundant final point.
  static const double _standSnapMeters = 15.0;

  const WalkInRoutePlanner._();

  static Future<WalkInPlanResult> buildRoute({
    required double fromLat,
    required double fromLon,
    required Poi stand,
    WaypointDirectionsService? directionsService,
  }) async {
    final pts = <GpxPoint>[];
    var usedWalking = false;

    final owned = directionsService == null;
    final svc = directionsService ?? WaypointDirectionsService();
    try {
      final dir = await svc.fetchRoute(
        fromLat: fromLat,
        fromLon: fromLon,
        toLat: stand.latitude,
        toLon: stand.longitude,
        targetName: stand.displayName,
        mode: WaypointTravelMode.walking,
      );
      if (!dir.isStraightLineFallback && dir.geometry.length >= 2) {
        usedWalking = true;
        for (final (lat, lon) in dir.geometry) {
          pts.add(GpxPoint(lat: lat, lon: lon));
        }
      }
    } catch (_) {
      // Offline or directions unavailable: fall back to direct woods line.
    } finally {
      if (owned) svc.dispose();
    }

    if (pts.isEmpty) {
      pts.add(GpxPoint(lat: fromLat, lon: fromLon));
    }

    final last = pts.last;
    final tailDist = haversineMeters(
      last.lat,
      last.lon,
      stand.latitude,
      stand.longitude,
    );
    if (tailDist > _standSnapMeters || pts.length < 2) {
      pts.add(GpxPoint(lat: stand.latitude, lon: stand.longitude));
    }

    final profile = RouteProfile.fromSegments([pts], thresholdMeters: 0);
    return WalkInPlanResult(
      points: pts,
      usedWalkingDirections: usedWalking,
      distanceMeters: profile.totalDistanceMeters,
      elevationGainMeters: profile.hasElevation
          ? profile.elevationGainMeters
          : null,
    );
  }

  /// Builds a saved [GpxRoute] linked to [stand].
  static GpxRoute toStandRoute({
    required Poi stand,
    required List<GpxPoint> points,
    String? name,
    String? id,
    DateTime? now,
  }) {
    final routeName = (name != null && name.trim().isNotEmpty)
        ? name.trim()
        : 'Walk-in: ${stand.displayName}';
    return GpxRoute(
      id: id ?? _uuid.v4(),
      name: routeName,
      description: 'Walk-in route to ${stand.displayName}',
      segments: [List<GpxPoint>.from(points)],
      waypoints: [
        GpxWaypoint(
          lat: stand.latitude,
          lon: stand.longitude,
          name: stand.displayName,
          description: stand.note,
        ),
      ],
      importedAt: now ?? DateTime.now(),
      targetPoiId: stand.id,
      isWalkIn: true,
    );
  }
}
