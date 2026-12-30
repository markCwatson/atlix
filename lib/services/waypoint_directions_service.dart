import 'dart:async';

import 'package:http/http.dart' as http;

import '../config.dart';
import 'car/car_directions.dart';
import 'units.dart';

/// Travel mode for in-app waypoint directions.
enum WaypointTravelMode {
  driving('driving-traffic', 'Drive'),
  walking('walking', 'Walk');

  final String profile;
  final String label;
  const WaypointTravelMode(this.profile, this.label);
}

/// Current phase of in-app waypoint navigation.
enum WaypointGuidancePhase { road, offRoad, arrived }

/// Arrival distance threshold (matches CarPlaySceneDelegate.swift).
const double kArrivalThresholdMeters = 25;

/// Distance at which a maneuver step is considered passed.
const double kManeuverPassThresholdMeters = 30;

/// Distance from road end at which guidance transitions to the off-road leg.
const double kRoadEndThresholdMeters = 40;

/// Road guidance only ends near the road end when within this distance of
/// the final road point (and near the end of the route along it).
const double kRoadEndNearMeters = 100;

/// Builds a Mapbox Directions v5 URI for [mode] (driving or walking).
Uri waypointDirectionsUri({
  required double fromLat,
  required double fromLon,
  required double toLat,
  required double toLon,
  required String token,
  WaypointTravelMode mode = WaypointTravelMode.driving,
}) => Uri.https(
  'api.mapbox.com',
  '/directions/v5/mapbox/${mode.profile}/$fromLon,$fromLat;$toLon,$toLat',
  {
    'geometries': 'geojson',
    'overview': 'full',
    'steps': 'true',
    'alternatives': 'false',
    'access_token': token,
  },
);

/// An active in-app directions route (Mapbox road/trail route or straight-line
/// fallback when offline or outside the road network).
class WaypointDirectionsRoute {
  final String targetName;
  final double targetLat;
  final double targetLon;
  final double originLat;
  final double originLon;
  final WaypointTravelMode mode;
  final CarRoute? carRoute;
  final bool isStraightLineFallback;
  final String? fallbackReason;
  final DateTime fetchedAt;

  const WaypointDirectionsRoute({
    required this.targetName,
    required this.targetLat,
    required this.targetLon,
    required this.originLat,
    required this.originLon,
    required this.mode,
    required this.carRoute,
    required this.isStraightLineFallback,
    this.fallbackReason,
    required this.fetchedAt,
  });

  factory WaypointDirectionsRoute.fromCarRoute(
    CarRoute route, {
    required String targetName,
    required double targetLat,
    required double targetLon,
    required double originLat,
    required double originLon,
    required WaypointTravelMode mode,
  }) => WaypointDirectionsRoute(
    targetName: targetName,
    targetLat: targetLat,
    targetLon: targetLon,
    originLat: originLat,
    originLon: originLon,
    mode: mode,
    carRoute: route,
    isStraightLineFallback: false,
    fetchedAt: route.fetchedAt,
  );

  factory WaypointDirectionsRoute.straightLine({
    required String targetName,
    required double targetLat,
    required double targetLon,
    required double originLat,
    required double originLon,
    required WaypointTravelMode mode,
    String? reason,
    DateTime? now,
  }) => WaypointDirectionsRoute(
    targetName: targetName,
    targetLat: targetLat,
    targetLon: targetLon,
    originLat: originLat,
    originLon: originLon,
    mode: mode,
    carRoute: null,
    isStraightLineFallback: true,
    fallbackReason: reason,
    fetchedAt: now ?? DateTime.now(),
  );

  List<(double, double)> get geometry =>
      carRoute?.geometry ?? [(originLat, originLon), (targetLat, targetLon)];

  List<CarManeuver> get maneuvers => carRoute?.maneuvers ?? const [];

  double get endLat => carRoute?.endLat ?? targetLat;
  double get endLon => carRoute?.endLon ?? targetLon;

  double get offRoadMeters =>
      carRoute?.offRoadMeters ??
      haversineMeters(originLat, originLon, targetLat, targetLon);

