import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'car/car_directions.dart';

/// Farthest a road may be from the destination (metres) for a road route
/// plus off-road leg. Beyond this the straight line is shown instead.
const double kMaxRoadSnapMeters = 5000;

/// Per-request timeout. Kept short so the retries and the nearest-road
/// fallback still answer before the car screen's 20 s route timeout.
const Duration kDirectionsTimeout = Duration(seconds: 6);

/// Why directions ended up as a straight line.
enum StraightLineCause {
  /// No network, timeout, or the routing service could not be reached.
  offline,

  /// Online, but no drivable road within [kMaxRoadSnapMeters] of the target.
  noRoadNearby,

  /// Online and a road is near, but no road route connects the two points.
  noRoute,

  /// No Mapbox token in this build.
  noToken,
}

/// Result of a road-route lookup shared by the phone, CarPlay and Android Auto.
class RoadRouteResult {
  final CarRoute? route;
  final StraightLineCause? cause;

  /// True when the destination had to be moved to the nearest road because
  /// the direct request returned NoSegment or NoRoute.
  final bool snappedDestination;

  const RoadRouteResult.route(CarRoute this.route, {this.snappedDestination = false})
    : cause = null;
  const RoadRouteResult.straight(StraightLineCause this.cause)
    : route = null,
      snappedDestination = false;

  bool get isStraightLine => route == null;

  /// Short status for the phone HUD and the car screens.
  String get reason => switch (cause) {
    null => '',
    StraightLineCause.offline => 'Offline — showing direct bearing',
    StraightLineCause.noRoadNearby =>
      'No road within 5 km — showing direct bearing',
    StraightLineCause.noRoute => 'No road route — showing direct bearing',
    StraightLineCause.noToken => 'Directions unavailable — showing direct bearing',
  };

  /// Status code sent to the car screens with a straight-line result.
  String get causeCode => switch (cause) {
    null => '',
    StraightLineCause.offline => 'offline',
    StraightLineCause.noRoadNearby => 'noRoadNearby',
    StraightLineCause.noRoute => 'noRoute',
    StraightLineCause.noToken => 'noToken',
  };
}

/// Mapbox Directions URL. [radiuses] is sent explicitly as unlimited so a
/// destination off the road snaps to the nearest routable road.
Uri roadDirectionsUri({
  required double fromLat,
  required double fromLon,
  required double toLat,
  required double toLon,
  required String token,
  required String profile,
  bool steps = true,
}) => Uri.https(
  'api.mapbox.com',
  '/directions/v5/mapbox/$profile/$fromLon,$fromLat;$toLon,$toLat',
  {
    'geometries': 'geojson',
    'overview': 'full',
    'steps': steps ? 'true' : 'false',
    'alternatives': 'false',
    'radiuses': 'unlimited;unlimited',
    'access_token': token,
  },
);

class _Reply {
  final int? status;
  final String? body;
  final bool networkError;
  const _Reply(this.status, this.body) : networkError = false;
  const _Reply.network()
    : status = null,
      body = null,
      networkError = true;

  String? get code {
    final b = body;
    if (b == null) return null;
    try {
      final j = jsonDecode(b);
      return j is Map ? j['code'] as String? : null;
    } catch (_) {
      return null;
    }
  }

  bool get transient =>
      networkError || (status != null && (status! >= 500 || status == 429));
}

// Keep the whole lookup inside the car screens' 20 s route timeout.
final Object _budgetKey = Object();

Future<_Reply> _get(http.Client client, Uri uri) async {
  try {
    var timeout = kDirectionsTimeout;
    final watch = Zone.current[_budgetKey];
    if (watch is Stopwatch) {
      final left = const Duration(seconds: 18) - watch.elapsed;
      if (left <= Duration.zero) return const _Reply.network();
      if (left < timeout) timeout = left;
    }
    final res = await client.get(uri).timeout(timeout);
    return _Reply(res.statusCode, res.body);
  } catch (_) {
    // Never surface exception text: it can contain the URI with the token.
    return const _Reply.network();
  }
}

/// GET with one retry when the failure is transient (network, timeout, 5xx).
Future<_Reply> _getWithRetry(http.Client client, Uri uri) async {
  final first = await _get(client, uri);
  if (!first.transient) return first;
  return _get(client, uri);
}

/// Nearest routable point to ([lat], [lon]) for [profile]: a route from the
/// point to itself snaps both ends onto the road network.
Future<({double lat, double lon, double distance})?> nearestRoadPoint(
  http.Client client, {
  required double lat,
  required double lon,
  required String token,
  required String profile,
}) async {
  final reply = await _getWithRetry(
    client,
    roadDirectionsUri(
      fromLat: lat,
      fromLon: lon,
      toLat: lat,
      toLon: lon,
      token: token,
      profile: profile,
      steps: false,
    ),
  );
  if (reply.status != 200 || reply.code != 'Ok') return null;
  try {
    final j = jsonDecode(reply.body!) as Map;
    final wps = j['waypoints'];
    if (wps is! List || wps.isEmpty || wps.first is! Map) return null;
    final w = wps.first as Map;
    final loc = w['location'];
    final dist = w['distance'];
    if (loc is! List || loc.length < 2 || dist is! num) return null;
    return (
      lat: (loc[1] as num).toDouble(),
      lon: (loc[0] as num).toDouble(),
      distance: dist.toDouble(),
    );
  } catch (_) {
    return null;
  }
}

