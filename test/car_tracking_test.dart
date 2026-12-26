import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:atlix/blocs/gpx_route_cubit.dart';
import 'package:atlix/blocs/hike_track_cubit.dart';
import 'package:atlix/blocs/subscription_cubit.dart';
import 'package:atlix/blocs/trip_session_cubit.dart';
import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/models/hike_track.dart';
import 'package:atlix/services/car/car_bridge.dart';
import 'package:atlix/services/car/car_config.dart';
import 'package:atlix/services/car/car_payloads.dart';
import 'package:atlix/services/gpx/gpx_route_service.dart';
import 'package:atlix/services/hike_track_service.dart';
import 'package:atlix/services/subscription_service.dart';
import 'package:atlix/services/trip_service.dart';
import 'package:atlix/services/units_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:hive/hive.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(CarConfig.channel);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory dir;
  late TripService trips;
  late GpxRouteCubit gpx;
  late TripSessionCubit session;
  late _FakeLocationSource location;
  late HikeTrackCubit hike;
  late _TestSubCubit sub;
  late UnitsCubit units;
  late LocationPermission permission;
  bool permissionThrows = false;
  final outgoing = <(String, Object?)>[];

  CarBridge makeBridge() => CarBridge(
    hike: hike,
    trips: session,
    gpx: gpx,
    subscription: sub,
    units: units,
    checkLocationPermission: () async {
      if (permissionThrows) throw Exception('permission check failed');
      return permission;
    },
  );

  Future<Map<String, dynamic>> callNative(String method) async {
    final c = Completer<ByteData?>();
    messenger.handlePlatformMessage(
      CarConfig.channel,
      const StandardMethodCodec().encodeMethodCall(MethodCall(method)),
      c.complete,
    );
    final raw = await c.future;
    expect(raw, isNotNull);
    final decoded = const StandardMethodCodec().decodeEnvelope(raw!);
    return Map<String, dynamic>.from(decoded as Map);
  }

  Position makePos(double lat, double lon) => Position(
    latitude: lat,
    longitude: lon,
    timestamp: DateTime.utc(2026, 12, 26, 12, 0),
    accuracy: 5,
    altitude: 100,
    altitudeAccuracy: 5,
    heading: 0,
    headingAccuracy: 5,
    speed: 10,
    speedAccuracy: 1,
  );

  setUp(() {
    dir = Directory.systemTemp.createTempSync('car_tracking_');
    Hive.init(dir.path);
    trips = TripService();
    gpx = GpxRouteCubit(service: GpxRouteService());
    session = TripSessionCubit(trips: trips, gpxRoutes: gpx);
    location = _FakeLocationSource();
    hike = HikeTrackCubit(
      service: HikeTrackService(),
      tripService: trips,
      location: location,
    );
    sub = _TestSubCubit(_FakeSubService());
    units = UnitsCubit(UnitsService(), countryCode: 'CA');
    permission = LocationPermission.always;
    permissionThrows = false;
    outgoing.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      outgoing.add((call.method, call.arguments));
      return true;
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await location.close();
    await hike.close();
    await session.close();
    await gpx.close();
    await sub.close();
    await Hive.close();
    dir.deleteSync(recursive: true);
  });

  test('startRecording returns pro_required when user is not Pro', () async {
    sub.setPro(false);
    final b = makeBridge();
    await b.start();

    final reply = await callNative('startRecording');
    expect(reply['ok'], isFalse);
    expect(reply['code'], CarStartBlockReason.proRequired.code);
    expect(reply['message'], CarStartBlockReason.proRequired.message);
    expect(hike.state, isA<HikeTrackIdle>());

    b.dispose();
  });

  test(
    'startRecording returns location_permission when permission is denied',
    () async {
      sub.setPro(true);
      permission = LocationPermission.denied;
      final b = makeBridge();
      await b.start();

      final reply = await callNative('startRecording');
      expect(reply['ok'], isFalse);
      expect(reply['code'], CarStartBlockReason.locationPermission.code);
      expect(reply['message'], CarStartBlockReason.locationPermission.message);
      expect(hike.state, isA<HikeTrackIdle>());

      permission = LocationPermission.deniedForever;
      final reply2 = await callNative('startRecording');
      expect(reply2['ok'], isFalse);
      expect(reply2['code'], CarStartBlockReason.locationPermission.code);

      permissionThrows = true;
      final reply3 = await callNative('startRecording');
      expect(reply3['ok'], isFalse);
      expect(reply3['code'], CarStartBlockReason.locationPermission.code);

      b.dispose();
    },
  );

  test(
    'startRecording returns pending_save when previous track awaits save',
    () async {
      sub.setPro(true);
      final b = makeBridge();
      await b.start();

      // Start and stop a track so HikeTrackCubit is in HikeTrackStopped.
      await hike.start();
      hike.stop();
      expect(hike.state, isA<HikeTrackStopped>());

      final reply = await callNative('startRecording');
      expect(reply['ok'], isFalse);
      expect(reply['code'], CarStartBlockReason.pendingSave.code);
      expect(reply['message'], CarStartBlockReason.pendingSave.message);

      b.dispose();
    },
  );

  test(
    'startRecording starts GPS tracking, pushes recording state, and stopRecording reaches HikeTrackStopped',
    () async {
      sub.setPro(true);
      permission = LocationPermission.whileInUse;
      final b = makeBridge();
      await b.start();
      outgoing.clear();

      final startReply = await callNative('startRecording');
      expect(startReply['ok'], isTrue);
      expect(startReply['code'], 'started');
      expect(hike.state, isA<HikeTrackRecording>());

      // Already recording is idempotent.
      final again = await callNative('startRecording');
      expect(again['ok'], isTrue);
      expect(again['code'], 'already_recording');

      // Feed GPS points so the track records step-by-step.
      location.add(makePos(44.6500, -63.5700));
      location.add(makePos(44.6510, -63.5700));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final rec = hike.state as HikeTrackRecording;
      expect(rec.points.length, 2);

      // Verify recording payload carries the recorded track points.
      await b.pushRecording();
      final recPushes = outgoing.where((e) => e.$1 == 'recording').toList();
      expect(recPushes, isNotEmpty);
      final lastRecJson =
          jsonDecode(recPushes.last.$2 as String) as Map<String, dynamic>;
      expect(lastRecJson['status'], 'recording');
      expect((lastRecJson['points'] as List).length, 2);

      // Stop from the car: transitions to HikeTrackStopped (triggers phone summary).
      final stopReply = await callNative('stopRecording');
      expect(stopReply['ok'], isTrue);
      expect(stopReply['code'], 'stopped');
      expect(hike.state, isA<HikeTrackStopped>());
      expect((hike.state as HikeTrackStopped).track.points.length, 2);

      b.dispose();
    },
  );

  test(
    'startRecording returns start_failed when location source ensureReady fails',
    () async {
      sub.setPro(true);
      location.readyError = 'Location services are disabled.';
      final b = makeBridge();
      await b.start();

      final reply = await callNative('startRecording');
      expect(reply['ok'], isFalse);
      expect(reply['code'], 'start_failed');
      expect(reply['message'], 'Location services are disabled.');
      expect(hike.state, isA<HikeTrackError>());

      b.dispose();
    },
  );

  test('stopRecording when idle returns not_recording', () async {
    sub.setPro(true);
    final b = makeBridge();
    await b.start();

    final reply = await callNative('stopRecording');
    expect(reply['ok'], isFalse);
    expect(reply['code'], 'not_recording');

    b.dispose();
  });

  test('carRecordingFor includes track points while recording/paused and clears on stopped', () {
    final pts = [
      HikePoint(lat: 44.65, lon: -63.57, altitudeMeters: 100, timestamp: DateTime.utc(2026)),
      HikePoint(lat: 44.66, lon: -63.58, altitudeMeters: 105, timestamp: DateTime.utc(2026)),
    ];
    final rec = carRecordingFor(
      HikeTrackRecording(
        points: pts,
        distanceMeters: 1200,
        activeDurationSeconds: 60,
        elevGainMeters: 10,
        elevLossMeters: 5,
      ),
      canStart: false,
    );
    expect(rec.points, [(44.65, -63.57), (44.66, -63.58)]);
    final roundTripped = CarRecording.fromJson(rec.toJson());
    expect(roundTripped.points, [(44.65, -63.57), (44.66, -63.58)]);

    final stopped = carRecordingFor(
      HikeTrackStopped(
        HikeTrack(
          id: 't1',
          name: 'Drive',
          points: pts,
          startTime: DateTime.utc(2026),
          endTime: DateTime.utc(2026),
          totalDistanceMeters: 1200,
          activeDurationSeconds: 60,
          elevationGainMeters: 10,
          elevationLossMeters: 5,
        ),
      ),
      canStart: false,
    );
    expect(stopped.status, CarRecordingStatus.stopped);
    expect(stopped.points, isEmpty);
  });
}

class _TestSubCubit extends SubscriptionCubit {
  _TestSubCubit(super.service);
  void setPro(bool pro) =>
      emit(pro ? const SubscriptionPro() : const SubscriptionFree());
}

class _FakeSubService implements SubscriptionService {
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _FakeLocationSource implements HikeLocationSource {
  final _ctrl = StreamController<Position>.broadcast();
  String? readyError;

  void add(Position p) => _ctrl.add(p);
  Future<void> close() => _ctrl.close();

  @override
  Future<String?> ensureReady() async => readyError;

  @override
  Stream<Position> positions() => _ctrl.stream;
}