  bool get hasOffRoadLeg =>
      !isStraightLineFallback && offRoadMeters > kOffRoadThresholdMeters;

  double get distanceMeters =>
      carRoute != null
          ? carRoute!.distanceMeters +
              (hasOffRoadLeg ? carRoute!.offRoadMeters : 0)
          : haversineMeters(originLat, originLon, targetLat, targetLon);

  double get durationSeconds =>
      carRoute != null
          ? carRoute!.durationSeconds +
              (hasOffRoadLeg ? carRoute!.offRoadMeters / kOffRoadSpeedMps : 0)
          : haversineMeters(originLat, originLon, targetLat, targetLon) /
              kOffRoadSpeedMps;
}

/// Live guidance snapshot computed from the user's position along a route.
class WaypointGuidanceSnapshot {
  final WaypointGuidancePhase phase;
  final int stepIndex;
  final bool pastRoadEnd;
  final String symbol;
  final String instruction;
  final double stepDistanceMeters;
  final double remainingDistanceMeters;
  final double remainingSeconds;
  final double? bearingDeg;
  final bool needsReroute;

  const WaypointGuidanceSnapshot({
    required this.phase,
    required this.stepIndex,
    required this.pastRoadEnd,
    required this.symbol,
    required this.instruction,
    required this.stepDistanceMeters,
    required this.remainingDistanceMeters,
    required this.remainingSeconds,
    this.bearingDeg,
    this.needsReroute = false,
  });
}

