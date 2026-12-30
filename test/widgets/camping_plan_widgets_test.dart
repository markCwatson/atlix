import 'dart:convert';

import 'package:atlix/models/camping_trip.dart';
import 'package:atlix/models/campsite.dart';
import 'package:atlix/screens/camping/camping_trip_detail_screen.dart';
import 'package:atlix/screens/camping/camping_trips_screen.dart';
import 'package:atlix/services/camping/camping_forecast.dart';
import 'package:atlix/services/camping/camping_storage_service.dart';
import 'package:atlix/services/units.dart';
import 'package:atlix/services/waypoint_directions_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../backup_fixtures.dart';
import '../camping_plan_fixtures.dart';

class _MemoryStorage extends CampingStorageService {
  final Map<String, String> data = {};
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
  Future<void> deleteTrip(String tripId) async => data.remove(tripId);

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

const _ridge = Campsite(
  id: 'ridge',
  source: CampsiteSource.parksCanada,
  name: 'Ridge Camp',
  type: CampsiteType.developed,
  fee: CampsiteFee.fee,
  lat: 45.0,
  lon: -64.0,
  agency: 'Parks Canada',
);

void main() {
  final now = DateTime(2026, 12, 28, 9, 15);
  late _MemoryStorage storage;
  late List<double> weatherCalls;

  setUp(() {
    storage = _MemoryStorage();
    weatherCalls = [];
  });

  Future<void> open(
    WidgetTester tester,
    CampingTrip trip, {
    bool online = true,
    Size size = const Size(430, 2400),
  }) async {
    await storage.saveTrip(trip);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        theme: ThemeData.dark(),
        home: CampingTripDetailScreen(
          trip: trip,
          availableSites: const [_ridge],
          storage: storage,
          clock: () => now,
          fetchWeather: (lat, _) async {
            weatherCalls.add(lat);
            return online ? campingForecast(DateTime(2026, 12, 28)) : null;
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
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  String dateOf(WidgetTester tester, String id) =>
      tester.widget<Text>(find.byKey(Key('trip-night-date-$id'))).data!;

  void expectWeather(String id, int forecastDay) {
    final high = Units.imperial.temperatureFromF(30.0 + forecastDay);
    expect(
      find.descendant(
        of: find.byKey(Key('trip-night-weather-$id')),
        matching: find.textContaining('High $high /'),
      ),
      findsOneWidget,
    );
  }

  Future<void> act(WidgetTester tester, String id, String action) async {
    await tester.tap(find.byKey(Key('trip-night-menu-$id')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('trip-night-$action-$id')));
    await tester.pumpAndSettle();
  }

  testWidgets('each night shows its date and the weather for that date', (
    tester,
  ) async {
    await open(tester, campingPlan(start: DateTime(2026, 12, 30)));
    expect(dateOf(tester, '1'), 'Wed, Dec 30');
    expect(dateOf(tester, '2'), 'Thu, Dec 31');
    expect(dateOf(tester, '3'), 'Fri, Jan 1');
    expectWeather('1', 2);
    expectWeather('2', 3);
    expectWeather('3', 4);
    expect(find.text('Fetched Dec 28, 9:15 AM'), findsNWidgets(3));
    expect(storage.trip.weatherByNight, hasLength(3));
    expect(storage.trip.savedWeather(1)!.dateKey, '2026-12-31');
    expect(storage.trip.updatedAt, DateTime(2026, 12, 1));
    expect(find.text('Night 2 Sky • Thu, Dec 31'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('saved weather shows offline with its fetched time', (
    tester,
  ) async {
    await open(tester, campingPlan(start: DateTime(2026, 12, 30)));
    await open(tester, storage.trip, online: false);
    expectWeather('2', 3);
    expect(find.text('Saved forecast from Dec 28, 9:15 AM'), findsNWidgets(3));
  });

  testWidgets('offline without a saved forecast says so', (tester) async {
    await open(
      tester,
      campingPlan(start: DateTime(2026, 12, 30)),
      online: false,
    );
    expect(find.textContaining('Weather unavailable'), findsNWidgets(3));
    expect(storage.trip.weatherByNight, isEmpty);
  });

  testWidgets('nights past the forecast range show the later state', (
    tester,
  ) async {
    await open(tester, campingPlan(start: DateTime(2027, 1, 2)));
    expectWeather('1', 5);
    expectWeather('2', 6);
    expect(find.text('Forecast closer to the date'), findsOneWidget);

    weatherCalls.clear();
    await open(tester, campingPlan(start: DateTime(2027, 1, 10)));
    expect(
      find.text('Forecast closer to the date'),
      findsNWidgets(3),
    );
    expect(weatherCalls, isEmpty);
  });

  testWidgets('past nights do not borrow a current forecast', (tester) async {
    await open(tester, campingPlan(start: DateTime(2026, 12, 20)));
    expect(find.text('This date has passed'), findsNWidgets(3));
    expect(storage.trip.weatherByNight, isEmpty);
  });

  testWidgets('start date can be set from the detail screen', (tester) async {
    await open(tester, campingPlan());
    expect(find.text('Set start date'), findsOneWidget);
    expect(find.byKey(const Key('trip-night-date-1')), findsNothing);
    await tester.tap(find.byKey(const Key('camping-start-date')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('31'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(storage.trip.startDate, DateTime(2026, 12, 31));
    expect(dateOf(tester, '1'), 'Thu, Dec 31');
    expectWeather('1', 3);
  });

  testWidgets('reordering moves a camp to a new date', (tester) async {
    await open(tester, campingPlan(start: DateTime(2026, 12, 30)));
    await act(tester, '1', 'down');
    expect(storage.trip.nights.map((n) => n.id), ['2', '1', '3']);
    expect(storage.trip.nights.map((n) => n.nightNumber), [1, 2, 3]);
    expect(dateOf(tester, '2'), 'Wed, Dec 30');
    expect(dateOf(tester, '1'), 'Thu, Dec 31');
    expectWeather('2', 2);
    expectWeather('1', 3);
    await act(tester, '3', 'up');
    expect(storage.trip.nights.map((n) => n.id), ['2', '3', '1']);
    expectWeather('3', 3);
  });

  testWidgets('a night camp can be changed and a night removed', (
    tester,
  ) async {
    await open(tester, campingPlan(start: DateTime(2026, 12, 30)));
    await act(tester, '2', 'change');
    expect(find.text('Change Night 2 Camp'), findsOneWidget);
    await tester.tap(find.text('Ridge Camp'));
    await tester.pumpAndSettle();
    final changed = storage.trip.nights[1];
    expect(changed.id, '2');
    expect(changed.campName, 'Ridge Camp');
    expect(changed.campsiteId, 'ridge');
    expect(changed.sourceLabel, 'Parks Canada');
    expect(storage.trip.savedWeather(1)!.lat, 45.0);
    await act(tester, '1', 'remove');
    expect(storage.trip.nights.map((n) => n.campName), [
      'Ridge Camp',
      'Camp 3',
    ]);
    expect(storage.trip.nights.first.nightNumber, 1);
    expectWeather('2', 2);
  });

  testWidgets('party size is edited and persists after reopening', (
    tester,
  ) async {
    await open(tester, campingPlan(start: DateTime(2026, 12, 30)));
    expect(find.text('1 adult'), findsOneWidget);
    await tester.tap(find.byKey(const Key('camping-party')));
    await tester.pumpAndSettle();
    final minus = tester.widget<IconButton>(
      find.byKey(const Key('party-adults-minus')),
    );
    expect(minus.onPressed, isNull);
    for (final k in ['adults', 'kids', 'kids', 'dogs', 'dogs']) {
      await tester.tap(find.byKey(Key('party-$k-plus')));
      await tester.pump();
    }
    await tester.tap(find.byKey(const Key('party-dogs-minus')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('party-save')));
    await tester.pumpAndSettle();
    expect(storage.trip.partyAdults, 2);
    expect(storage.trip.partyKids, 2);
    expect(storage.trip.partyDogs, 1);

    await open(tester, storage.trip);
    expect(find.text('2 adults, 2 kids, 1 dog'), findsOneWidget);
  });

  testWidgets('adding a night gives it the next date', (tester) async {
    await open(tester, campingPlan(start: DateTime(2026, 12, 30), nights: 1));
    await tester.tap(find.byKey(const Key('add-trip-night-btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ridge Camp'));
    await tester.pumpAndSettle();
    final added = storage.trip.nights[1];
    expect(dateOf(tester, added.id), 'Thu, Dec 31');
    expectWeather(added.id, 3);
  });

  testWidgets('legacy trips open with and without a start date', (
    tester,
  ) async {
    final legacy = CampingTrip.fromJson(
      {...campingTripJson('plan-1')}..remove('startDate'),
    );
    await open(tester, legacy);
    expect(find.text('Spruce Ridge Camp'), findsOneWidget);
    expect(find.text('Set a start date for weather'), findsOneWidget);
    await tester.tap(find.text('Night 1 Sky'));
    await tester.pumpAndSettle();
    expect(find.textContaining('sunrise, sunset and the moon'), findsOneWidget);

    await open(tester, CampingTrip.fromJson(campingTripJson('plan-1')));
    expect(dateOf(tester, 'night-1'), 'Sat, Oct 10');
    expect(find.text('This date has passed'), findsOneWidget);
  });

  testWidgets('plan layout fits a small phone', (tester) async {
    await open(
      tester,
      campingPlan(start: DateTime(2026, 12, 30)),
      size: const Size(320, 640),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('camping-party')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a new trip can be created with a start date', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: CampingTripsScreen(availableSites: const [], storage: storage),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('new-camping-trip-btn')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('new-camping-trip-name')),
      'Summer',
    );
    await tester.tap(find.byKey(const Key('new-camping-trip-date')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('create-camping-trip-confirm')));
    await tester.pumpAndSettle();
    final created = (await storage.loadTrips()).single;
    final today = DateUtils.dateOnly(DateTime.now());
    expect(created.startDate, today);
    expect(find.text(formatCampingDate(today)), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.textContaining(formatCampingDate(today)), findsOneWidget);
  });
}
