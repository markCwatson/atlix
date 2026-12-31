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
  });
}

bool isSelfPath(String path) {
  final pts = path.split('/').last.split(';');
  return pts.length == 2 && pts[0] == pts[1];
}
