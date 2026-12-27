import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../models/trip.dart';
import 'gpx_route_cubit.dart';
import 'hike_track_cubit.dart';
import '../services/gpx/route_math.dart';
import '../services/off_route_alert.dart';
import '../services/pin_directions_math.dart';
import '../services/trip_service.dart';

/// What Trip Detail / Routes asked the map to do.
enum TripMapAction { placeWaypoint, planRoute, start }

/// A one-shot request for the map screen (consumed once handled).
class TripMapRequest extends Equatable {
  final TripMapAction action;
  final String? tripId;
  final String? tripName;
  final String? routeId;
  final int seq;

  const TripMapRequest({
    required this.action,
    required this.seq,
    this.tripId,
    this.tripName,
    this.routeId,
  });

  @override
  List<Object?> get props => [action, tripId, tripName, routeId, seq];
}

/// A trip waypoint the HUD can point to.
class TripWaypointRef {
  final String id;
  final String name;
  final double lat;
  final double lon;
  const TripWaypointRef(this.id, this.name, this.lat, this.lon);
}

/// Where the HUD is pointing: next trip waypoint, route end or trailhead.
class TripHudTarget extends Equatable {
  final String label;
  final double distanceMeters;
  final double bearingDegrees;
  const TripHudTarget(this.label, this.distanceMeters, this.bearingDegrees);

  @override
  List<Object?> get props => [label, distanceMeters, bearingDegrees];
}

/// A trip (or a bare route) being followed right now.
class ActiveTripSession extends Equatable {
  /// Null when following a route that isn't part of a trip.
  final String? tripId;
  final String name;
  final String? routeId;
  final DateTime startedAt;
  final Set<String> visitedWaypointIds;
  final RouteProgress? progress;
  final TripHudTarget? target;

  const ActiveTripSession({
    required this.name,
    required this.startedAt,
    this.tripId,
    this.routeId,
    this.visitedWaypointIds = const {},
    this.progress,
    this.target,
  });

  ActiveTripSession copyWith({
    Set<String>? visitedWaypointIds,
    RouteProgress? Function()? progress,
    TripHudTarget? Function()? target,
  }) => ActiveTripSession(
    tripId: tripId,
    name: name,
    routeId: routeId,
    startedAt: startedAt,
    visitedWaypointIds: visitedWaypointIds ?? this.visitedWaypointIds,
    progress: progress != null ? progress() : this.progress,
    target: target != null ? target() : this.target,
  );

  @override
  List<Object?> get props => [
    tripId,
    name,
    routeId,
    startedAt,
    visitedWaypointIds,
    progress?.distanceAlongMeters,
    progress?.offRouteMeters,
    target,
  ];
}

class TripSessionState extends Equatable {
  /// Trip shown on the map ("Show on map").
  final Trip? shownTrip;
  final TripMapRequest? request;
  final ActiveTripSession? session;
  final OffRouteStatus offRoute;

  /// The big HUD card was closed: only the small top-right pill shows
  /// until it is tapped. Meaningless without a [session].
  final bool hudCollapsed;

  const TripSessionState({
    this.shownTrip,
    this.request,
    this.session,
    this.offRoute = OffRouteStatus.idle,
    this.hudCollapsed = false,
  });

  /// The big HUD card is on screen.
  bool get showHudCard => session != null && !hudCollapsed;

  /// The small top-right pill is on screen.
  bool get showHudPill => session != null && hudCollapsed;

  /// The one top "Trip preview" pill, only for a plain "Show on map"; an
  /// active session's HUD already says everything it does.
  bool get showTripPreview => shownTrip != null && session == null;

  /// The bottom active-route bar is redundant while a session's HUD runs
  /// and while a trip preview is up (one bar at a time, never two).
  bool get showRouteBar => session == null && shownTrip == null;

