import 'dart:convert';
import 'dart:io';

import 'package:atlix/blocs/waypoint_directions_cubit.dart';
import 'package:atlix/screens/map/waypoint_editor_sheet.dart';
import 'package:atlix/services/car/car_directions.dart';
import 'package:atlix/services/units.dart';
import 'package:atlix/services/waypoint_directions_service.dart';
import 'package:atlix/widgets/waypoint_directions_hud.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _sampleDirectionsJson = '''
{
  "code": "Ok",
  "routes": [{
    "distance": 2400.0,
    "duration": 180.0,
    "geometry": {
      "type": "LineString",
      "coordinates": [
        [-63.6000, 44.6500],
        [-63.5900, 44.6500],
        [-63.5900, 44.6600]
      ]
    },
    "legs": [{
      "steps": [
        {
          "distance": 800.0,
          "duration": 60.0,
          "name": "Main St",
          "maneuver": {
            "type": "depart",
            "modifier": "straight",
            "instruction": "Head east on Main St",
            "location": [-63.6000, 44.6500]
          }
        },
        {
          "distance": 1600.0,
          "duration": 120.0,
          "name": "Trail Rd",
          "maneuver": {
            "type": "turn",
            "modifier": "left",
            "instruction": "Turn left onto Trail Rd",
            "location": [-63.5900, 44.6500]
          }
        },
        {
          "distance": 0.0,
          "duration": 0.0,
          "name": "Trail Rd",
          "maneuver": {
            "type": "arrive",
            "modifier": "",
            "instruction": "You have arrived at your destination",
            "location": [-63.5900, 44.6600]
          }
        }
      ]
    }]
  }]
}
''';

void main() {
  group('driving-traffic URL & service fallback', () {
    test('carDirectionsUri defaults to mapbox/driving-traffic', () {
      final u = carDirectionsUri(
        fromLat: 44.65,
        fromLon: -63.60,
        toLat: 44.66,
        toLon: -63.59,
        token: 'pk.test',
      );
      expect(
        u.path,
        '/directions/v5/mapbox/driving-traffic/-63.6,44.65;-63.59,44.66',
      );
      expect(u.queryParameters['steps'], 'true');
      expect(u.queryParameters['geometries'], 'geojson');
      expect(u.queryParameters['overview'], 'full');
    });

    test('waypointDirectionsUri supports walking mode', () {
      final u = waypointDirectionsUri(
        fromLat: 44.65,
        fromLon: -63.60,
        toLat: 44.66,
        toLon: -63.59,
        token: 'pk.test',
        mode: WaypointTravelMode.walking,
      );
      expect(
        u.path,
        '/directions/v5/mapbox/walking/-63.6,44.65;-63.59,44.66',
      );
    });

    test('fetchRoute uses driving-traffic and parses maneuvers + off-road leg', () async {
      final requestedPaths = <String>[];
      final client = MockClient((req) async {
        requestedPaths.add(req.url.path);
        return http.Response(_sampleDirectionsJson, 200);
      });
      final service = WaypointDirectionsService(
        httpClient: client,
        mapboxToken: 'pk.test',
      );
      // Target is ~450 m north of road end (-63.5900, 44.6600)
      final route = await service.fetchRoute(
        fromLat: 44.6500,
        fromLon: -63.6000,
        toLat: 44.6640,
        toLon: -63.5900,
        targetName: 'North Camp',
      );
      expect(requestedPaths, [
        '/directions/v5/mapbox/driving-traffic/-63.6,44.65;-63.59,44.664',
      ]);
      expect(route.isStraightLineFallback, isFalse);
      expect(route.maneuvers.length, 3);
      expect(route.hasOffRoadLeg, isTrue);
      expect(route.offRoadMeters, greaterThan(400));
    });

    test('fetchRoute falls back from driving-traffic to driving on HTTP error', () async {
      final requestedPaths = <String>[];
      final client = MockClient((req) async {
        requestedPaths.add(req.url.path);
        if (req.url.path.contains('/driving-traffic/')) {
          return http.Response('{"code":"NoRoute"}', 422);
        }
        return http.Response(_sampleDirectionsJson, 200);
      });
      final service = WaypointDirectionsService(
        httpClient: client,
        mapboxToken: 'pk.test',
      );
      final route = await service.fetchRoute(
        fromLat: 44.6500,
        fromLon: -63.6000,
        toLat: 44.6600,
        toLon: -63.5900,
        targetName: 'Trailhead',
      );
      expect(requestedPaths.length, 2);
      expect(requestedPaths[0], contains('/driving-traffic/'));
      expect(requestedPaths[1], contains('/driving/'));
      expect(route.isStraightLineFallback, isFalse);
    });

    test('fetchRoute falls back to straight-line when offline', () async {
      final client = MockClient((_) async => throw const SocketException('offline'));
      final service = WaypointDirectionsService(
        httpClient: client,
        mapboxToken: 'pk.test',
      );
      final route = await service.fetchRoute(
        fromLat: 44.6500,
        fromLon: -63.6000,
        toLat: 44.6600,
        toLon: -63.5900,
        targetName: 'Ridge Stand',
      );
      expect(route.isStraightLineFallback, isTrue);
      expect(route.fallbackReason, contains('Offline'));
      expect(route.geometry.length, 2);
    });
  });

  group('computeWaypointGuidance & CarPlay parity', () {
    late WaypointDirectionsRoute routeWithOffRoad;

    setUp(() {
      final carRoute = parseCarDirections(
        _sampleDirectionsJson,
        targetId: 'camp',
        targetLat: 44.6640,
        targetLon: -63.5900,
      )!;
      routeWithOffRoad = WaypointDirectionsRoute.fromCarRoute(
        carRoute,
        targetName: 'North Camp',
        targetLat: 44.6640,
        targetLon: -63.5900,
        originLat: 44.6500,
        originLon: -63.6000,
        mode: WaypointTravelMode.driving,
      );
    });

    test('advances past depart maneuver and counts down to next turn', () {
      final snap = computeWaypointGuidance(
        route: routeWithOffRoad,
        hereLat: 44.6500,
        hereLon: -63.6000,
        currentStepIndex: 0,
        pastRoadEnd: false,
        units: Units.metric,
      );
      expect(snap.phase, WaypointGuidancePhase.road);
      expect(snap.stepIndex, 1);
      expect(snap.symbol, 'left');
      expect(snap.instruction, 'Turn left onto Trail Rd');
      expect(snap.stepDistanceMeters, greaterThan(700));
      expect(snap.needsReroute, isFalse);
    });

    test('detects off-route when > 60 m away from road polyline', () {
      final snap = computeWaypointGuidance(
        route: routeWithOffRoad,
        hereLat: 44.6520, // ~220 m north of Main St
        hereLon: -63.5950,
        currentStepIndex: 1,
        pastRoadEnd: false,
        units: Units.metric,
      );
      expect(snap.phase, WaypointGuidancePhase.road);
      expect(snap.needsReroute, isTrue);
    });

    test('transitions to straight-line off-road guidance at road end', () {
      final snap = computeWaypointGuidance(
        route: routeWithOffRoad,
        hereLat: 44.6600,
        hereLon: -63.5900,
        currentStepIndex: 2,
        pastRoadEnd: false,
        units: Units.metric,
      );
      expect(snap.phase, WaypointGuidancePhase.offRoad);
      expect(snap.pastRoadEnd, isTrue);
      expect(snap.symbol, 'compass');
      expect(snap.instruction, startsWith('Head N · '));
      expect(snap.instruction, endsWith(' to North Camp'));
      expect(snap.bearingDeg, isNotNull);
    });

    test('displays Arrived at <waypoint> within 25 m of target', () {
      final snap = computeWaypointGuidance(
        route: routeWithOffRoad,
        hereLat: 44.66405,
        hereLon: -63.5900,
        currentStepIndex: 2,
        pastRoadEnd: true,
        units: Units.metric,
      );
      expect(snap.phase, WaypointGuidancePhase.arrived);
      expect(snap.symbol, 'arrive');
      expect(snap.instruction, 'Arrived at North Camp');
      expect(snap.remainingDistanceMeters, 0);
    });
  });

  group('WaypointDirectionsCubit off-route rerouting & cooldown', () {
    test('reroutes after 3 consecutive off-route fixes and waits 15 s between successful reroutes', () async {
      var calls = 0;
      final client = MockClient((_) async {
        calls++;
        return http.Response(_sampleDirectionsJson, 200);
      });
      final cubit = WaypointDirectionsCubit(
        service: WaypointDirectionsService(
          httpClient: client,
          mapboxToken: 'pk.test',
        ),
      );
      addTearDown(cubit.close);

      await cubit.startDirections(
        fromLat: 44.6500,
        fromLon: -63.6000,
        toLat: 44.6640,
        toLon: -63.5900,
        targetName: 'North Camp',
      );
      expect(calls, 1);

      final t0 = DateTime(2026, 12, 21, 12, 0, 0);
      // Two off-route fixes are not enough; the third triggers reroute #2.
      cubit.updatePosition(44.6520, -63.5950, now: t0);
      cubit.updatePosition(44.6520, -63.5950, now: t0.add(const Duration(seconds: 1)));
      await Future<void>.delayed(Duration.zero);
      expect(calls, 1);
      cubit.updatePosition(44.6520, -63.5950, now: t0.add(const Duration(seconds: 2)));
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(calls, 2);
      // The returned route is the original one, so the driver is still off
      // it; the next reroute waits for the 15 s minimum gap between
      // successful reroutes (reroute #2 happened at t0 + 2 s).
      for (var i = 3; i <= 16; i++) {
        cubit.updatePosition(44.6525, -63.5950, now: t0.add(Duration(seconds: i)));
      }
      await Future<void>.delayed(Duration.zero);
      expect(calls, 2);
      for (var i = 17; i <= 19; i++) {
        cubit.updatePosition(44.6530, -63.5950, now: t0.add(Duration(seconds: i)));
      }
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(calls, 3);
    });
  });

  group('WaypointDirectionsHud & WaypointEditorSheet widgets', () {
    testWidgets('HUD shows maneuver, steps toggle, external Maps option, and close', (
      tester,
    ) async {
      final carRoute = parseCarDirections(
        _sampleDirectionsJson,
        targetId: 'camp',
        targetLat: 44.6640,
        targetLon: -63.5900,
      )!;
      final route = WaypointDirectionsRoute.fromCarRoute(
        carRoute,
        targetName: 'North Camp',
        targetLat: 44.6640,
        targetLon: -63.5900,
        originLat: 44.6500,
        originLon: -63.6000,
        mode: WaypointTravelMode.driving,
      );

      var externalMapsTapped = false;
      var closed = false;
      WaypointTravelMode? switchedTo;
      var expanded = false;

      Widget buildHud() => MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => WaypointDirectionsHud(
                state: WaypointDirectionsState(
                  active: true,
                  targetName: 'North Camp',
                  targetLat: 44.6640,
                  targetLon: -63.5900,
                  route: route,
                  stepIndex: 0,
                  stepsExpanded: expanded,
                ),
                position: () => (lat: 44.6500, lon: -63.6000),
                facing: () => 90,
                onSwitchMode: (m) => switchedTo = m,
                onToggleSteps: () => setState(() => expanded = !expanded),
                onOpenExternalMaps: () => externalMapsTapped = true,
                onClose: () => closed = true,
              ),
          ),
        ),
      );

      await tester.pumpWidget(buildHud());
      await tester.pump();

      expect(find.text('Turn left onto Trail Rd'), findsOneWidget);
      expect(find.text('North Camp'), findsOneWidget);
      expect(find.textContaining('off-road'), findsOneWidget);
      expect(find.text('Steps (3)'), findsOneWidget);
      expect(find.text('Maps'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('waypoint-directions-steps-btn')));
      await tester.pump();
      expect(find.text('Head east on Main St'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('waypoint-directions-mode-walking')));
      await tester.pump();
      expect(switchedTo, WaypointTravelMode.walking);

      await tester.tap(find.byKey(const ValueKey('waypoint-directions-external-maps')));
      await tester.pump();
      expect(externalMapsTapped, isTrue);

      await tester.tap(find.byKey(const ValueKey('waypoint-directions-close')));
      await tester.pump();
      expect(closed, isTrue);
    });

    testWidgets('WaypointEditorSheet Directions uses in-app callback instead of external maps', (
      tester,
    ) async {
      var inAppDirectionsCalled = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => WaypointEditorSheet.show(
                  ctx,
                  initialName: 'Deer Stand',
                  initialTypeId: 'deer',
                  recentTypeIds: const [],
                  latitude: 44.66,
                  longitude: -63.59,
                  userLatitude: 44.65,
                  userLongitude: -63.60,
                  elevationLookup: (_, _) async => null,
                  onDirections: () => inAppDirectionsCalled = true,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Directions'));
      await tester.pumpAndSettle();

      expect(inAppDirectionsCalled, isTrue);
      expect(find.text('open'), findsOneWidget);
    });
  });

  group('CarPlaySceneDelegate Apple submission checklist audit', () {
    test('CarPlaySceneDelegate.swift implements all 6 Apple-described navigation APIs', () {
      final swift = File('ios/Runner/CarPlaySceneDelegate.swift').readAsStringSync();
      // 1. Full-screen outdoor map in CPMapTemplate with waypoints & truck
      expect(swift, contains('CPMapTemplate'));
      expect(swift, contains('makeFollowPuckViewportState'));
      expect(swift, contains('snap.waypoints'));
      expect(swift, contains('snap.camp'));
      // 2. CPTrip preview & CPNavigationSession via startNavigationSession(for:)
      expect(swift, contains('showTripPreviews'));
      expect(swift, contains('mapTemplate.startNavigationSession(for: trip)'));
      // 3. CPManeuver with symbolImage, instructionVariants, initialTravelEstimates & checkered flag
      expect(swift, contains('CPManeuver()'));
      expect(swift, contains('m.symbolImage = symbol'));
      expect(swift, contains('m.instructionVariants = CarGuidanceView.instructionVariants(text)'));
      expect(swift, contains('m.initialTravelEstimates = stepEst'));
      expect(swift, contains('flag.checkered'));
      // 4. session.upcomingManeuvers & live updateEstimates(_:for:)
      expect(swift, contains('session.upcomingManeuvers = [m]'));
      expect(swift, contains('session.updateEstimates(stepEst, for: m)'));
      // 5. Trip-level CPTravelEstimates via mapTemplate.update(_:for:with:)
      expect(swift, contains('mapTemplate.update('));
      expect(swift, contains('for: trip, with: .default'));
      // 6. Straight-line off-road continuation & arrival message
      expect(swift, contains(r'Head \(CarGeo.compass(b)) · \(formattedDist) to \(target.name)'));
      expect(swift, contains(r'Arrived at \(target.name)'));
      // JSON sanity check
      expect(jsonDecode(_sampleDirectionsJson), isA<Map>());
    });
  });
}
