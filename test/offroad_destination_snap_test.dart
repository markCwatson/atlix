import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:atlix/services/road_route_lookup.dart';
import 'package:atlix/services/waypoint_directions_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Halifax origin; destination ~70 m off Anne Marie Drive (real Mapbox snap).
const fromLat = 44.6488, fromLon = -63.5752;
const toLat = 44.740006, toLon = -63.266197;
const snapLon = -63.266802, snapLat = 44.739551;

String okRoute({double endLon = snapLon, double endLat = snapLat}) => jsonEncode({
  'code': 'Ok',
  'routes': [
    {
      'distance': 33680.0,
      'duration': 1800.0,
      'geometry': {
        'type': 'LineString',
        'coordinates': [
          [fromLon, fromLat],
          [-63.4, 44.7],
          [endLon, endLat],
        ],
      },
      'legs': [
        {
          'steps': [
            {
              'distance': 33680.0,
              'duration': 1800.0,
              'name': 'Highway 7',
              'maneuver': {
                'type': 'depart',
                'instruction': 'Head east',
                'location': [fromLon, fromLat],
              },
            },
          ],
        },
      ],
    },
  ],
  'waypoints': [],
});

String code(String c) => jsonEncode({'code': c, 'message': c});

String selfSnap({double distance = 69.66}) => jsonEncode({
  'code': 'Ok',
  'routes': [
    {'distance': 0, 'duration': 0, 'geometry': {'coordinates': [[snapLon, snapLat], [snapLon, snapLat]]}},
  ],
  'waypoints': [
    {'location': [snapLon, snapLat], 'distance': distance},
    {'location': [snapLon, snapLat], 'distance': distance},
  ],
});

bool isSelf(http.Request r) {
  final pts = r.url.path.split('/').last.split(';');
  return pts.length == 2 && pts[0] == pts[1];
}

bool toSnap(http.Request r) => r.url.path.endsWith(';$snapLon,$snapLat');