  TripSessionState copyWith({
    Trip? Function()? shownTrip,
    TripMapRequest? Function()? request,
    ActiveTripSession? Function()? session,
    OffRouteStatus? offRoute,
    bool? hudCollapsed,
  }) => TripSessionState(
    shownTrip: shownTrip != null ? shownTrip() : this.shownTrip,
    request: request != null ? request() : this.request,
    session: session != null ? session() : this.session,
    offRoute: offRoute ?? this.offRoute,
    hudCollapsed: hudCollapsed ?? this.hudCollapsed,
  );

  @override
  List<Object?> get props => [
    shownTrip,
    request,
    session,
    offRoute,
    hudCollapsed,
  ];
}

/// Connects trips to the map: which trip is shown, one-shot requests from
/// Trip Detail (place waypoint, plan route, start), the active Start Trip /
/// Follow Route session with its HUD numbers, and the off-route alert.
class TripSessionCubit extends Cubit<TripSessionState> {
  final TripService _trips;
  final OffRouteDetector _detector;

  /// Lets ending a session also clear the route it was following.
  final GpxRouteCubit? _gpx;
  int _seq = 0;

  /// A waypoint within this distance counts as reached.
  static const visitRadiusMeters = 30.0;

  TripSessionCubit({
    TripService? trips,
    OffRouteDetector? detector,
    GpxRouteCubit? gpxRoutes,
  }) : _trips = trips ?? TripService(),
       _detector = detector ?? const OffRouteDetector(),
       _gpx = gpxRoutes,
       super(const TripSessionState());

  TripService get trips => _trips;

  // ── Show on map ──────────────────────────────────────────────────────

  Future<void> showOnMap(String tripId) async {
    final trip = await _trips.load(tripId);
    if (isClosed) return;
    emit(state.copyWith(shownTrip: () => trip));
  }

  void hideFromMap() => emit(state.copyWith(shownTrip: () => null));

  bool isShown(String tripId) => state.shownTrip?.id == tripId;

  /// Reload the shown trip after its links changed.
  Future<void> refresh() async {
    final id = state.shownTrip?.id;
    if (id == null) return;
    final trip = await _trips.load(id);
    if (isClosed) return;
    emit(state.copyWith(shownTrip: () => trip));
  }

  // ── Requests for the map ─────────────────────────────────────────────

  TripMapRequest request(TripMapAction action, {Trip? trip, String? routeId}) {
    final r = TripMapRequest(
      action: action,
      seq: ++_seq,
      tripId: trip?.id,
      tripName: trip?.name,
      routeId: routeId,
    );
    emit(state.copyWith(request: () => r));
    return r;
  }

  /// Follow a saved GPX route: the same request the Routes list's
  /// "Follow route" sends, handled by the map's Start Trip / Follow Route
  /// flow. Callers already on the map don't navigate.
  TripMapRequest followRoute(String routeId) =>
      request(TripMapAction.start, routeId: routeId);

  void consumeRequest(int seq) {
    if (state.request?.seq != seq) return;
    emit(state.copyWith(request: () => null));
  }

  // ── Links (keep the shown trip fresh) ────────────────────────────────

  Future<void> attachRoute(String tripId, String routeId) async {
    await _trips.attachRoute(tripId, routeId);
    await refresh();
  }

  Future<void> attachWaypoint(String tripId, String poiId) async {
    await _trips.attachWaypoint(tripId, poiId);
    await refresh();
  }

  Future<void> setWaypointTrips(String poiId, Set<String> tripIds) async {
    await _trips.setWaypointTrips(poiId, tripIds);
    await refresh();
  }

  // ── Start Trip / Follow Route ────────────────────────────────────────

  void beginSession({
    required String name,
    String? tripId,
    String? routeId,
    DateTime? now,
  }) {
    emit(
      state.copyWith(
        session: () => ActiveTripSession(
          tripId: tripId,
          name: name,
          routeId: routeId,
          startedAt: now ?? DateTime.now(),
        ),
        offRoute: OffRouteStatus.idle,
        hudCollapsed: false,
      ),
    );
  }

