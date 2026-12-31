import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:geolocator/geolocator.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;

import '../../blocs/back_to_camp_cubit.dart';
import '../../blocs/gpx_route_cubit.dart';
import '../../blocs/hike_track_cubit.dart';
import '../../blocs/subscription_cubit.dart';
import '../../blocs/trip_session_cubit.dart';
import '../../blocs/units_cubit.dart';
import '../../config.dart';
import '../../models/poi.dart';
import 'car_config.dart';
import '../road_route_lookup.dart';
import 'car_phone_directions.dart';
import 'car_payloads.dart';

/// Maps the hike cubit state to the car's recording payload.
CarRecording carRecordingFor(HikeTrackState s, {required bool canStart}) {
  if (s is HikeTrackRecording) {
    return CarRecording(
      status: CarRecordingStatus.recording,
      distanceMeters: s.distanceMeters,
      durationSeconds: s.activeDurationSeconds,
      points: [for (final p in s.points) (p.lat, p.lon)],
    );
  }
  if (s is HikeTrackPaused) {
    return CarRecording(
      status: CarRecordingStatus.paused,
      distanceMeters: s.distanceMeters,
      durationSeconds: s.activeDurationSeconds,
      points: [for (final p in s.points) (p.lat, p.lon)],
    );
  }
  if (s is HikeTrackStopped) {
    return const CarRecording(status: CarRecordingStatus.stopped);
  }
  return CarRecording(canStart: canStart);
}

/// Replaces any access_token value in [text] (URIs inside exceptions).
String redactCarSecrets(String text) =>
    text.replaceAll(RegExp(r'access_token=[^&\s#]*'), 'access_token=REDACTED');

/// Debug-only, token-free logging.
void _log(String message) {
  if (kDebugMode) debugPrint('[CarBridge] ${redactCarSecrets(message)}');
}

/// Feeds CarPlay / Android Auto from the app's existing state. Read-only:
/// it reads the saved pins and Back-to target straight from Hive (watching
/// for changes) and listens to the cubits; it only writes through the
/// hike cubit's normal start/stop when the driver taps those buttons.
///
/// Messages to native:
/// - snapshot: the full data (pins, camp, routes, units, recording), sent
///   only when its content changed.
/// - recording: just the recording status, for the per-second hike ticks
///   (sent at most every 5 s while recording).
/// - phoneDirections: the phone's in-app waypoint directions target
///   ({active: true, id, name, lat, lon, mode}) or {active: false} when
///   they end, so the car screen starts / ends the same trip.
///
/// Messages from native:
/// - requestSnapshot, requestRoute, startRecording, stopRecording
/// - requestPhoneDirections: the car screen connected; resend the current
///   phone directions.
/// - carNavigationEnded: the driver ended navigation on the car screen;
///   the phone's directions end too.
class CarBridge {
  final HikeTrackCubit hike;
  final TripSessionCubit trips;
  final GpxRouteCubit gpx;
  final SubscriptionCubit subscription;
  final UnitsCubit units;
  final MethodChannel _channel;
  final CarPhoneDirections phoneDirections;
  final http.Client _http;
  final String _token;
  final Future<LocationPermission> Function() _checkLocationPermission;

  /// The bridge that currently owns the native->Dart handler. A remount
  /// (AppRestarter) starts the new bridge before the old one is disposed, so
  /// only the owner may clear the handler.
  static CarBridge? _owner;

  /// Visible for tests.
  static CarBridge? get owner => _owner;

  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _debounce;
  bool _disposed = false;
  RoadRouteCancellation? _carRouteCancellation;
  final Stopwatch _sinceRecordingPush = Stopwatch();
  String? _lastSnapshot;
  String? _lastRecording;
  bool _canStart = false;