void main() {
  group('lookupRoadRoute', () {
    test('requests unlimited radiuses and routes an off-road destination', () async {
      final urls = <Uri>[];
      final client = MockClient((r) async {
        urls.add(r.url);
        return http.Response(okRoute(), 200);
      });
      final res = await lookupRoadRoute(client,
          fromLat: fromLat, fromLon: fromLon, toLat: toLat, toLon: toLon,
          targetId: 'stand', token: 'pk.t');
      expect(res.route, isNotNull);
      expect(res.route!.offRoadMeters, closeTo(69.7, 1));
      expect(urls.single.queryParameters['radiuses'], 'unlimited;unlimited');
      expect(urls.single.path, contains('/driving-traffic/'));
    });

    test('retries once after a transient network failure', () async {
      var calls = 0;
      final client = MockClient((r) async {
        calls++;
        if (calls == 1) throw const SocketException('dropped');
        return http.Response(okRoute(), 200);
      });
      final res = await lookupRoadRoute(client,
          fromLat: fromLat, fromLon: fromLon, toLat: toLat, toLon: toLon,
          targetId: 'stand', token: 'pk.t');
      expect(calls, 2);
      expect(res.route, isNotNull);
    });

    test('retries once after HTTP 503', () async {
      var calls = 0;
      final client = MockClient((r) async {
        calls++;
        if (calls == 1) return http.Response('oops', 503);
        return http.Response(okRoute(), 200);
      });
      final res = await lookupRoadRoute(client,
          fromLat: fromLat, fromLon: fromLon, toLat: toLat, toLon: toLon,
          targetId: 'stand', token: 'pk.t');
      expect(calls, 2);
      expect(res.route, isNotNull);
    });

    test('offline twice gives straight line with the offline reason', () async {
      var calls = 0;
      final client = MockClient((r) async {
        calls++;
        throw const SocketException('offline');
      });
      final res = await lookupRoadRoute(client,
          fromLat: fromLat, fromLon: fromLon, toLat: toLat, toLon: toLon,
          targetId: 'stand', token: 'pk.t');
      expect(calls, 2);
      expect(res.isStraightLine, isTrue);
      expect(res.cause, StraightLineCause.offline);
      expect(res.reason, contains('Offline'));
    });

    for (final c in ['NoSegment', 'NoRoute']) {
      test('$c snaps the destination to the nearest road and routes there', () async {
        final paths = <String>[];
        final client = MockClient((r) async {
          paths.add(r.url.path);
          if (isSelf(r)) return http.Response(selfSnap(), 200);
          if (toSnap(r)) return http.Response(okRoute(), 200);
          return http.Response(code(c), 200);
        });
        final res = await lookupRoadRoute(client,
            fromLat: fromLat, fromLon: fromLon, toLat: toLat, toLon: toLon,
            targetId: 'stand', token: 'pk.t');
        expect(res.route, isNotNull, reason: paths.join(' '));
        expect(res.snappedDestination, isTrue);
        expect(res.route!.offRoadMeters, closeTo(69.7, 1));
        expect(res.route!.endLat, snapLat);
        expect(paths.any(isSelfPath), isTrue);
      });
    }

    test('NoSegment with nearest road farther than 5 km is a straight line', () async {
      final client = MockClient((r) async {
        if (isSelf(r)) return http.Response(selfSnap(distance: 7200), 200);
        return http.Response(code('NoSegment'), 200);
      });
      final res = await lookupRoadRoute(client,
          fromLat: fromLat, fromLon: fromLon, toLat: toLat, toLon: toLon,
          targetId: 'stand', token: 'pk.t');
      expect(res.cause, StraightLineCause.noRoadNearby);
      expect(res.reason, contains('No road within 5 km'));
    });

    test('NoSegment and no road at all (self snap NoSegment) is no road nearby', () async {
      final client = MockClient((r) async => http.Response(code('NoSegment'), 200));
      final res = await lookupRoadRoute(client,
          fromLat: fromLat, fromLon: fromLon, toLat: 42.0, toLon: -60.0,
          targetId: 'sea', token: 'pk.t');
      expect(res.cause, StraightLineCause.noRoadNearby);
    });

    test('Ok route whose road end is over 5 km from the target is a straight line', () async {
      final client = MockClient((r) async =>
          http.Response(okRoute(endLon: -63.0, endLat: 44.65), 200));
      final res = await lookupRoadRoute(client,
          fromLat: fromLat, fromLon: fromLon, toLat: toLat, toLon: toLon,
          targetId: 'stand', token: 'pk.t');
      expect(res.cause, StraightLineCause.noRoadNearby);
    });

    test('NoRoute with a road nearby but no connecting route says no road route', () async {
      final client = MockClient((r) async {
        if (isSelf(r)) return http.Response(selfSnap(), 200);
        return http.Response(code('NoRoute'), 200);
      });
      final res = await lookupRoadRoute(client,
          fromLat: fromLat, fromLon: fromLon, toLat: toLat, toLon: toLon,
          targetId: 'stand', token: 'pk.t');
      expect(res.cause, StraightLineCause.noRoute);
      expect(res.reason, contains('No road route'));
    });

    test('missing token is a straight line without any request', () async {
      var calls = 0;
      final client = MockClient((r) async {
        calls++;
        return http.Response(okRoute(), 200);
      });
      final res = await lookupRoadRoute(client,
          fromLat: fromLat, fromLon: fromLon, toLat: toLat, toLon: toLon,
          targetId: 'stand', token: '');
      expect(calls, 0);
      expect(res.cause, StraightLineCause.noToken);
    });

    test('walking mode snaps with the walking profile', () async {
      final selfProfiles = <String>[];
      final client = MockClient((r) async {
        if (isSelf(r)) {
          selfProfiles.add(r.url.pathSegments[3]);
          return http.Response(selfSnap(), 200);
        }
        if (toSnap(r)) return http.Response(okRoute(), 200);
        return http.Response(code('NoSegment'), 200);
      });
      final svc = WaypointDirectionsService(httpClient: client, mapboxToken: 'pk.t');
      final route = await svc.fetchRoute(
          fromLat: fromLat, fromLon: fromLon, toLat: toLat, toLon: toLon,
          targetName: 'Stand', mode: WaypointTravelMode.walking);
      expect(route.isStraightLineFallback, isFalse);
      expect(selfProfiles, ['walking']);
    });

    testWidgets('slow first response is kept when the retry is sent', (
      tester,
    ) async {
      var calls = 0;
      final slow = Completer<http.Response>();
      final retry = Completer<http.Response>();
      final client = MockClient((r) {
        calls++;
        return calls == 1 ? slow.future : retry.future;
      });
      RoadRouteResult? result;
      unawaited(
        lookupRoadRoute(
          client,
          fromLat: fromLat,
          fromLon: fromLon,
          toLat: toLat,
          toLon: toLon,
          targetId: 'stand',
          token: 'pk.t',
        ).then((r) => result = r),
      );
      await tester.pump(const Duration(seconds: 6));
      expect(calls, 2);
      await tester.pump(const Duration(seconds: 2));
      slow.complete(http.Response(okRoute(), 200));
      await tester.pump();
      expect(result?.route, isNotNull);
      retry.complete(http.Response(okRoute(), 200));
      await tester.pump(const Duration(seconds: 13));
      expect(calls, 2);
    });

    testWidgets('hanging requests stop after two attempts within 12 seconds', (
      tester,
    ) async {
      var calls = 0;
      var aborted = 0;
      final client = MockClient.streaming((r, body) {
        calls++;
        final done = Completer<http.StreamedResponse>();
        (r as http.Abortable).abortTrigger!.then((_) {
          aborted++;
          if (!done.isCompleted) {
            done.completeError(http.RequestAbortedException(r.url));
          }
        });
        return done.future;
      });
      RoadRouteResult? result;
      unawaited(
        lookupRoadRoute(
          client,
          fromLat: fromLat,
          fromLon: fromLon,
          toLat: toLat,
          toLon: toLon,
          targetId: 'stand',
          token: 'pk.t',
        ).then((r) => result = r),
      );
      await tester.pump(const Duration(seconds: 12));
      await tester.pump();
      expect(calls, 2);
      expect(aborted, 2);
      expect(result?.cause, StraightLineCause.offline);
    });

    test('cancelled lookup aborts and sends no further requests', () async {
      var calls = 0;
      final started = Completer<void>();
      final client = MockClient((r) {
        calls++;
        if (!started.isCompleted) started.complete();
        return Completer<http.Response>().future;
      });
      final cancellation = RoadRouteCancellation();
      final pending = lookupRoadRoute(
        client,
        fromLat: fromLat,
        fromLon: fromLon,
        toLat: toLat,
        toLon: toLon,
        targetId: 'stand',
        token: 'pk.t',
        cancellation: cancellation,
      );
      await started.future;
      cancellation.cancel();
      final result = await pending.timeout(const Duration(seconds: 1));
      expect(result.isStraightLine, isTrue);
      expect(calls, 1);
    });

    for (final failure in ['network', 'server']) {
      test(
        '$failure failure while locating the nearest road reports offline',
        () async {
          final client = MockClient((r) async {
            if (isSelf(r)) {
              if (failure == 'network') throw const SocketException('offline');
              return http.Response('unavailable', 503);
            }
            return http.Response(code('NoSegment'), 200);
          });
          final res = await lookupRoadRoute(
            client,
            fromLat: fromLat,
            fromLon: fromLon,
            toLat: toLat,
            toLon: toLon,
            targetId: 'stand',
            token: 'pk.t',
          );
          expect(res.cause, StraightLineCause.offline);
        },
      );
    }

    test(
      'persistent rate limit does not retry another driving profile',
      () async {
        var calls = 0;
        final client = MockClient((r) async {
          calls++;
          return http.Response('slow down', 429);
        });
        final res = await lookupRoadRoute(
          client,
          fromLat: fromLat,
          fromLon: fromLon,
          toLat: toLat,
          toLon: toLon,
          targetId: 'stand',
          token: 'pk.t',
        );
        expect(calls, 2);
        expect(res.isStraightLine, isTrue);
      },
    );

    test(
      'walking keeps a trail route more than 5 km from the destination',
      () async {
        final client = MockClient(
          (r) async =>
              http.Response(okRoute(endLon: -63.0, endLat: 44.65), 200),
        );
        final svc = WaypointDirectionsService(
          httpClient: client,
          mapboxToken: 'pk.t',
        );
        final route = await svc.fetchRoute(
          fromLat: fromLat,
          fromLon: fromLon,
          toLat: toLat,
          toLon: toLon,
          targetName: 'Stand',
          mode: WaypointTravelMode.walking,
        );
        expect(route.isStraightLineFallback, isFalse);
        expect(route.offRoadMeters, greaterThan(5000));
      },
    );

    test('CarPlay hands a loading preview request to guidance', () {
      final swift = File('ios/Runner/CarPlaySceneDelegate.swift')
          .readAsStringSync();
      expect(swift, contains('beginSession(trip, reusePreviewRequest: true)'));
      expect(swift, contains('routeInFlight = handedOver'));
      expect(
        swift,
        contains('routeFresh = preloaded != nil && previewRouteFresh'),
      );
    });
  });
}

bool isSelfPath(String path) {
  final pts = path.split('/').last.split(';');
  return pts.length == 2 && pts[0] == pts[1];
}
