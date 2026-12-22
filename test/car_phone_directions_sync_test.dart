import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:atlix/blocs/gpx_route_cubit.dart';
import 'package:atlix/blocs/hike_track_cubit.dart';
import 'package:atlix/blocs/subscription_cubit.dart';
import 'package:atlix/blocs/trip_session_cubit.dart';
import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/blocs/waypoint_directions_cubit.dart';
import 'package:atlix/services/car/car_bridge.dart';
import 'package:atlix/services/car/car_config.dart';
import 'package:atlix/services/car/car_phone_directions.dart';
import 'package:atlix/services/gpx/gpx_route_service.dart';
import 'package:atlix/services/hike_track_service.dart';
import 'package:atlix/services/subscription_service.dart';
import 'package:atlix/services/trip_service.dart';
import 'package:atlix/services/units_service.dart';
import 'package:atlix/services/waypoint_directions_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeSubService extends SubscriptionService {
  @override
  bool get isPro => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(CarConfig.channel);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory dir;
  late TripService trips;
  late GpxRouteCubit gpx;
  late TripSessionCubit session;
  late HikeTrackCubit hike;
  late SubscriptionCubit sub;
  late UnitsCubit units;
  late CarPhoneDirections phone;
  final sent = <(String, Object?)>[];

  WaypointDirectionsService offlineService() => WaypointDirectionsService(
    httpClient: MockClient((_) async => http.Response('', 503)),
    mapboxToken: 'pk.test',
  );

  CarBridge makeBridge() => CarBridge(
    hike: hike,
    trips: session,
    gpx: gpx,
    subscription: sub,
    units: units,
    phoneDirections: phone,
    client: MockClient((_) async => http.Response('', 503)),
    mapboxToken: 'pk.test',
  );

  List<Map<String, dynamic>> phoneMessages() => [
    for (final (m, a) in sent)
      if (m == 'phoneDirections')
        jsonDecode(a as String) as Map<String, dynamic>,
  ];

  Future<void> nativeCalls(String method) async {
    final c = Completer<ByteData?>();
    messenger.handlePlatformMessage(
      CarConfig.channel,
      const StandardMethodCodec().encodeMethodCall(MethodCall(method)),
      c.complete,
    );
    await c.future;
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 50));

  setUp(() {
    dir = Directory.systemTemp.createTempSync('car_phone_dir_');
    Hive.init(dir.path);
    trips = TripService();
    gpx = GpxRouteCubit(service: GpxRouteService());
    session = TripSessionCubit(trips: trips, gpxRoutes: gpx);
    hike = HikeTrackCubit(service: HikeTrackService(), tripService: trips);
    sub = SubscriptionCubit(_FakeSubService());
    units = UnitsCubit(UnitsService(), countryCode: 'CA');
    phone = CarPhoneDirections();
    sent.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent.add((call.method, call.arguments));
      return true;
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await hike.close();
    await session.close();
    await gpx.close();
    await Hive.close();
    dir.deleteSync(recursive: true);
  });

  test('target payload carries id, name, coordinates and mode', () {
    const t = CarPhoneDirectionsTarget(
      name: 'Stand',
      lat: 44.65,
      lon: -63.6,
      mode: 'walking',
    );
    expect(t.toJson(), {
      'active': true,
      'id': 'phone:44.650000,-63.600000',
      'name': 'Stand',
      'lat': 44.65,
      'lon': -63.6,
      'mode': 'walking',
    });
    expect(CarPhoneDirectionsTarget.inactiveJson, {'active': false});
  });

  test('phone start and end send phoneDirections to the car', () async {
    final bridge = makeBridge();
    await bridge.start();
    final cubit = WaypointDirectionsCubit(
      service: offlineService(),
      carDirections: phone,
    );
    await cubit.startDirections(
      fromLat: 44.64,
      fromLon: -63.61,
      toLat: 44.65,
      toLon: -63.6,
      targetName: 'Stand',
    );
    await settle();
    expect(phoneMessages(), hasLength(1));
    expect(phoneMessages().single['active'], true);
    expect(phoneMessages().single['name'], 'Stand');
    expect(phoneMessages().single['lat'], 44.65);

    cubit.clear();
    await settle();
    expect(phoneMessages(), hasLength(2));
    expect(phoneMessages().last, {'active': false});
    await cubit.close();
    bridge.dispose();
  });

  test('no phone directions ever started sends nothing', () async {
    final bridge = makeBridge();
    await bridge.start();
    final cubit = WaypointDirectionsCubit(
      service: offlineService(),
      carDirections: phone,
    );
    cubit.clear();
    await settle();
    expect(phoneMessages(), isEmpty);
    await cubit.close();
    bridge.dispose();
  });

  test('switching target on the phone sends the new target', () async {
    final bridge = makeBridge();
    await bridge.start();
    final cubit = WaypointDirectionsCubit(
      service: offlineService(),
      carDirections: phone,
    );
    await cubit.startDirections(
      fromLat: 44.64,
      fromLon: -63.61,
      toLat: 44.65,
      toLon: -63.6,
      targetName: 'A',
    );
    await cubit.startDirections(
      fromLat: 44.64,
      fromLon: -63.61,
      toLat: 44.70,
      toLon: -63.5,
      targetName: 'B',
    );
    await settle();
    final msgs = phoneMessages();
    expect(msgs.map((m) => m['name']), ['A', 'B']);
    await cubit.close();
    bridge.dispose();
  });

  test(
    'car asks for phone directions on connect and gets the active trip',
    () async {
      final cubit = WaypointDirectionsCubit(
        service: offlineService(),
        carDirections: phone,
      );
      // Directions started before the car connected / bridge existed.
      await cubit.startDirections(
        fromLat: 44.64,
        fromLon: -63.61,
        toLat: 44.65,
        toLon: -63.6,
        targetName: 'Stand',
      );
      final bridge = makeBridge();
      await bridge.start();
      await settle();
      sent.clear();
      await nativeCalls('requestPhoneDirections');
      await settle();
      expect(phoneMessages(), hasLength(1));
      expect(phoneMessages().single['active'], true);
      expect(phoneMessages().single['name'], 'Stand');
      await cubit.close();
      bridge.dispose();
    },
  );

  test('car connect with no phone directions answers inactive', () async {
    final bridge = makeBridge();
    await bridge.start();
    await nativeCalls('requestPhoneDirections');
    await settle();
    expect(phoneMessages(), [
      {'active': false},
    ]);
    bridge.dispose();
  });

  test('ending navigation on the car ends the phone directions', () async {
    final bridge = makeBridge();
    await bridge.start();
    final cubit = WaypointDirectionsCubit(
      service: offlineService(),
      carDirections: phone,
    );
    await cubit.startDirections(
      fromLat: 44.64,
      fromLon: -63.61,
      toLat: 44.65,
      toLon: -63.6,
      targetName: 'Stand',
    );
    await settle();
    expect(cubit.state.active, true);
    await nativeCalls('carNavigationEnded');
    await settle();
    expect(cubit.state.active, false);
    expect(phone.active, false);
    // Phone state went idle, so the car is told inactive (idempotent there).
    expect(phoneMessages().last, {'active': false});
    await cubit.close();
    bridge.dispose();
  });

  test('closing the map screen while navigating ends the car trip', () async {
    final bridge = makeBridge();
    await bridge.start();
    final cubit = WaypointDirectionsCubit(
      service: offlineService(),
      carDirections: phone,
    );
    await cubit.startDirections(
      fromLat: 44.64,
      fromLon: -63.61,
      toLat: 44.65,
      toLon: -63.6,
      targetName: 'Stand',
    );
    await settle();
    await cubit.close();
    await settle();
    expect(phoneMessages().last, {'active': false});
    bridge.dispose();
  });

  test('disposed bridge stops forwarding phone directions', () async {
    final bridge = makeBridge();
    await bridge.start();
    bridge.dispose();
    phone.publish(const CarPhoneDirectionsTarget(name: 'X', lat: 1, lon: 2));
    await settle();
    expect(phoneMessages(), isEmpty);
  });
}
