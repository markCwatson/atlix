import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:atlix/blocs/waypoint_directions_cubit.dart';
import 'package:atlix/services/car/car_directions.dart';
import 'package:atlix/services/waypoint_directions_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

String routeJson(List<List<double>> coords, List<List<double>> maneuvers) {
  final steps = <Map<String, dynamic>>[];
  for (var i = 0; i < maneuvers.length; i++) {
    final last = i == maneuvers.length - 1;
    steps.add({
      'distance': last ? 0.0 : 500.0,
      'duration': 40.0,
      'name': 'Road $i',
      'maneuver': {
        'type': i == 0 ? 'depart' : (last ? 'arrive' : 'turn'),
        'modifier': last ? '' : 'left',
        'instruction': last ? 'Arrive' : 'Turn left onto Road $i',
        'location': maneuvers[i],
      },
    });
  }
  return jsonEncode({
    'code': 'Ok',
    'routes': [
      {
        'distance': 1900.0,
        'duration': 100.0,
        'geometry': {'type': 'LineString', 'coordinates': coords},
        'legs': [
          {'steps': steps},
        ],
      },
    ],
  });
}

const lat0 = 44.65, lon0 = -63.60;
double dLat(double m) => m / 111195.0;
double dLon(double m) => m / (111195.0 * math.cos(lat0 * math.pi / 180));

List<double> p(double east, double north) => [
  lon0 + dLon(east),
  lat0 + dLat(north),
];

class Drive {
  Drive({required this.cubit, required this.calls, required this.requests});
  final WaypointDirectionsCubit cubit;
  final int Function() calls;
  final List<List<double>> requests;
  int sec = 0;
  final t0 = DateTime(2026, 12, 30, 12);
  final log = <String>[];
  final statuses = <WaypointRerouteStatus>[];

  Future<void> follow(List<List<double>> path) async {
    for (final q in path) {
      final s = cubit.updatePosition(
        q[1],
        q[0],
        now: t0.add(Duration(seconds: sec)),
      );
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      statuses.add(cubit.state.rerouteStatus);
      log.add(
        't=$sec calls=${calls()} step=${s?.stepIndex} phase=${s?.phase} '
        'past=${s?.pastRoadEnd} instr=${s?.instruction}',
      );
      sec++;
    }
  }
}

Future<Drive> startDrive({
  bool offRoad = false,
  bool failReroutes = false,
  Completer<void>? gate,
}) async {
  final start = p(0, 0), corner = p(800, 0), roadEnd = p(800, 1100);
  final target = offRoad ? p(800, 1400) : p(800, 1110);
  final initial = routeJson(
    [start, corner, roadEnd],
    [start, corner, roadEnd],
  );
  var calls = 0;
  final requests = <List<double>>[];
  final client = MockClient((req) async {
    calls++;
    if (calls == 1) return http.Response(initial, 200);
    final parts = req.url.pathSegments.last.split(';');
    final f = parts[0].split(',').map(double.parse).toList();
    final t = parts[1].split(',').map(double.parse).toList();
    requests.add(f);
    if (gate != null) await gate.future;
    if (failReroutes) return http.Response('{}', 503);
    return http.Response(
      routeJson(
        [
          [f[0], f[1]],
          [f[0], t[1]],
          t,
        ],
        [
          [f[0], f[1]],
          [f[0], t[1]],
          t,
        ],
      ),
      200,
    );
  });
  final cubit = WaypointDirectionsCubit(
    service: WaypointDirectionsService(
      httpClient: client,
      mapboxToken: 'pk.test',
    ),
  );
  await cubit.startDirections(
    fromLat: start[1],
    fromLon: start[0],
    toLat: target[1],
    toLon: target[0],
    targetName: 'Camp',
  );
  return Drive(cubit: cubit, calls: () => calls, requests: requests);
}

