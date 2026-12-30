import 'dart:convert';

import 'package:atlix/models/camping_trip.dart';
import 'package:atlix/models/campsite.dart';
import 'package:atlix/screens/camping/camping_trip_detail_screen.dart';
import 'package:atlix/screens/camping/new_my_camp_flow.dart';
import 'package:atlix/services/camping/camping_storage_service.dart';
import 'package:atlix/services/startup_camera_controller.dart' show LatLonPoint;
import 'package:atlix/services/waypoint_directions_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../camping_plan_fixtures.dart';

class _MemoryStorage extends CampingStorageService {
  final Map<String, String> data = {};
  final List<Campsite> camps = [];
  CampingTrip get trip =>
      CampingTrip.fromJson(jsonDecode(data['plan-1']!) as Map<String, dynamic>);

  @override
  Future<List<CampingTrip>> loadTrips() async => [
    for (final v in data.values)
      CampingTrip.fromJson(jsonDecode(v) as Map<String, dynamic>),
  ];

  @override
  Future<void> saveTrip(CampingTrip trip) async {
    data[trip.id] = jsonEncode(trip.toJson());
  }

  @override
  bool get myCampsLoaded => true;

  @override
  Future<List<Campsite>> loadMyCamps() async => List.of(camps);

  @override
  Future<void> saveMyCamp(Campsite camp) async {
    camps.removeWhere((c) => c.id == camp.id);
    camps.insert(0, camp);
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

Campsite rec(int i) => Campsite(
  id: 'rec$i',
  source: CampsiteSource.recreationGov,
  name: 'Rec Site $i',
  type: CampsiteType.developed,
  lat: 45,
  lon: -64,
  agency: 'Recreation.gov',
);

const _mine = Campsite(
  id: 'my_existing',
  source: CampsiteSource.myCamp,
  name: 'Webley Camp',
  type: CampsiteType.primitiveDispersed,
  lat: 44.6,
  lon: -63.6,
  agency: 'My Camp',
);

void main() {
  late _MemoryStorage storage;
  late List<double> weatherCalls;
  late ValueChanged<LatLonPoint> moveMap;
  late LatLonPoint mapStart;
  LatLonPoint? gps;
  var saved = 0;

  setUp(() {
    storage = _MemoryStorage();
    weatherCalls = [];
    gps = const LatLonPoint(46.5, -62.5);
    saved = 0;
  });

  Future<void> open(
    WidgetTester tester,
    CampingTrip trip, {
    List<Campsite>? sites,
  }) async {
    await storage.saveTrip(trip);
    tester.view.physicalSize = const Size(430, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: CampingTripDetailScreen(
          trip: trip,
          availableSites: sites ?? [for (var i = 0; i < 100; i++) rec(i)],
          storage: storage,
          clock: () => DateTime(2026, 12, 28, 9),
          fetchWeather: (lat, _) async {
            weatherCalls.add(lat);
            return campingForecast(DateTime(2026, 12, 28));
          },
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
          newMyCamp: NewMyCampOptions(
            currentLocation: () async => gps,
            mapCenter: () async => const LatLonPoint(40, -100),
            onSaved: () => saved++,
            mapBuilder: (context, start, move) {
              mapStart = start;
              moveMap = move;
              return const ColoredBox(color: Colors.black);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  Future<void> openPicker(WidgetTester tester) =>
      tap(tester, 'add-trip-night-btn');

  String nameField(WidgetTester tester) => tester
      .widget<TextField>(find.byKey(const Key('my-camp-name-field')))
      .controller!
      .text;

  testWidgets('My Camps are listed first under their own header', (
    tester,
  ) async {
    storage.camps.add(_mine);
    await open(tester, campingPlan(nights: 1));
    await openPicker(tester);
    final header = find.byKey(const Key('camp-picker-my-camps-header'));
    expect(header, findsOneWidget);
    double y(Finder f) => tester.getTopLeft(f).dy;
    expect(
      y(find.byKey(const Key('camp-picker-new-my-camp'))),
      lessThan(y(header)),
    );
    expect(y(header), lessThan(y(find.text('Webley Camp'))));
    expect(
      y(find.text('Webley Camp')),
      lessThan(y(find.byKey(const Key('camp-picker-campsites-header')))),
    );
    expect(
      y(find.byKey(const Key('camp-picker-campsites-header'))),
      lessThan(y(find.text('Rec Site 0'))),
    );
  });

  testWidgets('a search with no results says so', (tester) async {
    await open(tester, campingPlan(nights: 1));
    await openPicker(tester);
    await tester.enterText(find.byKey(const Key('camp-picker-search')), 'Cove');
    await tester.pumpAndSettle();
    expect(find.textContaining('No camps match "Cove"'), findsOneWidget);
    expect(find.textContaining('No campsites loaded yet'), findsNothing);
  });

  testWidgets('a camp pinned on the map becomes the new night', (tester) async {
    await open(tester, campingPlan(start: DateTime(2026, 12, 30), nights: 1));
    await openPicker(tester);
    await tester.enterText(
      find.byKey(const Key('camp-picker-search')),
      'Cove Spot',
    );
    await tester.pumpAndSettle();
    await tap(tester, 'camp-picker-new-my-camp');
    expect(mapStart, const LatLonPoint(44.1, -63.5));
    moveMap(const LatLonPoint(45.25, -63.75));
    await tester.pump();
    expect(find.text('45.25000, -63.75000'), findsOneWidget);
    await tap(tester, 'my-camp-pick-use');
    expect(find.text('Add My Camp'), findsOneWidget);
    expect(nameField(tester), 'Cove Spot');
    await tester.enterText(
      find.byKey(const Key('my-camp-notes-field')),
      'Flat ground',
    );
    await tap(tester, 'save-my-camp-btn');

    expect(find.text('Pick Night Camp'), findsNothing);
    final camp = storage.camps.single;
    expect(camp.id, startsWith('my_'));
    expect(camp.source, CampsiteSource.myCamp);
    expect(camp.agency, 'My Camp');
    expect(camp.fee, CampsiteFee.free);
    expect(camp.notes, 'Flat ground');
    expect(camp.createdAt, isNotNull);
    expect(saved, 1);

    final night = storage.trip.nights[1];
    expect(night.campsiteId, camp.id);
    expect(night.campName, 'Cove Spot');
    expect(night.lat, 45.25);
    expect(night.lon, -63.75);
    expect(night.sourceLabel, 'My Camp');
    expect(weatherCalls, contains(45.25));
    expect(storage.trip.savedWeather(1)!.lat, 45.25);

    // The next picker lists the camp just made.
    await openPicker(tester);
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Cove Spot'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('current location creates a camp for a changed night', (
    tester,
  ) async {
    await open(tester, campingPlan(nights: 2));
    await tap(tester, 'trip-night-menu-2');
    await tap(tester, 'trip-night-change-2');
    await tap(tester, 'camp-picker-new-my-camp');
    expect(mapStart, const LatLonPoint(44.2, -63.5));
    await tap(tester, 'my-camp-pick-current');
    expect(find.text('46.50000, -62.50000'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('my-camp-name-field')), 'Here');
    await tap(tester, 'save-my-camp-btn');
    final night = storage.trip.nights[1];
    expect(night.id, '2');
    expect(night.campsiteId, storage.camps.single.id);
    expect(night.lat, 46.5);
    expect(storage.trip.nights, hasLength(2));
  });

  testWidgets('change location keeps what was typed', (tester) async {
    await open(tester, campingPlan(nights: 0));
    await openPicker(tester);
    await tap(tester, 'camp-picker-new-my-camp');
    expect(mapStart, const LatLonPoint(40, -100));
    await tap(tester, 'my-camp-pick-use');
    await tester.enterText(find.byKey(const Key('my-camp-name-field')), 'Kept');
    await tap(tester, 'my-camp-change-location');
    await tap(tester, 'my-camp-pick-cancel');
    expect(nameField(tester), 'Kept');
    expect(find.text('40.00000, -100.00000'), findsOneWidget);
    await tap(tester, 'my-camp-change-location');
    await tap(tester, 'my-camp-pick-current');
    expect(nameField(tester), 'Kept');
    await tap(tester, 'save-my-camp-btn');
    expect(storage.trip.nights.single.lat, 46.5);
  });

  testWidgets('no GPS fix leaves the map picker open', (tester) async {
    gps = null;
    await open(tester, campingPlan(nights: 1));
    await openPicker(tester);
    await tap(tester, 'camp-picker-new-my-camp');
    await tap(tester, 'my-camp-pick-current');
    expect(find.byKey(const Key('my-camp-pick-error')), findsOneWidget);
    expect(find.byKey(const Key('my-camp-pick-use')), findsOneWidget);
  });

  testWidgets('cancelling returns to the picker with nothing changed', (
    tester,
  ) async {
    final trip = campingPlan(nights: 1);
    await open(tester, trip);
    final before = storage.data['plan-1'];
    await openPicker(tester);
    await tester.enterText(find.byKey(const Key('camp-picker-search')), 'Rec');
    await tester.pumpAndSettle();

    await tap(tester, 'camp-picker-new-my-camp');
    await tap(tester, 'my-camp-pick-cancel');
    expect(find.text('Pick Night Camp'), findsOneWidget);

    await tap(tester, 'camp-picker-new-my-camp');
    await tap(tester, 'my-camp-pick-use');
    expect(nameField(tester), 'Rec');
    await tap(tester, 'cancel-my-camp-btn');
    expect(find.text('Pick Night Camp'), findsOneWidget);
    expect(find.text('Add My Camp'), findsNothing);

    expect(storage.camps, isEmpty);
    expect(saved, 0);
    expect(storage.data['plan-1'], before);

    // The picker still works after cancelling.
    await tester.tap(find.text('Rec Site 0'));
    await tester.pumpAndSettle();
    expect(storage.trip.nights[1].campsiteId, 'rec0');
  });
}
