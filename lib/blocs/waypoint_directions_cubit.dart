import 'dart:math' as math;

import 'package:flutter_bloc/flutter_bloc.dart';

import '../services/car/car_directions.dart';
import '../services/car/car_phone_directions.dart';
import '../services/units.dart';
import '../services/waypoint_directions_service.dart';

/// Status of automatic rerouting, shown in the directions banner.
enum WaypointRerouteStatus {
  none,

  /// A reroute request is in flight.
  recalculating,

  /// The last reroute request failed; another will be tried after a backoff.
  failed,
}

/// State for in-app waypoint directions on [MapScreen].
class WaypointDirectionsState {
  final bool active;
  final bool loading;
  final String? targetName;
  final double? targetLat;
  final double? targetLon;
  final WaypointTravelMode mode;
  final WaypointDirectionsRoute? route;
  final int stepIndex;
  final bool pastRoadEnd;
  final bool stepsExpanded;
  final WaypointRerouteStatus rerouteStatus;

  const WaypointDirectionsState({
    this.active = false,
    this.loading = false,
    this.targetName,
    this.targetLat,
    this.targetLon,
    this.mode = WaypointTravelMode.driving,
    this.route,
    this.stepIndex = 0,
    this.pastRoadEnd = false,
    this.stepsExpanded = false,
    this.rerouteStatus = WaypointRerouteStatus.none,
  });

  static const idle = WaypointDirectionsState();

  WaypointDirectionsState copyWith({
    bool? active,
    bool? loading,
    String? targetName,
    double? targetLat,
    double? targetLon,
    WaypointTravelMode? mode,
    WaypointDirectionsRoute? route,
    bool clearRoute = false,
    int? stepIndex,
    bool? pastRoadEnd,
    bool? stepsExpanded,
    WaypointRerouteStatus? rerouteStatus,
  }) => WaypointDirectionsState(
    active: active ?? this.active,
    loading: loading ?? this.loading,
    targetName: targetName ?? this.targetName,
    targetLat: targetLat ?? this.targetLat,
    targetLon: targetLon ?? this.targetLon,
    mode: mode ?? this.mode,
    route: clearRoute ? null : (route ?? this.route),
    stepIndex: stepIndex ?? this.stepIndex,
    pastRoadEnd: pastRoadEnd ?? this.pastRoadEnd,
    stepsExpanded: stepsExpanded ?? this.stepsExpanded,
    rerouteStatus: rerouteStatus ?? this.rerouteStatus,
  );
}

/// Consecutive off-route fixes required before rerouting.
const int kOffRouteFixesBeforeReroute = 3;

/// Consecutive fixes heading against the route required before rerouting.
const int kWrongWayFixesBeforeReroute = 3;

/// Heading this far (degrees) or more from the route direction is wrong-way.
const double kWrongWayAngleDeg = 120;

/// Minimum movement between fixes (metres) to trust a computed heading.
const double kWrongWayMinMoveMeters = 5;

/// Along-route progress lost (metres) over [kWrongWayWindow] that counts as
/// driving back along the route.
const double kWrongWayAlongDropMeters = 30;

/// Window over which decreasing along-route progress is measured.
const Duration kWrongWayWindow = Duration(seconds: 10);

/// Retry delays after reroute attempts while still off route (seconds).
const List<int> kRerouteBackoffSeconds = [5, 10, 20, 40, 60];

/// Minimum gap between two successful reroutes (seconds).
const int kMinSecondsBetweenReroutes = 15;

class _Fix {
  final double lat, lon, along;
  final DateTime at;
  const _Fix(this.lat, this.lon, this.along, this.at);
}

/// Manages active in-app waypoint directions, maneuver advancement, and
/// off-route / wrong-way rerouting.
class WaypointDirectionsCubit extends Cubit<WaypointDirectionsState> {
  final WaypointDirectionsService _service;
  final bool _ownsService;
  int _seq = 0;
  bool _rerouteInFlight = false;
  DateTime _nextRerouteAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _backoffIndex = 0;
  int _offRouteFixes = 0;
  int _wrongWayFixes = 0;
  final List<_Fix> _recent = [];

  /// Shared with the car bridge so CarPlay / Android Auto follow the phone's
  /// directions. Defaults to [CarPhoneDirections.instance].
  final CarPhoneDirections _car;

  WaypointDirectionsCubit({
    WaypointDirectionsService? service,
    CarPhoneDirections? carDirections,
  }) : _service = service ?? WaypointDirectionsService(),
       _ownsService = service == null,
       _car = carDirections ?? CarPhoneDirections.instance,
       super(WaypointDirectionsState.idle) {
    _car.addEndFromCarListener(_onEndedFromCar);
  }