  CarBridge({
    required this.hike,
    required this.trips,
    required this.gpx,
    required this.subscription,
    required this.units,
    MethodChannel? channel,
    CarPhoneDirections? phoneDirections,
    http.Client? client,
    String? mapboxToken,
    Future<LocationPermission> Function()? checkLocationPermission,
  }) : _channel = channel ?? const MethodChannel(CarConfig.channel),
       phoneDirections = phoneDirections ?? CarPhoneDirections.instance,
       _http = client ?? http.Client(),
       _token = mapboxToken ?? AppConfig.mapboxPublicToken,
       _checkLocationPermission =
           checkLocationPermission ?? Geolocator.checkPermission;

  bool get isDisposed => _disposed;

  Future<void> start() async {
    if (_disposed) return;
    _owner = this;
    _channel.setMethodCallHandler(_onCall);
    _subs.add(trips.stream.listen((_) => _schedule()));
    _subs.add(gpx.stream.listen((_) => _schedule()));
    _subs.add(subscription.stream.listen((_) => _schedule()));
    _subs.add(units.stream.listen((_) => _schedule()));
    _subs.add(hike.stream.listen(_onHike));
    phoneDirections.addListener(_onPhoneDirections);
    try {
      final pins = await Hive.openBox<String>('poi_pins');
      if (_disposed) return;
      _subs.add(pins.watch().listen((_) => _schedule()));
      final settings = await Hive.openBox(HiveCampTargetStore.boxName);
      if (_disposed) return;
      _subs.add(
        settings.watch(key: HiveCampTargetStore.key).listen((_) => _schedule()),
      );
    } catch (e) {
      _log('watch failed: ${e.runtimeType}');
    }
    if (_disposed) return;
    _schedule();
    // Directions already running when the bridge (re)starts.
    if (phoneDirections.active) pushPhoneDirections(force: true);
  }

  void dispose() {
    _disposed = true;
    _carRouteCancellation?.cancel();
    _debounce?.cancel();
    _debounce = null;
    for (final s in _subs) {
      s.cancel();
    }
    phoneDirections.removeListener(_onPhoneDirections);
    _subs.clear();
    if (identical(_owner, this)) {
      _channel.setMethodCallHandler(null);
      _owner = null;
    }
  }

  void _onHike(HikeTrackState s) {
    if (_disposed) return;
    if (s is HikeTrackRecording) {
      // Recording ticks every second; the car only needs ~every 5 s, and
      // only the small recording message (no pins/routes).
      if (_sinceRecordingPush.isRunning &&
          _sinceRecordingPush.elapsed < const Duration(seconds: 5)) {
        return;
      }
      _sinceRecordingPush
        ..reset()
        ..start();
      pushRecording();
      return;
    }
    // Status changes (start, pause, stop, save) can change canStart too.
    _sinceRecordingPush
      ..stop()
      ..reset();
    _schedule();
  }