/// Computes live turn-by-turn or straight-line off-road guidance using the
/// exact same rules as CarPlaySceneDelegate.swift.
WaypointGuidanceSnapshot computeWaypointGuidance({
  required WaypointDirectionsRoute route,
  required double hereLat,
  required double hereLon,
  required int currentStepIndex,
  required bool pastRoadEnd,
  Units units = Units.imperial,
}) {
  final toTarget = haversineMeters(
    hereLat,
    hereLon,
    route.targetLat,
    route.targetLon,
  );
  if (toTarget < kArrivalThresholdMeters) {
    return WaypointGuidanceSnapshot(
      phase: WaypointGuidancePhase.arrived,
      stepIndex: currentStepIndex,
      pastRoadEnd: true,
      symbol: 'arrive',
      instruction: 'Arrived at ${route.targetName}',
      stepDistanceMeters: 0,
      remainingDistanceMeters: 0,
      remainingSeconds: 0,
    );
  }

  final carRoute = route.carRoute;
  if (carRoute != null && !route.isStraightLineFallback) {
    final maneuvers = carRoute.maneuvers;
    final geometry = carRoute.geometry;
    final proj = projectOnPolyline(hereLat, hereLon, geometry);
    final onRoute = proj.distanceMeters <= kRerouteThresholdMeters;
    var idx = currentStepIndex.clamp(
      0,
      maneuvers.isEmpty ? 0 : maneuvers.length - 1,
    );

    // Advance only by progress along the route: the maneuver must be behind
    // the driver along the route and the driver must be on a later leg.
    // Passing near a maneuver while driving the wrong way, or straight past
    // a turn onto another road, does not advance the step.
    if (onRoute && maneuvers.length > 1) {
      // The depart step is passed as soon as the trip starts.
      if (idx == 0) idx = 1;
      while (idx < maneuvers.length - 1) {
        final m = maneuvers[idx];
        final mp = projectOnPolyline(m.lat, m.lon, geometry);
        final onLaterLeg =
            proj.segmentIndex > mp.segmentIndex ||
            (proj.segmentIndex == mp.segmentIndex &&
                proj.alongMeters >
                    mp.alongMeters + kManeuverPassThresholdMeters);
        if (proj.alongMeters > mp.alongMeters + 5 && onLaterLeg) {
          idx += 1;
        } else {
          break;
        }
      }
      // Step back if the driver went back along the route past an earlier
      // maneuver (e.g. after a U-turn), so the banner shows the turn ahead.
      while (idx > 1) {
        final pp = projectOnPolyline(
          maneuvers[idx - 1].lat,
          maneuvers[idx - 1].lon,
          geometry,
        );
        if (proj.alongMeters < pp.alongMeters - 10 &&
            proj.segmentIndex <= pp.segmentIndex) {
          idx -= 1;
        } else {
          break;
        }
      }
    }

    final toRoadEnd = haversineMeters(
      hereLat,
      hereLon,
      carRoute.endLat,
      carRoute.endLon,
    );
    final routeLength = polylineLengthMeters(geometry);
    // Near the road end only when close to the final road point AND near the
    // end of the route along it, so passing near the end point from another
    // road earlier in the trip does not end road guidance.
    final nearRoadEnd =
        toRoadEnd < kRoadEndNearMeters &&
        proj.alongMeters >= routeLength - kRoadEndNearMeters * 2;
    if (nearRoadEnd) {
      if (carRoute.offRoadMeters <= kOffRoadThresholdMeters) {
        if (toRoadEnd < kRoadEndThresholdMeters && onRoute) {
          return WaypointGuidanceSnapshot(
            phase: WaypointGuidancePhase.arrived,
            stepIndex: idx,
            pastRoadEnd: true,
            symbol: 'arrive',
            instruction: 'Arrived at ${route.targetName}',
            stepDistanceMeters: 0,
            remainingDistanceMeters: 0,
            remainingSeconds: 0,
          );
        }
      } else if (toRoadEnd < kRoadEndThresholdMeters || onRoute) {
        // Transition to straight-line off-road final leg.
        final brg = bearingDegrees(
          hereLat,
          hereLon,
          route.targetLat,
          route.targetLon,
        );
        return WaypointGuidanceSnapshot(
          phase: WaypointGuidancePhase.offRoad,
          stepIndex: idx,
          pastRoadEnd: true,
          symbol: 'compass',
          instruction:
              'Head ${compassLabel(brg)} · ${units.distance(toTarget)} to ${route.targetName}',
          stepDistanceMeters: toTarget,
          remainingDistanceMeters: toTarget,
          remainingSeconds: toTarget / kOffRoadSpeedMps,
          bearingDeg: brg,
        );
      }
    }

    if (maneuvers.isEmpty) {
      return WaypointGuidanceSnapshot(
        phase: WaypointGuidancePhase.road,
        stepIndex: 0,
        pastRoadEnd: false,
        symbol: 'straight',
        instruction: 'Continue to ${route.targetName}',
        stepDistanceMeters: toTarget,
        remainingDistanceMeters: toTarget,
        remainingSeconds: 0,
        needsReroute: !onRoute,
      );
    }

    final step = maneuvers[idx];
    final toStep = haversineMeters(hereLat, hereLon, step.lat, step.lon);
    final rem = carRemaining(
      maneuvers,
      idx,
      toStepMeters: toStep,
      offRoadMeters:
          carRoute.offRoadMeters > kOffRoadThresholdMeters
              ? carRoute.offRoadMeters
              : 0,
    );
    final text = step.instruction.isNotEmpty
        ? step.instruction
        : (step.road.isNotEmpty ? step.road : 'Continue to ${route.targetName}');

    return WaypointGuidanceSnapshot(
      phase: WaypointGuidancePhase.road,
      stepIndex: idx,
      pastRoadEnd: false,
      symbol: step.symbol,
      instruction: text,
      stepDistanceMeters: toStep,
      remainingDistanceMeters: rem.meters,
      remainingSeconds: rem.seconds,
      needsReroute: !onRoute,
    );
  }

  // Straight-line off-road / offline guidance.
  final brg = bearingDegrees(
    hereLat,
    hereLon,
    route.targetLat,
    route.targetLon,
  );
  return WaypointGuidanceSnapshot(
    phase: WaypointGuidancePhase.offRoad,
    stepIndex: currentStepIndex,
    pastRoadEnd: pastRoadEnd,
    symbol: 'compass',
    instruction:
        'Head ${compassLabel(brg)} · ${units.distance(toTarget)} to ${route.targetName}',
    stepDistanceMeters: toTarget,
    remainingDistanceMeters: toTarget,
    remainingSeconds: toTarget / kOffRoadSpeedMps,
    bearingDeg: brg,
  );
}