  void _publishToCar() {
    final lat = state.targetLat, lon = state.targetLon;
    if (!state.active || lat == null || lon == null) return;
    _car.publish(
      CarPhoneDirectionsTarget(
        name: state.targetName ?? 'Waypoint',
        lat: lat,
        lon: lon,
        mode: state.mode.name,
      ),
    );
  }

  /// The driver ended navigation on the car screen: end the phone's too.
  void _onEndedFromCar() {
    if (isClosed || !state.active) return;
    _seq++;
    _rerouteInFlight = false;
    emit(WaypointDirectionsState.idle);
  }

  void _resetTracking() {
    _rerouteInFlight = false;
    _nextRerouteAt = DateTime.fromMillisecondsSinceEpoch(0);
    _backoffIndex = 0;
    _offRouteFixes = 0;
    _wrongWayFixes = 0;
    _recent.clear();
  }

  Future<void> startDirections({
    required double fromLat,
    required double fromLon,
    required double toLat,
    required double toLon,
    required String targetName,
    WaypointTravelMode mode = WaypointTravelMode.driving,
  }) async {
    final seq = ++_seq;
    _resetTracking();

    emit(
      WaypointDirectionsState(
        active: true,
        loading: true,
        targetName: targetName,
        targetLat: toLat,
        targetLon: toLon,
        mode: mode,
      ),
    );
    _publishToCar();

    final route = await _service.fetchRoute(
      fromLat: fromLat,
      fromLon: fromLon,
      toLat: toLat,
      toLon: toLon,
      targetName: targetName,
      mode: mode,
    );
    if (isClosed || seq != _seq) return;

    emit(
      state.copyWith(
        active: true,
        loading: false,
        route: route,
        stepIndex: 0,
        pastRoadEnd: false,
      ),
    );
  }

  Future<void> switchMode(
    WaypointTravelMode mode, {
    required double fromLat,
    required double fromLon,
  }) async {
    final name = state.targetName;
    final toLat = state.targetLat;
    final toLon = state.targetLon;
    if (!state.active || name == null || toLat == null || toLon == null) return;
    if (mode == state.mode && !state.loading) return;
    await startDirections(
      fromLat: fromLat,
      fromLon: fromLon,
      toLat: toLat,
      toLon: toLon,
      targetName: name,
      mode: mode,
    );
  }

  /// Detects driving against the route direction while still on the route
  /// line (e.g. a U-turn back along the route). Returns true once confirmed
  /// over several fixes.
  bool _updateWrongWay(
    double lat,
    double lon,
    RouteProjection proj,
    DateTime now,
  ) {
    final onLine = proj.distanceMeters <= kRerouteThresholdMeters;
    var wrongHeading = false;
    if (_recent.isNotEmpty) {
      final prev = _recent.last;
      final moved = haversineMeters(prev.lat, prev.lon, lat, lon);
      if (moved >= kWrongWayMinMoveMeters) {
        final heading = bearingDegrees(prev.lat, prev.lon, lat, lon);
        wrongHeading =
            onLine &&
            bearingDifferenceDeg(heading, proj.segmentBearingDeg) >=
                kWrongWayAngleDeg;
        _wrongWayFixes = wrongHeading ? _wrongWayFixes + 1 : 0;
      }
    }
    if (onLine) {
      _recent.add(_Fix(lat, lon, proj.alongMeters, now));
    } else {
      _recent.clear();
      _wrongWayFixes = 0;
    }
    _recent.removeWhere((f) => now.difference(f.at) > kWrongWayWindow * 2);
    // Along-route progress decreasing over about the last 10 s.
    var dropping = false;
    for (final f in _recent) {
      final age = now.difference(f.at);
      if (age >= kWrongWayWindow - const Duration(seconds: 2) &&
          age <= kWrongWayWindow + const Duration(seconds: 5)) {
        if (f.along - proj.alongMeters >= kWrongWayAlongDropMeters) {
          dropping = true;
        }
        break;
      }
    }
    return _wrongWayFixes >= kWrongWayFixesBeforeReroute || dropping;
  }

