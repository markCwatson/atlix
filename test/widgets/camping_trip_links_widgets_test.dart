import 'dart:convert';

import 'package:atlix/models/camping_trip.dart';
import 'package:atlix/models/gpx_route.dart';
import 'package:atlix/screens/camping/camping_trip_detail_screen.dart';
import 'package:atlix/screens/trip_detail_screen.dart' show TripLinkSources;
import 'package:atlix/services/camping/camping_storage_service.dart';
import 'package:atlix/services/camping/camping_trip_links.dart';
import 'package:atlix/services/waypoint_directions_service.dart';
import 'package:atlix/widgets/camping/shown_camping_trip_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../camping_links_fixtures.dart';
import '../camping_plan_fixtures.dart';

class _MemoryStorage extends CampingStorageService {
  final Map<String, String> data = {};
  CampingTrip get trip => CampingTrip.fromJson(jsonDecode(data['plan-1']!));

  @override
  Future<List<CampingTrip>> loadTrips() async => [
    for (final v in data.values) CampingTrip.fromJson(jsonDecode(v)),
  ];

  @override
  Future<void> saveTrip(CampingTrip trip) async {
    data[trip.id] = jsonEncode(trip.toJson());
  }

  @override
  Future<CampingTrip?> updateTripForecast(
    String tripId,
    CampingTripForecast? Function(CampingTrip latest) forecast,
  ) async {
    final current = await loadTrip(tripId);
    if (current == null) return null;
    final next = forecast(current);
    final updated = next == null
        ? current.copyWith(clearTripForecast: true, updatedAt: current.updatedAt)
        : current.copyWith(tripForecast: next, updatedAt: current.updatedAt);
    await saveTrip(updated);
    return updated;
  }
}