  /// Leave the trip for good (Finish, Stop, or a discarded hike): ends the
  /// session AND clears everything it put on the map, the trip preview and
  /// the route it was following, so the map is left completely clean.
  Future<void> endSession() async {
    final routeId = state.session?.routeId;
    emit(
      state.copyWith(
        session: () => null,
        shownTrip: () => null,
        offRoute: OffRouteStatus.idle,
        hudCollapsed: false,
      ),
    );
    final gpx = _gpx;
    if (gpx != null &&
        !gpx.isClosed &&
        routeId != null &&
        gpx.state.activeRouteId == routeId) {
      await gpx.clearActive();
    }
  }

  bool _hikeLive = false;

  /// Feed the hike recorder's state. Finishing a hike (the summary opens,
  /// whether it is then saved or discarded) or discarding it mid-hike ends
  /// the session and leaves a clean map. A hike that never started (follow
  /// without recording) is untouched.
  Future<void> onHikeState(HikeTrackState hike) async {
    if (hike is HikeTrackRecording || hike is HikeTrackPaused) {
      _hikeLive = true;
    } else if (hike is HikeTrackStopped) {
      _hikeLive = false;
      if (state.session != null) await endSession();
    } else if (hike is HikeTrackIdle && _hikeLive) {
      _hikeLive = false;
      if (state.session != null) await endSession();
    }
  }

  /// Close the big card into the small top-right pill (the session keeps
  /// running).
  void collapseHud() {
    if (state.session == null || state.hudCollapsed) return;
    emit(state.copyWith(hudCollapsed: true));
  }

  /// Tap the pill: back to the big card.
  void expandHud() {
    if (!state.hudCollapsed) return;
    emit(state.copyWith(hudCollapsed: false));
  }

  /// Feed one GPS fix while a session is active: updates route progress,
  /// the off-route alert, reached waypoints and the HUD's next target.
  void reportPosition(
    double lat,
    double lon, {
    RouteProfile? route,
    List<TripWaypointRef> waypoints = const [],
    ({double lat, double lon})? trailhead,
    DateTime? now,
  }) {
    final s = state.session;
    if (s == null) return;
    final t = now ?? DateTime.now();
    final progress = route?.progressAt(lat, lon);
    final visited = {...s.visitedWaypointIds};
    for (final w in waypoints) {
      final yd = PinDirectionsMath.distanceYards(lat, lon, w.lat, w.lon);
      if (yd * 0.9144 <= visitRadiusMeters) visited.add(w.id);
    }
    final target = nextTarget(
      lat,
      lon,
      route: route,
      waypoints: waypoints,
      visited: visited,
      trailhead: trailhead,
    );
    final offRoute = progress == null
        ? state.offRoute
        : _detector.step(state.offRoute, progress.offRouteMeters, t);
    emit(
      state.copyWith(
        session: () => s.copyWith(
          visitedWaypointIds: visited,
          progress: () => progress,
          target: () => target,
        ),
        offRoute: offRoute,
      ),
    );
  }

  void muteOffRoute() =>
      emit(state.copyWith(offRoute: _detector.mute(state.offRoute)));

  /// Next trip waypoint (in trip order) not yet reached, else the route
  /// end, else the trailhead (where the hike started).
  static TripHudTarget? nextTarget(
    double lat,
    double lon, {
    RouteProfile? route,
    List<TripWaypointRef> waypoints = const [],
    Set<String> visited = const {},
    ({double lat, double lon})? trailhead,
  }) {
    TripHudTarget to(String label, double tLat, double tLon) => TripHudTarget(
      label,
      PinDirectionsMath.distanceYards(lat, lon, tLat, tLon) * 0.9144,
      PinDirectionsMath.bearingDegrees(lat, lon, tLat, tLon),
    );
    for (final w in waypoints) {
      if (!visited.contains(w.id)) return to(w.name, w.lat, w.lon);
    }
    if (route != null && route.points.isNotEmpty) {
      final end = route.points.last;
      return to('Route end', end.lat, end.lon);
    }
    if (trailhead != null) return to('Trailhead', trailhead.lat, trailhead.lon);
    return null;
  }
}