  /// Advances maneuver progress and triggers rerouting when off-route or
  /// driving the wrong way.
  WaypointGuidanceSnapshot? updatePosition(
    double lat,
    double lon, {
    Units units = Units.imperial,
    DateTime? now,
  }) {
    final route = state.route;
    if (!state.active || route == null) return null;

    final snap = computeWaypointGuidance(
      route: route,
      hereLat: lat,
      hereLon: lon,
      currentStepIndex: state.stepIndex,
      pastRoadEnd: state.pastRoadEnd,
      units: units,
    );

    if (snap.stepIndex != state.stepIndex ||
        snap.pastRoadEnd != state.pastRoadEnd) {
      emit(
        state.copyWith(
          stepIndex: snap.stepIndex,
          pastRoadEnd: snap.pastRoadEnd,
        ),
      );
    }

    final current = now ?? DateTime.now();
    final carRoute = route.carRoute;
    final arrived = snap.phase == WaypointGuidancePhase.arrived;
    var wrongWay = false;
    if (carRoute != null &&
        !route.isStraightLineFallback &&
        !arrived &&
        !snap.pastRoadEnd) {
      final proj = projectOnPolyline(lat, lon, carRoute.geometry);
      wrongWay = _updateWrongWay(lat, lon, proj, current);
    }

    if (snap.needsReroute && !arrived) {
      _offRouteFixes++;
    } else {
      _offRouteFixes = 0;
    }

    final onRouteNow =
        !snap.needsReroute &&
        !wrongWay &&
        carRoute != null &&
        snap.phase == WaypointGuidancePhase.road;
    if (onRouteNow && _wrongWayFixes == 0) {
      _backoffIndex = 0;
      if (state.rerouteStatus == WaypointRerouteStatus.failed &&
          !_rerouteInFlight) {
        emit(state.copyWith(rerouteStatus: WaypointRerouteStatus.none));
      }
    }

    // A straight-line fallback (offline at start) is retried too, so a road
    // route appears once the network is back.
    final fallback = route.isStraightLineFallback;
    final wantsReroute =
        !arrived &&
        !snap.pastRoadEnd &&
        (_offRouteFixes >= kOffRouteFixesBeforeReroute || wrongWay || fallback);

    if (wantsReroute && !_rerouteInFlight && !current.isBefore(_nextRerouteAt)) {
      _reroute(lat, lon, current, quiet: fallback && _offRouteFixes == 0);
    }

    return snap;
  }

  Future<void> _reroute(
    double fromLat,
    double fromLon,
    DateTime now, {
    bool quiet = false,
  }) async {
    final name = state.targetName;
    final toLat = state.targetLat;
    final toLon = state.targetLon;
    if (name == null || toLat == null || toLon == null) return;

    final seq = _seq;
    _rerouteInFlight = true;
    if (!quiet) {
      emit(state.copyWith(rerouteStatus: WaypointRerouteStatus.recalculating));
    }

    var ok = false;
    try {
      final route = await _service.fetchRoute(
        fromLat: fromLat,
        fromLon: fromLon,
        toLat: toLat,
        toLon: toLon,
        targetName: name,
        mode: state.mode,
      );
      if (isClosed || seq != _seq) return;
      if (!route.isStraightLineFallback) {
        ok = true;
        _offRouteFixes = 0;
        _wrongWayFixes = 0;
        _recent.clear();
        _backoffIndex = 0;
        // Keep at least kMinSecondsBetweenReroutes between successful
        // reroutes. Without this, a driver who keeps going the wrong way
        // after a reroute got a new route every ~5 s (route churn). The
        // first reroute after leaving the route is not delayed.
        _nextRerouteAt = now.add(
            const Duration(seconds: kMinSecondsBetweenReroutes),
        );
        emit(
          state.copyWith(
            route: route,
            stepIndex: 0,
            pastRoadEnd: false,
            rerouteStatus: WaypointRerouteStatus.none,
          ),
        );
      }
    } finally {
      if (seq == _seq) {
        _rerouteInFlight = false;
        if (!ok) {
          final delay = kRerouteBackoffSeconds[
              math.min(_backoffIndex, kRerouteBackoffSeconds.length - 1)];
          _backoffIndex++;
          _nextRerouteAt = now.add(Duration(seconds: delay));
          if (!isClosed && !quiet) {
            emit(state.copyWith(rerouteStatus: WaypointRerouteStatus.failed));
          }
        }
      }
    }
  }

  void toggleSteps() {
    if (!state.active) return;
    emit(state.copyWith(stepsExpanded: !state.stepsExpanded));
  }

  void clear() {
    _seq++;
    _resetTracking();
    emit(WaypointDirectionsState.idle);
    _car.publishEnded();
  }

  @override
  Future<void> close() {
    _car.removeEndFromCarListener(_onEndedFromCar);
    // The map screen is going away, so its directions end too.
    if (state.active) _car.publishEnded();
    if (_ownsService) _service.dispose();
    return super.close();
  }
}
