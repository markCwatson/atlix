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

  const RoadRouteResult.route(
    CarRoute this.route, {
    this.snappedDestination = false,
  }) : cause = null;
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
    StraightLineCause.noToken =>
      'Directions unavailable — showing direct bearing',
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
  const _Reply.network() : status = null, body = null, networkError = true;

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

final Object _cancelKey = Object();

/// Stops a superseded lookup from starting further requests.
class RoadRouteCancellation {
  bool _cancelled = false;
  final Set<void Function()> _listeners = {};
  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final l in _listeners.toList()) {
      l();
    }
    _listeners.clear();
  }
}

bool _isCancelled() {
  final c = Zone.current[_cancelKey];
  return c is RoadRouteCancellation && c.isCancelled;
}

Duration _timeLeft() {
  final watch = Zone.current[_budgetKey];
  if (watch is Stopwatch) return const Duration(seconds: 18) - watch.elapsed;
  return const Duration(seconds: 18);
}

class _Attempt {
  final Completer<void> _abort = Completer<void>();
  final Completer<_Reply> done = Completer<_Reply>();

  _Attempt(http.Client client, Uri uri) {
    _run(client, uri);
  }

  Future<void> _run(http.Client client, Uri uri) async {
    try {
      final request = http.AbortableRequest(
        'GET',
        uri,
        abortTrigger: _abort.future,
      );
      final streamed = await client.send(request);
      final res = await http.Response.fromStream(streamed);
      if (!done.isCompleted) done.complete(_Reply(res.statusCode, res.body));
    } catch (_) {
      // Never surface exception text: it can contain the URI with the token.
      if (!done.isCompleted) done.complete(const _Reply.network());
    }
  }

  void cancel() {
    if (done.isCompleted) return;
    done.complete(const _Reply.network());
    if (!_abort.isCompleted) _abort.complete();
  }
}

/// GET with one retry when the failure is transient (network, timeout, 429,
/// 5xx). A slow first request stays alive while its retry runs, so a response
/// that takes more than 6 s on a weak rural connection is still used.
Future<_Reply> _getWithRetry(http.Client client, Uri uri) {
  final left = _timeLeft();
  if (_isCancelled() || left <= Duration.zero) {
    return Future.value(const _Reply.network());
  }
  final result = Completer<_Reply>();
  final attempts = <_Attempt>[];
  final c = Zone.current[_cancelKey];
  var active = 0;
  var retried = false;
  _Reply last = const _Reply.network();
  Timer? slow;
  Timer? deadline;
  late void Function() onCancel;

  void finish(_Reply reply) {
    if (result.isCompleted) return;
    slow?.cancel();
    deadline?.cancel();
    if (c is RoadRouteCancellation) c._listeners.remove(onCancel);
    result.complete(reply);
    for (final a in attempts) {
      a.cancel();
    }
  }

  onCancel = () => finish(const _Reply.network());
  if (c is RoadRouteCancellation) c._listeners.add(onCancel);

  void start() {
    active++;
    final a = _Attempt(client, uri);
    attempts.add(a);
    a.done.future.then((reply) {
      active--;
      if (result.isCompleted) return;
      if (!reply.transient) {
        finish(reply);
        return;
      }
      // Prefer reporting a network failure consistently.
      last = reply;
      if (!retried && !_isCancelled() && _timeLeft() > Duration.zero) {
        retried = true;
        slow?.cancel();
        start();
      } else if (active == 0) {
        finish(last);
      }
    });
  }

  start();
  slow = Timer(left < kDirectionsTimeout ? left : kDirectionsTimeout, () {
    if (result.isCompleted || retried) return;
    if (_isCancelled() || _timeLeft() <= Duration.zero) {
      finish(const _Reply.network());
      return;
    }
    retried = true;
    start();
  });
  final total = kDirectionsTimeout * 2;
  deadline = Timer(left < total ? left : total, () => finish(last));
  return result.future;
}

typedef _SnapPoint = ({double lat, double lon, double distance});

/// Nearest routable point to ([lat], [lon]) for [profile]: a route from the
/// point to itself snaps both ends onto the road network.
Future<({double lat, double lon, double distance})?> nearestRoadPoint(
  http.Client client, {
  required double lat,
  required double lon,
  required String token,
  required String profile,
}) async => (await _nearestRoad(
  client,
  lat: lat,
  lon: lon,
  token: token,
  profile: profile,
)).point;

Future<({_SnapPoint? point, bool networkError})> _nearestRoad(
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
  if (reply.networkError || reply.transient) {
    return (point: null, networkError: true);
  }
  if (reply.status != 200 || reply.code != 'Ok') {
    return (point: null, networkError: false);
  }
  try {
    final j = jsonDecode(reply.body!) as Map;
    final wps = j['waypoints'];
    if (wps is! List || wps.isEmpty || wps.first is! Map) {
      return (point: null, networkError: false);
    }
    final w = wps.first as Map;
    final loc = w['location'];
    final dist = w['distance'];
    if (loc is! List || loc.length < 2 || dist is! num) {
      return (point: null, networkError: false);
    }
    return (
      point: (
        lat: (loc[1] as num).toDouble(),
        lon: (loc[0] as num).toDouble(),
        distance: dist.toDouble(),
      ),
      networkError: false,
    );
  } catch (_) {
    return (point: null, networkError: false);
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
  RoadRouteCancellation? cancellation,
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
    zoneValues: {
      _budgetKey: watch,
      _cancelKey: ?cancellation,
    },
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
  if (token.isEmpty) {
    return const RoadRouteResult.straight(StraightLineCause.noToken);
  }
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
    if (reply.status == 429) {
      return const RoadRouteResult.straight(StraightLineCause.noRoute);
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
        if (profile != 'walking' && route.offRoadMeters > kMaxRoadSnapMeters) {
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

  if (sawNetwork) {
    return const RoadRouteResult.straight(StraightLineCause.offline);
  }

  if (sawNoSegment || sawNoRoute) {
    final snapProfile = profiles.contains('walking') && profiles.length == 1
        ? 'walking'
        : 'driving';
    final nearest = await _nearestRoad(
      client,
      lat: toLat,
      lon: toLon,
      token: token,
      profile: snapProfile,
    );
    if (nearest.networkError) {
      return const RoadRouteResult.straight(StraightLineCause.offline);
    }
    final snap = nearest.point;
    if (snap == null) {
      // Lookup itself failed or found nothing: if the point-to-itself says
      // NoSegment there is no road; otherwise report no route.
      return RoadRouteResult.straight(
        sawNoSegment
            ? StraightLineCause.noRoadNearby
            : StraightLineCause.noRoute,
      );
    }
    if (snapProfile != 'walking' && snap.distance > kMaxRoadSnapMeters) {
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
          if (profile != 'walking' &&
              route.offRoadMeters > kMaxRoadSnapMeters) {
            return const RoadRouteResult.straight(
              StraightLineCause.noRoadNearby,
            );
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