void main() {
  group('route projection', () {
    final line = <(double, double)>[
      (p(0, 0)[1], p(0, 0)[0]),
      (p(800, 0)[1], p(800, 0)[0]),
      (p(800, 1100)[1], p(800, 1100)[0]),
    ];
    test('continuing straight past a corner stays on the incoming leg', () {
      final q = p(860, 0);
      final proj = projectOnPolyline(q[1], q[0], line);
      expect(proj.segmentIndex, 0);
      expect(proj.alongMeters, closeTo(800, 1));
    });
    test('turning onto the next leg switches to it', () {
      final q = p(800, 60);
      final proj = projectOnPolyline(q[1], q[0], line);
      expect(proj.segmentIndex, 1);
      expect(proj.alongMeters, closeTo(860, 1));
    });
  });

  test('missed turn: continuing straight reroutes and never shows Arrive', () async {
    final d = await startDrive();
    addTearDown(d.cubit.close);
    await d.follow([for (var x = 0.0; x <= 1100; x += 15) p(x, 0)]);
    expect(d.calls(), greaterThanOrEqualTo(2), reason: d.log.join('\n'));
    final firstReroute = d.log.indexWhere((l) => !l.contains('calls=1 '));
    expect(firstReroute, lessThan(66));
    expect(d.log.where((l) => l.contains('instr=Arrive')), isEmpty,
        reason: d.log.join('\n'));
    expect(d.requests.first[0], greaterThan(p(850, 0)[0]));
    expect(d.cubit.state.route!.originLon, closeTo(d.requests.last[0], 1e-9));
  });

  test('U-turn back along the route triggers a reroute within ~10 s', () async {
    final d = await startDrive();
    addTearDown(d.cubit.close);
    await d.follow([for (var x = 0.0; x <= 400; x += 15) p(x, 0)]);
    expect(d.calls(), 1);
    final turnSec = d.sec;
    await d.follow([for (var x = 385.0; x >= 0; x -= 15) p(x, 0)]);
    expect(d.calls(), greaterThanOrEqualTo(2), reason: d.log.join('\n'));
    final idx = d.log.indexWhere((l) => !l.contains('calls=1 '));
    expect(idx - turnSec, lessThanOrEqualTo(10), reason: d.log.join('\n'));
  });

  test('following the route never reroutes and advances steps at the turn', () async {
    final d = await startDrive(offRoad: true);
    addTearDown(d.cubit.close);
    await d.follow([for (var x = 0.0; x <= 790; x += 15) p(x, 0)]);
    await d.follow([for (var y = 0.0; y <= 1000; y += 15) p(800, y)]);
    expect(d.calls(), 1, reason: d.log.join('\n'));
    expect(d.log.last, contains('step=2'));
  });

  test('wrong turn onto a parallel street, then toward the road end', () async {
    final d = await startDrive(offRoad: true);
    addTearDown(d.cubit.close);
    await d.follow([for (var x = 0.0; x <= 400; x += 15) p(x, 0)]);
    await d.follow([for (var y = 15.0; y <= 1100; y += 15) p(400, y)]);
    expect(d.calls(), greaterThanOrEqualTo(2), reason: d.log.join('\n'));
  });

  test('failed reroute shows failure, keeps old route, retries with backoff', () async {
    final d = await startDrive(failReroutes: true);
    addTearDown(d.cubit.close);
    final routeBefore = d.cubit.state.route;
    await d.follow([for (var x = 0.0; x <= 1300; x += 15) p(x, 0)]);
    expect(d.calls(), greaterThan(1));
    expect(identical(d.cubit.state.route, routeBefore), isTrue);
    expect(d.statuses, contains(WaypointRerouteStatus.failed));
    final attempts = (d.calls() - 1) / 2;
    expect(attempts, lessThanOrEqualTo(8));
  });

  test('recalculating status while a reroute is in flight', () async {
    final gate = Completer<void>();
    final d = await startDrive(gate: gate);
    addTearDown(d.cubit.close);
    await d.follow([for (var x = 0.0; x <= 1000; x += 15) p(x, 0)]);
    expect(d.cubit.state.rerouteStatus, WaypointRerouteStatus.recalculating);
    gate.complete();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(d.cubit.state.rerouteStatus, WaypointRerouteStatus.none);
  });

  test('continuing the wrong way after a reroute waits >= 15 s between reroutes', () async {
    final d = await startDrive();
    addTearDown(d.cubit.close);
    // Miss the turn and keep driving east, away from the route.
    final rerouteAt = <int>[];
    var last = d.calls();
    for (var x = 0.0; x <= 2400; x += 15) {
      await d.follow([p(x, 0)]);
      if (d.calls() != last) {
        rerouteAt.add(d.sec - 1);
        last = d.calls();
      }
    }
    expect(rerouteAt.length, greaterThanOrEqualTo(2), reason: d.log.join('\n'));
    // First reroute is prompt: within ~60 m + 3 fixes of the corner at 800 m.
    expect(rerouteAt.first, lessThanOrEqualTo(66), reason: '$rerouteAt');
    for (var i = 1; i < rerouteAt.length; i++) {
      expect(
        rerouteAt[i] - rerouteAt[i - 1],
        greaterThanOrEqualTo(kMinSecondsBetweenReroutes),
        reason: 'reroutes at $rerouteAt',
      );
    }
  });

  test('pastRoadEnd does not permanently disable rerouting', () async {
    final d = await startDrive(offRoad: true);
    addTearDown(d.cubit.close);
    await d.follow([for (var x = 0.0; x <= 800; x += 15) p(x, 0)]);
    await d.follow([for (var y = 15.0; y <= 1100; y += 15) p(800, y)]);
    expect(d.cubit.state.pastRoadEnd, isTrue, reason: d.log.join('\n'));
    final before = d.calls();
    await d.follow([for (var y = 1085.0; y >= 600; y -= 15) p(800, y)]);
    expect(d.cubit.state.pastRoadEnd, isFalse, reason: d.log.join('\n'));
    await d.follow([for (var x = 815.0; x <= 1200; x += 15) p(x, 600)]);
    expect(d.calls(), greaterThan(before), reason: d.log.join('\n'));
  });
}