void main() {
  late _MemoryStorage storage;
  late List<CampingTripMapRequest> requests;
  final sources = linkSources(
    routes: [linkRoute('r1', 'Ridge Loop'), linkRoute('r2', 'Lake Trail')],
    hikes: [linkHike('h1')],
    pois: [
      linkPoi('w0', 'cabin', 'Old Cabin'),
      linkPoi('w1', 'water', 'Creek'),
      linkPoi('w2', 'parking', 'Gravel Lot'),
    ],
  );

  setUp(() {
    storage = _MemoryStorage();
    requests = [];
  });

  Future<void> open(
    WidgetTester tester,
    CampingTrip trip, {
    bool hooks = true,
    TripLinkSources? src,
    Size size = const Size(430, 2000),
    GpxRoute? imported,
  }) async {
    await storage.saveTrip(trip);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: CampingTripDetailScreen(
          trip: trip,
          availableSites: const [],
          storage: storage,
          linkSources: src ?? sources,
          initialTab: CampingTripDetailScreen.planTab,
          mapHooks: hooks
              ? CampingTripMapHooks(
                  onAction: requests.add,
                  onImportGpx: () async => imported,
                )
              : null,
          clock: () => DateTime(2026, 12, 28, 9),
          fetchWeather: (lat, lon) async => null,
          fetchLeg:
              ({
                required double fromLat,
                required double fromLon,
                required double toLat,
                required double toLon,
                required String targetName,
              }) async => WaypointDirectionsRoute.straightLine(
                targetName: targetName,
                targetLat: toLat,
                targetLon: toLon,
                originLat: fromLat,
                originLon: fromLon,
                mode: WaypointTravelMode.driving,
                reason: 'test',
              ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  final plan = campingPlan(start: DateTime(2027, 5, 1), nights: 2);

  testWidgets('attaches a saved route and hike, and removes them', (t) async {
    await open(t, plan);
    expect(
      find.text('Add the hikes and routes you plan to do.'),
      findsOneWidget,
    );
    await tap(t, 'camping-add-route');
    await tap(t, 'camping-route-existing');
    await tap(t, 'camping-pick-route:r1');
    expect(storage.trip.routeIds, ['r1']);
    expect(find.byKey(const Key('camping-route-r1')), findsOneWidget);

    await tap(t, 'camping-add-route');
    await tap(t, 'camping-route-existing');
    expect(find.byKey(const Key('camping-pick-route:r1')), findsNothing);
    await tap(t, 'camping-pick-hike:h1');
    expect(storage.trip.hikeIds, ['h1']);

    await tap(t, 'camping-route-r1-remove');
    await tap(t, 'camping-hike-h1-remove');
    expect(storage.trip.routeIds, isEmpty);
    expect(storage.trip.hikeIds, isEmpty);
  });

  testWidgets('links an imported GPX file', (t) async {
    await open(t, plan, imported: linkRoute('gpx', 'Imported Track'));
    await tap(t, 'camping-add-route');
    await tap(t, 'camping-route-import');
    expect(storage.trip.routeIds, ['gpx']);
    expect(find.text('Imported Track'), findsOneWidget);
  });

  testWidgets('map actions hand the current trip to the map', (t) async {
    await open(t, plan);
    await tap(t, 'camping-add-route');
    await tap(t, 'camping-route-new');
    await tap(t, 'camping-add-waypoint');
    await tap(t, 'camping-drop-parking');
    await tap(t, 'camping-show-on-map');
    await tap(t, 'camping-map-action');
    expect(requests.map((r) => r.action), [
      CampingTripMapAction.planRoute,
      CampingTripMapAction.dropWaypoint,
      CampingTripMapAction.showOnMap,
      CampingTripMapAction.showOnMap,
    ]);
    expect(requests[1].waypointTypeId, 'parking');
    expect(requests.first.trip.id, 'plan-1');
  });

  testWidgets('without map hooks only linking is offered', (t) async {
    await open(t, plan, hooks: false);
    expect(find.byKey(const Key('camping-show-on-map')), findsNothing);
    expect(find.byKey(const Key('camping-map-action')), findsNothing);
    await tap(t, 'camping-add-route');
    expect(find.byKey(const Key('camping-route-new')), findsNothing);
    expect(find.byKey(const Key('camping-route-existing')), findsOneWidget);
  });

  testWidgets('picks a saved waypoint, camp types first', (t) async {
    await open(t, plan);
    await tap(t, 'camping-add-waypoint');
    await tap(t, 'camping-waypoint-existing');
    final lot = t.getTopLeft(find.byKey(const Key('camping-pick-w2'))).dy;
    final cabin = t.getTopLeft(find.byKey(const Key('camping-pick-w0'))).dy;
    expect(lot, lessThan(cabin));
    await tap(t, 'camping-pick-w1');
    expect(storage.trip.waypointIds, ['w1']);
    expect(find.text('Creek'), findsOneWidget);
    expect(find.text('Water Source'), findsOneWidget);
    await tap(t, 'camping-waypoint-w1-remove');
    expect(storage.trip.waypointIds, isEmpty);
  });

  testWidgets('plans a day with a note and a route', (t) async {
    await open(t, plan.withRoute('r1').withHike('h1'));
    expect(find.text('Day 1 · Sat, May 1'), findsOneWidget);
    expect(find.text('Day 3 · Mon, May 3'), findsOneWidget);
    expect(find.byKey(const Key('camping-day-4')), findsNothing);
    expect(find.text('Heading home'), findsOneWidget);

    await tap(t, 'camping-day-2');
    await t.enterText(find.byKey(const Key('camping-day-note')), 'Big hike');
    await tap(t, 'camping-day-route-r1');
    await tap(t, 'camping-day-hike-h1');
    await tap(t, 'camping-day-save');
    final d = storage.trip.day(2);
    expect(d.note, 'Big hike');
    expect(d.routeIds, ['r1']);
    expect(d.hikeIds, ['h1']);
    expect(
      find.descendant(
        of: find.byKey(const Key('camping-day-2')),
        matching: find.text('Ridge Loop'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('· Day 2'), findsNWidgets(2));

    await tap(t, 'camping-day-2');
    expect(find.text('Big hike'), findsWidgets);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(storage.trip.day(2).note, 'Big hike');
  });

  testWidgets('deleted routes and waypoints are skipped', (t) async {
    final trip = plan
        .copyWith(
          routeIds: ['gone', 'r2'],
          hikeIds: ['gone'],
          waypointIds: ['gone', 'w2'],
        )
        .withDay(
          const CampingTripDay(
            dayNumber: 1,
            note: 'Arrive',
            routeIds: ['gone'],
          ),
        );
    await open(t, trip);
    expect(find.byKey(const Key('camping-route-gone')), findsNothing);
    expect(find.byKey(const Key('camping-route-r2')), findsOneWidget);
    expect(find.byKey(const Key('camping-waypoint-gone')), findsNothing);
    expect(find.text('Gravel Lot'), findsOneWidget);
    expect(find.text('Arrive'), findsOneWidget);
    await tap(t, 'camping-day-1');
    await tap(t, 'camping-day-save');
    expect(storage.trip.day(1).routeIds, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('failing link sources do not break the trip', (t) async {
    final broken = TripLinkSources(
      routes: () async => throw StateError('x'),
      hikes: () async => throw StateError('x'),
      waypoints: () async => throw StateError('x'),
      offlineRegions: () async => const [],
    );
    await open(t, plan.withRoute('r1'), src: broken);
    expect(
      find.text('Add the hikes and routes you plan to do.'),
      findsOneWidget,
    );
  });

  testWidgets('undated trip offers a start date', (t) async {
    await open(t, campingPlan(nights: 0));
    expect(find.byKey(const Key('camping-days-start-date')), findsOneWidget);
    expect(find.text('Day 1'), findsOneWidget);
    expect(find.byKey(const Key('camping-map-action')), findsNothing);
    final btn = t.widget<OutlinedButton>(
      find.byKey(const Key('camping-show-on-map')),
    );
    expect(btn.onPressed, isNull);
  });

  testWidgets('fits a small phone without overflow', (t) async {
    await open(
      t,
      plan
          .withRoute('r1')
          .withWaypoint('w1')
          .withDay(const CampingTripDay(dayNumber: 1, note: 'Set up camp')),
      size: const Size(320, 568),
    );
    expect(t.takeException(), isNull);
    await tap(t, 'camping-add-waypoint');
    expect(t.takeException(), isNull);
  });

  testWidgets('shown trip card has Back, fit and close', (t) async {
    final taps = <String>[];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              ShownCampingTripCard(
                bottom: 80,
                name: 'Lake Loop',
                summary: '2 camps · 1 route · 3 waypoints',
                onBack: () => taps.add('back'),
                onFit: () => taps.add('fit'),
                onClose: () => taps.add('close'),
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('2 camps · 1 route · 3 waypoints'), findsOneWidget);
    await tap(t, 'shown-camping-back');
    await tap(t, 'shown-camping-fit');
    await tap(t, 'shown-camping-close');
    expect(taps, ['back', 'fit', 'close']);
  });

  testWidgets('waypoint named after its type shows the name once', (t) async {
    await open(
      t,
      plan.withWaypoint('w5'),
      src: linkSources(pois: [linkPoi('w5', 'parking', 'Parking')]),
    );
    expect(find.byKey(const Key('camping-waypoint-w5')), findsOneWidget);
    expect(find.text('Parking'), findsOneWidget);
  });

  testWidgets('a long trip name may wrap beside the map button', (t) async {
    const name = 'Keji Backcountry 3-Night Loop';
    await open(t, plan.copyWith(name: name), size: const Size(402, 874));
    final title = t.widget<Text>(find.byKey(const Key('camping-trip-title')));
    expect(title.data, name);
    expect(title.maxLines, 2);
    expect(find.byKey(const Key('camping-map-action')), findsOneWidget);
    final box = t.getRect(find.byKey(const Key('camping-trip-title')));
    final bar = t.getRect(find.byKey(const Key('camping-map-action')));
    expect(box.right, lessThanOrEqualTo(bar.left + 0.5));
    expect(t.takeException(), isNull);
  });
}
