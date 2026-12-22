import 'dart:math' as math;

import 'package:flutter_bloc/flutter_bloc.dart';

import '../services/car/car_directions.dart';
import '../services/car/car_phone_directions.dart';
import '../services/units.dart';
import '../services/waypoint_directions_service.dart';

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
  );
}

/// Manages active in-app waypoint directions, maneuver advancement, and
/// throttled off-route rerouting.
class WaypointDirectionsCubit extends Cubit<WaypointDirectionsState> {
  final WaypointDirectionsService _service;
  final bool _ownsService;
  int _seq = 0;
  bool _rerouteInFlight = false;
  DateTime _nextRerouteAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _rerouteBackoffSeconds = 15;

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

  Future<void> startDirections({
    required double fromLat,
    required double fromLon,
    required double toLat,
    required double toLon,
    required String targetName,
    WaypointTravelMode mode = WaypointTravelMode.driving,
  }) async {
    final seq = ++_seq;
    _rerouteInFlight = false;
    _nextRerouteAt = DateTime.fromMillisecondsSinceEpoch(0);
    _rerouteBackoffSeconds = 15;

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

  /// Advances maneuver progress and triggers throttled rerouting when off-route.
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
    if (!snap.needsReroute &&
        route.carRoute != null &&
        distanceToPolylineMeters(lat, lon, route.carRoute!.geometry) <=
            kRerouteThresholdMeters) {
      _rerouteBackoffSeconds = 15;
    }

    if (snap.needsReroute &&
        !snap.pastRoadEnd &&
        !_rerouteInFlight &&
        !current.isBefore(_nextRerouteAt)) {
      _reroute(lat, lon, current);
    }

    return snap;
  }

  Future<void> _reroute(double fromLat, double fromLon, DateTime now) async {
    final name = state.targetName;
    final toLat = state.targetLat;
    final toLon = state.targetLon;
    if (name == null || toLat == null || toLon == null) return;

    final seq = _seq;
    _rerouteInFlight = true;
    _nextRerouteAt = now.add(Duration(seconds: _rerouteBackoffSeconds));
    _rerouteBackoffSeconds = math.min(_rerouteBackoffSeconds * 2, 300);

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
        emit(state.copyWith(route: route, stepIndex: 0, pastRoadEnd: false));
      }
    } finally {
      _rerouteInFlight = false;
    }
  }

  void toggleSteps() {
    if (!state.active) return;
    emit(state.copyWith(stepsExpanded: !state.stepsExpanded));
  }

  void clear() {
    _seq++;
    _rerouteInFlight = false;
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
