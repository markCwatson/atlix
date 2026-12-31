// Bill's review regression tests for the car bridge (remount ownership,
// dispose during start, token redaction, bad route args), ported from his
// scratch review copy.
import 'dart:async';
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

  CarBridge make({http.Client? client, String? mapboxToken}) => CarBridge(
    hike: hike,
    trips: session,
    gpx: gpx,
    subscription: sub,
    units: units,
    client: client,
    mapboxToken: mapboxToken,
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
    dir = Directory.systemTemp.createTempSync('bill_car_');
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

  testWidgets(
    'Flutter order on a KeyedSubtree key swap: new initState runs before old dispose',
    (tester) async {
      final log = <String>[];
      Widget app(Key k) =>
          KeyedSubtree(key: k, child: _Probe(log, k.toString()));
      await tester.pumpWidget(app(const ValueKey('a')));
      await tester.pumpWidget(app(const ValueKey('b')));
      expect(log, ["init [<'a'>]", "init [<'b'>]", "dispose [<'a'>]"]);
    },
  );

  test(
    'after an AppRestarter-style restart the native->Dart handler still answers',
    () async {
      final old = make();
      await old.start();
      final fresh = make(); // new CarBridgeHost.initState
      await fresh.start();
      old.dispose(); // old State disposed after the new one mounted
      final reply = await nativeCalls('requestSnapshot');
      fresh.dispose();
      expect(
        reply,
        isNotNull,
        reason:
            'requestSnapshot/requestRoute/startRecording from the car get no Dart handler',
      );
    },
  );

  test(
    'dispose() while start() is still awaiting Hive leaves no live watchers',
    () async {
      final b = make();
      final started = b.start();
      b.dispose(); // e.g. restart right after launch
      await started;
      await Future<void>.delayed(const Duration(milliseconds: 600));
      outgoing.clear();
      final box = await Hive.openBox<String>('poi_pins');
      await box.put('pins', '[]');
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(
        outgoing,
        isEmpty,
        reason: 'disposed bridge still pushed: $outgoing',
      );
    },
  );

  test(
    'directions failure log never contains the access_token query param',
    () async {
      final logs = <String>[];
      final prev = debugPrint;
      debugPrint = (String? m, {int? wrapWidth}) => logs.add(m ?? '');
      final b = make(
        client: MockClient(
          (req) async =>
              throw http.ClientException('Failed host lookup', req.url),
        ),
        mapboxToken: 'pk.secretvalue',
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
      expect(
        logs.join('\n'),
        isNot(contains('pk.secretvalue')),
        reason: logs.join('\n'),
      );
    },
  );

  test(
    'S9: requestRoute with a missing/NaN coordinate or non-map args returns null',
    () async {
      final b = make(
        client: MockClient((_) async => http.Response('{}', 500)),
        mapboxToken: 'pk.test',
      );
      expect(
        await b.fetchRoute({'fromLat': 44.6, 'toLat': 1.0, 'toLon': 2.0}),
        isNull,
      );
      expect(
        await b.fetchRoute({
          'fromLat': double.nan,
          'fromLon': 1.0,
          'toLat': 1.0,
          'toLon': 2.0,
        }),
        isNull,
      );
      expect(await b.fetchRoute('nope'), isNull);
      expect(await b.fetchRoute(null), isNull);
    },
  );

  test(
    'old bridge disposed before the new one starts still leaves the new one owning the handler',
    () async {
      final a = make();
      await a.start();
      a.dispose();
      final b = make();
      await b.start();
      expect(await nativeCalls('requestSnapshot'), isNotNull);
      b.dispose();
      expect(CarBridge.owner, isNull);
    },
  );

  test(
    'calls into a disposed-but-not-owner bridge are not routed to it',
    () async {
      final a = make();
      await a.start();
      final b = make();
      await b.start();
      a.dispose();
      expect(identical(CarBridge.owner, b), isTrue);
      b.dispose();
    },
  );
}

class _Probe extends StatefulWidget {
  final List<String> log;
  final String name;
  const _Probe(this.log, this.name);
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  void initState() {
    super.initState();
    widget.log.add('init ${widget.name}');
  }

  @override
  void dispose() {
    widget.log.add('dispose ${widget.name}');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}

class _FakeSubService implements SubscriptionService {
  @override
  dynamic noSuchMethod(Invocation i) => null;
}
