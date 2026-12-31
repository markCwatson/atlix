import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:atlix/blocs/gpx_route_cubit.dart';
import 'package:atlix/blocs/hike_track_cubit.dart';
import 'package:atlix/blocs/subscription_cubit.dart';
import 'package:atlix/blocs/trip_session_cubit.dart';
import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/services/car/car_bridge.dart';
import 'package:atlix/services/car/car_config.dart';
import 'package:atlix/services/gpx/gpx_route_service.dart';
import 'package:atlix/services/hike_track_service.dart';
import 'package:atlix/services/subscription_service.dart';
import 'package:atlix/services/trip_service.dart';
import 'package:atlix/services/units_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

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
  final outgoing = <String>[];

  CarBridge make({http.Client? client, String? token}) => CarBridge(
    hike: hike,
    trips: session,
    gpx: gpx,
    subscription: sub,
    units: units,
    client: client,
    mapboxToken: token,
  );

  Future<ByteData?> nativeCalls(String method, [Object? args]) {
    final c = Completer<ByteData?>();
    messenger.handlePlatformMessage(
      CarConfig.channel,
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
      c.complete,
    );
    return c.future;
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('car_bridge_');
    Hive.init(dir.path);
    trips = TripService();
    gpx = GpxRouteCubit(service: GpxRouteService());
    session = TripSessionCubit(trips: trips, gpxRoutes: gpx);
    hike = HikeTrackCubit(service: HikeTrackService(), tripService: trips);
    sub = SubscriptionCubit(_FakeSubService());
    units = UnitsCubit(UnitsService(), countryCode: 'CA');
    outgoing.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      outgoing.add(call.method);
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

  test(
    'remount: old bridge disposed after the new one started keeps the handler',
    () async {
      final old = make();
      await old.start();
      final fresh = make();
      await fresh.start();
      old.dispose();
      expect(CarBridge.owner, same(fresh));
      final reply = await nativeCalls('requestSnapshot');
      expect(reply, isNotNull);
      fresh.dispose();
      expect(CarBridge.owner, isNull);
      expect(await nativeCalls('requestSnapshot'), isNull);
    },
  );

  testWidgets(
    'remount of CarBridgeHost (AppRestarter key swap) keeps native calls answered',
    (tester) async {
      Widget app(Key k) => MultiBlocProvider(
        providers: [
          BlocProvider.value(value: hike),
          BlocProvider.value(value: session),
          BlocProvider.value(value: gpx),
          BlocProvider.value(value: sub),
          BlocProvider.value(value: units),
        ],
        child: KeyedSubtree(
          key: k,
          child: const CarBridgeHost(enabled: true, child: SizedBox()),
        ),
      );
      await tester.runAsync(() async {
        await tester.pumpWidget(app(const ValueKey('a')));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        final first = CarBridge.owner;
        await tester.pumpWidget(app(const ValueKey('b')));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(CarBridge.owner, isNot(same(first)));
        expect(CarBridge.owner, isNotNull);
        expect(await nativeCalls('requestSnapshot'), isNotNull);
        await tester.pumpWidget(const SizedBox());
        expect(CarBridge.owner, isNull);
      });
    },
  );

  test(
    'dispose() while start() is awaiting Hive leaves no watchers or timers',
    () async {
      final b = make();
      final started = b.start();
      b.dispose();
      await started;
      await Future<void>.delayed(const Duration(milliseconds: 600));
      outgoing.clear();
      final box = await Hive.openBox<String>('poi_pins');
      await box.put('pins', '[]');
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(outgoing, isEmpty);
      await b.push();
      expect(outgoing, isEmpty);
    },
  );

  test(
    'native car requests cancel superseded lookups and record the destination',
    () async {
      var calls = 0;
      final firstStarted = Completer<void>();
      final b = make(
        token: 'pk.t',
        client: MockClient((req) async {
          calls++;
          if (calls == 1 || calls == 3) {
            if (!firstStarted.isCompleted) firstStarted.complete();
            return Completer<http.Response>().future;
          }
          return http.Response(
            jsonEncode({
              'code': 'Ok',
              'routes': [
                {
                  'distance': 1000.0,
                  'duration': 60.0,
                  'geometry': {
                    'coordinates': [
                      [-63.57, 44.65],
                      [-63.50, 44.70],
                    ],
                  },
                  'legs': [],
                },
              ],
            }),
            200,
          );
        }),
      );
      await b.start();
      Map<String, Object> args(String id) => {
        'fromLat': 44.65,
        'fromLon': -63.57,
        'toLat': 44.70,
        'toLon': -63.50,
        'targetId': id,
      };
      Map<String, dynamic> decode(ByteData? data) {
        final value =
            const StandardMethodCodec().decodeEnvelope(data!) as String;
        return jsonDecode(value) as Map<String, dynamic>;
      }

      try {
        final first = nativeCalls('requestRoute', args('first'));
        await firstStarted.future;
        final second = await nativeCalls('requestRoute', args('second'));
        final firstJson = decode(
          await first.timeout(const Duration(seconds: 2)),
        );
        expect(firstJson['straightLine'], isTrue);
        expect(firstJson['targetId'], 'first');
        final secondJson = decode(second);
        expect(secondJson['targetId'], 'second');
        expect(secondJson['targetLat'], 44.70);
        expect(secondJson['targetLon'], -63.50);

        final third = nativeCalls('requestRoute', args('third'));
        while (calls < 3) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        await nativeCalls('cancelRoute');
        final thirdJson = decode(
          await third.timeout(const Duration(seconds: 2)),
        );
        expect(thirdJson['straightLine'], isTrue);
        expect(calls, 3);
      } finally {
        b.dispose();
      }
    },
  );

  test('directions failure never logs the access token', () async {
    final logs = <String>[];
    final prev = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) => logs.add(m ?? '');
    final b = make(
      token: 'pk.secret123',
      client: MockClient(
        (req) async =>
            throw http.ClientException('Failed host lookup', req.url),
      ),
    );
    try {
      final r = await b.fetchRoute({
        'fromLat': 44.6,
        'fromLon': -63.6,
        'toLat': 44.7,
        'toLon': -63.5,
        'targetId': 'x',
      });
      expect(r, contains('"straightLine":true'));
    } finally {
      debugPrint = prev;
    }
    final all = logs.join('\n');
    expect(all, isNot(contains('access_token')));
    expect(all, isNot(contains('pk.secret123')));
  });

  test('redactCarSecrets strips token values', () {
    expect(
      redactCarSecrets('GET https://x/y?a=1&access_token=pk.abc&b=2 failed'),
      'GET https://x/y?a=1&access_token=REDACTED&b=2 failed',
    );
  });

  test(
    'fetchRoute returns null for bad arguments instead of throwing',
    () async {
      final b = make(
        token: 'pk.t',
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      expect(
        await b.fetchRoute({'fromLat': 44.6, 'toLat': 1.0, 'toLon': 2.0}),
        isNull,
      );
      expect(await b.fetchRoute('nope'), isNull);
      expect(
        await b.fetchRoute({
          'fromLat': 'a',
          'fromLon': 1,
          'toLat': 1,
          'toLon': 2,
        }),
        isNull,
      );
      expect(await b.fetchRoute(null), isNull);
    },
  );

  test('fetchRoute returns parsed route JSON on success', () async {
    const body =
        '{"code":"Ok","routes":[{"distance":10,"duration":5,'
        '"geometry":{"coordinates":[[-63.6,44.6],[-63.5,44.7]]},'
        '"legs":[{"steps":[{"distance":10,"duration":5,"name":"A",'
        '"maneuver":{"type":"depart","location":[-63.6,44.6]}}]}]}]}';
    final b = make(
      token: 'pk.t',
      client: MockClient((_) async => http.Response(body, 200)),
    );
    final r = await b.fetchRoute({
      'fromLat': 44.6,
      'fromLon': -63.6,
      'toLat': 44.7,
      'toLon': -63.5,
      'targetId': 'camp',
    });
    expect(r, contains('"targetId":"camp"'));
  });

  test(
    'unchanged snapshot is not resent; requestSnapshot forces a resend',
    () async {
      final b = make();
      await b.push();
      await b.push();
      expect(outgoing.where((m) => m == 'snapshot').length, 1);
      // Recording status already sent with the snapshot: no extra message.
      await b.pushRecording();
      expect(outgoing.where((m) => m == 'recording'), isEmpty);
      await b.start();
      outgoing.clear();
      await nativeCalls('requestSnapshot');
      expect(outgoing, contains('snapshot'));
      b.dispose();
    },
  );
}

class _FakeSubService implements SubscriptionService {
  @override
  dynamic noSuchMethod(Invocation i) => null;
}