  void _schedule() {
    if (_disposed) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), push);
  }

  Future<List<Poi>> _readPins() async {
    final box = await Hive.openBox<String>('poi_pins');
    final raw = box.get('pins');
    if (raw == null) return [];
    return (jsonDecode(raw) as List)
        .cast<Map<String, dynamic>>()
        .map(Poi.fromJson)
        .toList();
  }

  /// Returns why tracking cannot start from the car, or null if allowed.
  Future<CarStartBlockReason?> startBlockReason() async {
    if (!subscription.isPro) return CarStartBlockReason.proRequired;
    if (hike.state is HikeTrackStopped) return CarStartBlockReason.pendingSave;
    try {
      final p = await _checkLocationPermission();
      if (p != LocationPermission.always &&
          p != LocationPermission.whileInUse) {
        return CarStartBlockReason.locationPermission;
      }
    } catch (_) {
      return CarStartBlockReason.locationPermission;
    }
    return null;
  }

  Future<bool> _canStartFromCar() async {
    final s = hike.state;
    if (s is! HikeTrackIdle && s is! HikeTrackError) return false;
    return (await startBlockReason()) == null;
  }

  /// Builds the current snapshot.
  Future<CarSnapshot> buildSnapshot() async {
    List<Poi> pins = const [];
    try {
      pins = await _readPins();
    } catch (e) {
      _log('pins read failed: ${e.runtimeType}');
    }
    final camp = await const HiveCampTargetStore().load();
    final routes = <CarRouteLine>[];
    final active = gpx.state.activeRoute;
    if (active != null && gpx.state.visible) {
      routes.add(
        CarRouteLine(active.id, active.name, [
          for (final p in active.points) (p.lat, p.lon),
        ]),
      );
    }
    _canStart = await _canStartFromCar();
    return CarSnapshot(
      waypoints: [for (final p in pins) CarWaypoint.fromPoi(p)],
      camp: camp == null ? null : carCampJson(camp),
      recording: carRecordingFor(hike.state, canStart: _canStart),
      routes: routes,
      activeTripName: trips.state.session?.name,
      metric: units.state.isMetric,
      generatedAt: DateTime.now(),
    );
  }

  /// Sends the full snapshot when its content (ignoring the timestamp)
  /// changed since the last send.
  Future<void> push() async {
    if (_disposed) return;
    try {
      final snap = await buildSnapshot();
      if (_disposed) return;
      final json = snap.toJson();
      final key = jsonEncode({...json, 'generatedAt': null});
      if (key == _lastSnapshot) return;
      await _channel.invokeMethod('snapshot', jsonEncode(json));
      _lastSnapshot = key;
      _lastRecording = jsonEncode(snap.recording.toJson());
    } on MissingPluginException {
      // Native side not registered (tests, unsupported platform).
    } catch (e) {
      _log('push failed: ${e.runtimeType}');
    }
  }

  /// Sends only the recording status (hike ticks).
  Future<void> pushRecording() async {
    if (_disposed) return;
    final json = jsonEncode(
      carRecordingFor(hike.state, canStart: _canStart).toJson(),
    );
    if (json == _lastRecording) return;
    try {
      await _channel.invokeMethod('recording', json);
      _lastRecording = json;
    } on MissingPluginException {
      // Native side not registered.
    } catch (e) {
      _log('recording push failed: ${e.runtimeType}');
    }
  }

  String? _lastPhoneDirections;

  void _onPhoneDirections() {
    pushPhoneDirections();
  }

  /// Sends the phone's current directions state to the car screen. Skips a
  /// repeat of the same payload unless [force] (native asked again).
  Future<void> pushPhoneDirections({bool force = false}) async {
    if (_disposed) return;
    final t = phoneDirections.target;
    final json = jsonEncode(
      t == null ? CarPhoneDirectionsTarget.inactiveJson : t.toJson(),
    );
    if (!force && json == _lastPhoneDirections) return;
    // Nothing active and nothing ever sent: the car has nothing to end.
    if (!force && t == null && _lastPhoneDirections == null) return;
    try {
      await _channel.invokeMethod('phoneDirections', json);
      _lastPhoneDirections = json;
    } on MissingPluginException {
      // Native side not registered (tests, unsupported platform).
    } catch (e) {
      _log('phone directions push failed: ${e.runtimeType}');
    }
  }

  /// Mapbox Directions for the car, via the shared road-route lookup
  /// (retry once, nearest-road fallback for off-road destinations).
  /// Returns route JSON, or a straight-line status JSON
  /// ({"straightLine": true, "cause": ..., "reason": ...}) when no road
  /// route can be shown, or null for bad arguments.
  Future<String?> fetchRoute(Object? args) => _fetchRoute(args);

  Future<String?> _fetchRoute(
    Object? args, {
    RoadRouteCancellation? cancellation,
  }) async {
    if (args is! Map) return null;
    double? d(String k) {
      final v = args[k];
      return v is num && v.isFinite ? v.toDouble() : null;
    }

    final fromLat = d('fromLat'), fromLon = d('fromLon');
    final toLat = d('toLat'), toLon = d('toLon');
    if (fromLat == null || fromLon == null || toLat == null || toLon == null) {
      return null;
    }
    final targetId = args['targetId'];
    final tid = targetId is String ? targetId : '';
    final result = await lookupRoadRoute(
      _http,
      fromLat: fromLat,
      fromLon: fromLon,
      toLat: toLat,
      toLon: toLon,
      targetId: tid,
      token: _token,
      cancellation: cancellation,
    );
    final route = result.route;
    if (route != null) {
      return jsonEncode({
        ...route.toJson(),
        // Native caches use this to reject a route to an older truck, camp
        // or moved waypoint that has the same target id.
        'targetLat': toLat,
        'targetLon': toLon,
      });
    }
    _log('directions: straight line (${result.causeCode})');
    return jsonEncode({
      'targetId': tid,
      'straightLine': true,
      'cause': result.causeCode,
      'reason': result.reason,
    });
  }

  Future<dynamic> _onCall(MethodCall call) async {
    if (_disposed) return null;
    switch (call.method) {
      case 'requestSnapshot':
        _lastSnapshot = null; // native asked: always resend
        await push();
        return true;
      case 'requestRoute':
        // The car screens only use the latest request.
        _carRouteCancellation?.cancel();
        final cancellation = RoadRouteCancellation();
        _carRouteCancellation = cancellation;
        try {
          return await _fetchRoute(call.arguments, cancellation: cancellation);
        } finally {
          if (identical(_carRouteCancellation, cancellation)) {
            _carRouteCancellation = null;
          }
        }
      case 'cancelRoute':
        _carRouteCancellation?.cancel();
        _carRouteCancellation = null;
        return true;
      case 'requestPhoneDirections':
        await pushPhoneDirections(force: true);
        return true;
      case 'carNavigationEnded':
        phoneDirections.endFromCar();
        return true;
      case 'startRecording':
        final current = hike.state;
        if (current is HikeTrackRecording || current is HikeTrackPaused) {
          await pushRecording();
          return const {'ok': true, 'code': 'already_recording'};
        }
        final reason = await startBlockReason();
        if (reason != null) {
          return {
            'ok': false,
            'code': reason.code,
            'message': reason.message,
          };
        }
        await hike.start(tripId: trips.state.session?.tripId);
        final s = hike.state;
        await pushRecording();
        _schedule();
        if (s is HikeTrackRecording) {
          return const {'ok': true, 'code': 'started'};
        }
        if (s is HikeTrackError) {
          return {
            'ok': false,
            'code': 'start_failed',
            'message': s.message,
          };
        }
        return const {
          'ok': false,
          'code': 'start_failed',
          'message': 'Could not start tracking.',
        };
      case 'stopRecording':
        final s = hike.state;
        if (s is HikeTrackRecording || s is HikeTrackPaused) {
          hike.stop();
          await pushRecording();
          _schedule();
          return const {'ok': true, 'code': 'stopped'};
        }
        await pushRecording();
        return const {
          'ok': false,
          'code': 'not_recording',
          'message': 'No track is currently recording.',
        };
    }
    throw MissingPluginException(call.method);
  }
}

/// Starts [CarBridge] under the app's cubits when [enabled]
/// (default [CarConfig.enabled]).
class CarBridgeHost extends StatefulWidget {
  final Widget child;

  /// Overridable for tests; production uses the CARPLAY_ENABLED define.
  final bool enabled;

  const CarBridgeHost({
    super.key,
    required this.child,
    this.enabled = CarConfig.enabled,
  });

  @override
  State<CarBridgeHost> createState() => _CarBridgeHostState();
}

class _CarBridgeHostState extends State<CarBridgeHost> {
  CarBridge? _bridge;

  @override
  void initState() {
    super.initState();
    if (!widget.enabled) return;
    _bridge = CarBridge(
      hike: context.read<HikeTrackCubit>(),
      trips: context.read<TripSessionCubit>(),
      gpx: context.read<GpxRouteCubit>(),
      subscription: context.read<SubscriptionCubit>(),
      units: context.read<UnitsCubit>(),
    )..start();
  }

  @override
  void dispose() {
    _bridge?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