/// Formats a travel duration in seconds (e.g. "< 1 min", "14 min", "1 hr 12 min").
String formatDirectionsDuration(double seconds) {
  if (seconds <= 0) return '0 min';
  final totalMinutes = (seconds / 60).round();
  if (totalMinutes < 1) return '< 1 min';
  final hours = totalMinutes ~/ 60;
  final mins = totalMinutes % 60;
  if (hours == 0) return '$totalMinutes min';
  if (mins == 0) return '$hours hr';
  return '$hours hr $mins min';
}

/// Formats an estimated arrival time (e.g. "9:42 PM").
String formatDirectionsEta(DateTime now, double remainingSeconds) {
  final eta = now.add(Duration(seconds: remainingSeconds.round().clamp(0, 86400 * 7)));
  final hour12 = eta.hour % 12 == 0 ? 12 : eta.hour % 12;
  final min = eta.minute.toString().padLeft(2, '0');
  final amPm = eta.hour >= 12 ? 'PM' : 'AM';
  return '$hour12:$min $amPm';
}

/// Fetches Mapbox Directions v5 routes for in-app waypoint navigation, with
/// automatic straight-line fallback when offline or outside road coverage.
class WaypointDirectionsService {
  final http.Client _http;
  final String _token;
  final bool _ownsClient;

  WaypointDirectionsService({http.Client? httpClient, String? mapboxToken})
    : _http = httpClient ?? http.Client(),
      _ownsClient = httpClient == null,
      _token = mapboxToken ?? AppConfig.mapboxPublicToken;

  Future<WaypointDirectionsRoute> fetchRoute({
    required double fromLat,
    required double fromLon,
    required double toLat,
    required double toLon,
    required String targetName,
    WaypointTravelMode mode = WaypointTravelMode.driving,
    DateTime? now,
  }) async {
    if (_token.isEmpty) {
      return WaypointDirectionsRoute.straightLine(
        targetName: targetName,
        targetLat: toLat,
        targetLon: toLon,
        originLat: fromLat,
        originLon: fromLon,
        mode: mode,
        reason: 'Direct bearing (offline)',
        now: now,
      );
    }

    final profiles = mode == WaypointTravelMode.driving
        ? const ['driving-traffic', 'driving']
        : [mode.profile];

    try {
      for (final profile in profiles) {
        final uri = carDirectionsUri(
          fromLat: fromLat,
          fromLon: fromLon,
          toLat: toLat,
          toLon: toLon,
          token: _token,
          profile: profile,
        );
        final res = await _http.get(uri).timeout(const Duration(seconds: 12));
        if (res.statusCode == 200) {
          final parsed = parseCarDirections(
            res.body,
            targetId: targetName,
            targetLat: toLat,
            targetLon: toLon,
            now: now,
          );
          if (parsed != null) {
            return WaypointDirectionsRoute.fromCarRoute(
              parsed,
              targetName: targetName,
              targetLat: toLat,
              targetLon: toLon,
              originLat: fromLat,
              originLon: fromLon,
              mode: mode,
            );
          }
        }
      }
      return WaypointDirectionsRoute.straightLine(
        targetName: targetName,
        targetLat: toLat,
        targetLon: toLon,
        originLat: fromLat,
        originLon: fromLon,
        mode: mode,
        reason: 'No road route — showing direct bearing',
        now: now,
      );
    } catch (_) {
      // Never log exception text: http.ClientException includes the URI with access_token.
      return WaypointDirectionsRoute.straightLine(
        targetName: targetName,
        targetLat: toLat,
        targetLon: toLon,
        originLat: fromLat,
        originLon: fromLon,
        mode: mode,
        reason: 'Offline — showing direct bearing',
        now: now,
      );
    }
  }

  void dispose() {
    if (_ownsClient) _http.close();
  }
}

/// Total length of a polyline in metres.
double polylineLengthMeters(List<(double, double)> line) {
  var total = 0.0;
  for (var i = 0; i < line.length - 1; i++) {
    total += haversineMeters(line[i].$1, line[i].$2, line[i + 1].$1, line[i + 1].$2);
  }
  return total;
}