/// Road route from the origin to the destination, shared by the phone's
/// in-app directions, CarPlay and Android Auto.
///
/// 1. Ask Directions for [profiles] in order (transient failures retried once).
/// 2. If Mapbox answers NoSegment or NoRoute, find the nearest road point to
///    the destination and route there, keeping the off-road leg to the target.
/// 3. A road more than [kMaxRoadSnapMeters] from the target is treated as no
///    road nearby.
/// 4. Straight line only when offline, or when no road route can be found.
Future<RoadRouteResult> lookupRoadRoute(
  http.Client client, {
  required double fromLat,
  required double fromLon,
  required double toLat,
  required double toLon,
  required String targetId,
  required String token,
  List<String> profiles = const ['driving-traffic', 'driving'],
  DateTime? now,
}) async {
  final watch = Stopwatch()..start();
  return runZoned(
    () => _lookupRoadRoute(
      client,
      fromLat: fromLat,
      fromLon: fromLon,
      toLat: toLat,
      toLon: toLon,
      targetId: targetId,
      token: token,
      profiles: profiles,
      now: now,
    ),
    zoneValues: {_budgetKey: watch},
  );
}

Future<RoadRouteResult> _lookupRoadRoute(
  http.Client client, {
  required double fromLat,
  required double fromLon,
  required double toLat,
  required double toLon,
  required String targetId,
  required String token,
  List<String> profiles = const ['driving-traffic', 'driving'],
  DateTime? now,
}) async {
  if (token.isEmpty) return const RoadRouteResult.straight(StraightLineCause.noToken);
  var sawNoSegment = false;
  var sawNoRoute = false;
  var sawNetwork = false;
  var sawOther = false;

  for (final profile in profiles) {
    final reply = await _getWithRetry(
      client,
      roadDirectionsUri(
        fromLat: fromLat,
        fromLon: fromLon,
        toLat: toLat,
        toLon: toLon,
        token: token,
        profile: profile,
      ),
    );
    if (reply.networkError) {
      sawNetwork = true;
      break; // offline: don't keep trying
    }
    if (reply.status != 200) {
      sawOther = true;
      continue;
    }
    final code = reply.code;
    if (code == 'Ok') {
      final route = parseCarDirections(
        reply.body!,
        targetId: targetId,
        targetLat: toLat,
        targetLon: toLon,
        now: now,
      );
      if (route != null) {
        if (route.offRoadMeters > kMaxRoadSnapMeters) {
          return const RoadRouteResult.straight(StraightLineCause.noRoadNearby);
        }
        return RoadRouteResult.route(route);
      }
      sawOther = true;
      continue;
    }
    if (code == 'NoSegment') {
      sawNoSegment = true;
    } else if (code == 'NoRoute') {
      sawNoRoute = true;
    } else {
      sawOther = true;
    }
  }

  if (sawNetwork) return const RoadRouteResult.straight(StraightLineCause.offline);

  if (sawNoSegment || sawNoRoute) {
    final snapProfile = profiles.contains('walking') && profiles.length == 1
        ? 'walking'
        : 'driving';
    final snap = await nearestRoadPoint(
      client,
      lat: toLat,
      lon: toLon,
      token: token,
      profile: snapProfile,
    );
    if (snap == null) {
      // Lookup itself failed or found nothing: if the point-to-itself says
      // NoSegment there is no road; otherwise report no route.
      return RoadRouteResult.straight(
        sawNoSegment ? StraightLineCause.noRoadNearby : StraightLineCause.noRoute,
      );
    }
    if (snap.distance > kMaxRoadSnapMeters) {
      return const RoadRouteResult.straight(StraightLineCause.noRoadNearby);
    }
    for (final profile in profiles) {
      final reply = await _getWithRetry(
        client,
        roadDirectionsUri(
          fromLat: fromLat,
          fromLon: fromLon,
          toLat: snap.lat,
          toLon: snap.lon,
          token: token,
          profile: profile,
        ),
      );
      if (reply.networkError) {
        return const RoadRouteResult.straight(StraightLineCause.offline);
      }
      if (reply.status == 200 && reply.code == 'Ok') {
        final route = parseCarDirections(
          reply.body!,
          targetId: targetId,
          targetLat: toLat,
          targetLon: toLon,
          now: now,
        );
        if (route != null) {
          if (route.offRoadMeters > kMaxRoadSnapMeters) {
            return const RoadRouteResult.straight(StraightLineCause.noRoadNearby);
          }
          return RoadRouteResult.route(route, snappedDestination: true);
        }
      }
    }
    return const RoadRouteResult.straight(StraightLineCause.noRoute);
  }

  // HTTP errors (bad token, rate limit) are not "offline" but there is no
  // route to show; report them as directions unavailable when not a 5xx.
  if (sawOther && !sawNetwork) {
    return const RoadRouteResult.straight(StraightLineCause.noRoute);
  }
  return const RoadRouteResult.straight(StraightLineCause.offline);
}
