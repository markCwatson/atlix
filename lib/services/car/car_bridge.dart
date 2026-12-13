import 'dart:async';
import 'dart:convert';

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
import 'car_directions.dart';
import 'car_payloads.dart';

/// Maps the hike cubit state to the car's recording payload.
CarRecording carRecordingFor(HikeTrackState s, {required bool canStart}) {
  if (s is HikeTrackRecording) {
    return CarRecording(
      status: CarRecordingStatus.recording,
      distanceMeters: s.distanceMeters,
      durationSeconds: s.activeDurationSeconds,
    );
  }
  if (s is HikeTrackPaused) {
    return CarRecording(
      status: CarRecordingStatus.paused,
      distanceMeters: s.distanceMeters,
      durationSeconds: s.activeDurationSeconds,
    );
  }
  if (s is HikeTrackStopped) {
    return const CarRecording(status: CarRecordingStatus.stopped);
  }
  return CarRecording(canStart: canStart);
}

/// Feeds CarPlay / Android Auto from the app's existing state. Read-only:
/// it reads the saved pins and Back-to target straight from Hive (watching
/// for changes) and listens to the cubits; it only writes through the
/// hike cubit's normal start/stop when the driver taps those buttons.
class CarBridge {
  final HikeTrackCubit hike;
  final TripSessionCubit trips;
  final GpxRouteCubit gpx;
  final SubscriptionCubit subscription;
  final UnitsCubit units;
  final MethodChannel _channel;
  final http.Client _http;

  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _debounce;
  DateTime _lastRecordingPush = DateTime.fromMillisecondsSinceEpoch(0);

  CarBridge({
    required this.hike,
    required this.trips,
    required this.gpx,
    required this.subscription,
    required this.units,
    MethodChannel? channel,
    http.Client? client,
  }) : _channel = channel ?? const MethodChannel(CarConfig.channel),
       _http = client ?? http.Client();

  Future<void> start() async {
    _channel.setMethodCallHandler(_onCall);
    _subs.add(trips.stream.listen((_) => _schedule()));
    _subs.add(gpx.stream.listen((_) => _schedule()));
    _subs.add(subscription.stream.listen((_) => _schedule()));
    _subs.add(units.stream.listen((_) => _schedule()));
    _subs.add(
      hike.stream.listen((s) {
        // Recording ticks every second; the car only needs ~every 5 s.
        final now = DateTime.now();
        final ticking = s is HikeTrackRecording;
        if (!ticking || now.difference(_lastRecordingPush).inSeconds >= 5) {
          _lastRecordingPush = now;
          _schedule();
        }
      }),
    );
    try {
      final pins = await Hive.openBox<String>('poi_pins');
      _subs.add(pins.watch().listen((_) => _schedule()));
      final settings = await Hive.openBox(HiveCampTargetStore.boxName);
      _subs.add(
        settings.watch(key: HiveCampTargetStore.key).listen((_) => _schedule()),
      );
    } catch (e) {
      debugPrint('[CarBridge] watch failed: $e');
    }
    _schedule();
  }

  void dispose() {
    _debounce?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _channel.setMethodCallHandler(null);
  }

  void _schedule() {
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

  Future<bool> _canStartFromCar() async {
    if (!subscription.isPro) return false;
    final s = hike.state;
    if (s is! HikeTrackIdle && s is! HikeTrackError) return false;
    try {
      final p = await Geolocator.checkPermission();
      return p == LocationPermission.always ||
          p == LocationPermission.whileInUse;
    } catch (_) {
      return false;
    }
  }

  /// Builds the current snapshot.
  Future<CarSnapshot> buildSnapshot() async {
    List<Poi> pins = const [];
    try {
      pins = await _readPins();
    } catch (e) {
      debugPrint('[CarBridge] pins read failed: $e');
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
    return CarSnapshot(
      waypoints: [for (final p in pins) CarWaypoint.fromPoi(p)],
      camp: camp == null ? null : carCampJson(camp),
      recording: carRecordingFor(
        hike.state,
        canStart: await _canStartFromCar(),
      ),
      routes: routes,
      activeTripName: trips.state.session?.name,
      metric: units.state.isMetric,
      mapboxToken: AppConfig.mapboxPublicToken,
      generatedAt: DateTime.now(),
    );
  }

  Future<void> push() async {
    try {
      final snap = await buildSnapshot();
      await _channel.invokeMethod('snapshot', jsonEncode(snap.toJson()));
    } on MissingPluginException {
      // Native side not registered (tests, unsupported platform).
    } catch (e) {
      debugPrint('[CarBridge] push failed: $e');
    }
  }

  Future<String?> fetchRoute(Map<dynamic, dynamic> a) async {
    double d(String k) => (a[k] as num).toDouble();
    final toLat = d('toLat'), toLon = d('toLon');
    final uri = carDirectionsUri(
      fromLat: d('fromLat'),
      fromLon: d('fromLon'),
      toLat: toLat,
      toLon: toLon,
      token: AppConfig.mapboxPublicToken,
    );
    try {
      final res = await _http.get(uri).timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return null;
      final route = parseCarDirections(
        res.body,
        targetId: (a['targetId'] as String?) ?? '',
        targetLat: toLat,
        targetLon: toLon,
      );
      return route == null ? null : jsonEncode(route.toJson());
    } catch (e) {
      debugPrint('[CarBridge] directions failed: $e');
      return null;
    }
  }

  Future<dynamic> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'requestSnapshot':
        await push();
        return true;
      case 'requestRoute':
        return fetchRoute(call.arguments as Map);
      case 'startRecording':
        if (!await _canStartFromCar()) {
          return 'Start your first hike from the phone (Pro and location access are needed).';
        }
        await hike.start(tripId: trips.state.session?.tripId);
        final s = hike.state;
        _schedule();
        return s is HikeTrackError ? s.message : null;
      case 'stopRecording':
        final s = hike.state;
        if (s is HikeTrackRecording || s is HikeTrackPaused) hike.stop();
        _schedule();
        return null;
    }
    throw MissingPluginException(call.method);
  }
}

/// Starts [CarBridge] under the app's cubits when [CarConfig.enabled].
class CarBridgeHost extends StatefulWidget {
  final Widget child;
  const CarBridgeHost({super.key, required this.child});

  @override
  State<CarBridgeHost> createState() => _CarBridgeHostState();
}

class _CarBridgeHostState extends State<CarBridgeHost> {
  CarBridge? _bridge;

  @override
  void initState() {
    super.initState();
    if (!CarConfig.enabled) return;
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
