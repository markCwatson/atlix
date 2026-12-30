import 'dart:convert';

import 'package:atlix/models/camping_trip.dart';
import 'package:atlix/screens/camping/camping_trip_detail_screen.dart';
import 'package:atlix/services/camping/camping_forecast.dart';
import 'package:atlix/services/camping/camping_storage_service.dart';
import 'package:atlix/services/units.dart';
import 'package:atlix/widgets/camping/camping_trip_weather_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'camping_plan_fixtures.dart';

/// In-memory trip storage, so widget tests never wait on real Hive file I/O.
class _MemStore extends CampingStorageService {
  final Map<String, String> data = {};
  _MemStore() : super(boxPrefix: 'trip_weather_mem_');

  CampingTrip get trip =>
      CampingTrip.fromJson(jsonDecode(data['trip-1']!) as Map<String, dynamic>);

  @override
  Future<List<CampingTrip>> loadTrips() async => [
    for (final v in data.values)
      CampingTrip.fromJson(jsonDecode(v) as Map<String, dynamic>),
  ];

  @override
  Future<void> saveTrip(CampingTrip trip) async {
    data[trip.id] = jsonEncode(trip.toJson());
  }
}

/// Pumps a few frames instead of pumpAndSettle, which never returns while a
/// loading spinner is showing.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

final now = DateTime(2026, 12, 30, 10);

CampingTripNight night(int n, {double? lat}) => CampingTripNight(
  id: 'n$n',
  nightNumber: n,
  campName: 'Camp $n',
  lat: lat ?? 44.0 + n / 10,
  lon: -63.5,
);

CampingTrip trip({
  bool dated = true,
  int nights = 2,
  DateTime? startDate,
  CampingTripStatus status = CampingTripStatus.planned,
  List<CampingNightWeather> weather = const [],
}) => CampingTrip(
  id: 'trip-1',
  name: 'Winter Camp',
  startDate: startDate ?? (dated ? DateTime(2027, 1, 1) : null),
  nights: [for (var i = 1; i <= nights; i++) night(i)],
  status: status,
  startedAt: status == CampingTripStatus.planned ? null : DateTime(2026, 12, 1),
  endedAt: status == CampingTripStatus.completed ? DateTime(2026, 12, 3) : null,
  weatherByNight: weather,
  createdAt: DateTime(2026, 12, 1),
  updatedAt: DateTime(2026, 12, 2),
);

/// Saved forecasts for each night of [t], as the night cards store them.
List<CampingNightWeather> savedFor(CampingTrip t, {DateTime? fetchedAt}) => [
  for (var i = 0; i < t.nights.length; i++)
    CampingNightWeather(
      nightId: t.nights[i].id,
      fetchedAt: fetchedAt ?? DateTime(2026, 12, 29, 18),
      dateKey: campingDateKey(t.nightDate(i)!),
      highF: 30,
      lowF: 12,
      weatherCode: 3,
      precipitationIn: 0.1,
      lat: t.nights[i].lat,
      lon: t.nights[i].lon,
    ),
];

void main() {
  test('available-on is the first day of the 7-day window', () {
    expect(CampingForecast.forecastDays, 7);
    expect(
      CampingTripWeatherSection.availableOn(DateTime(2027, 1, 20)),
      DateTime(2027, 1, 14),
    );
    // Across a month and a DST change.
    expect(
      CampingTripWeatherSection.availableOn(DateTime(2027, 3, 20)),
      DateTime(2027, 3, 14),
    );
  });

  test('past trips are finished trips or trips whose leaving day passed', () {
    expect(
      CampingTripWeatherSection.isPastTrip(
        trip(startDate: DateTime(2026, 12, 20)),
        now,
      ),
      true,
    );
    // Leaving today: still current.
    expect(
      CampingTripWeatherSection.isPastTrip(
        trip(startDate: DateTime(2026, 12, 28)),
        now,
      ),
      false,
    );
    expect(
      CampingTripWeatherSection.isPastTrip(
        trip(status: CampingTripStatus.completed),
        now,
      ),
      true,
    );
  });

  test('saved per-night weather round-trips and old trips still load', () {
    final t = trip();
    final withWeather = t.copyWith(weatherByNight: savedFor(t));
    final back = CampingTrip.fromJson(
      jsonDecode(jsonEncode(withWeather.toJson())) as Map<String, dynamic>,
    );
    expect(back.weatherByNight, withWeather.weatherByNight);
    expect(CampingTrip.fromJson(t.toJson()).weatherByNight, isEmpty);
  });

  group('trip details Weather section', () {
    late _MemStore storage;
    late List<double> calls;
    setUp(() {
      storage = _MemStore();
      calls = [];
    });

    Future<void> open(
      WidgetTester tester,
      CampingTrip t, {
      bool online = true,
    }) async {
      await storage.saveTrip(t);
      tester.view.physicalSize = const Size(1200, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          theme: ThemeData.dark(),
          home: CampingTripDetailScreen(
            trip: t,
            availableSites: const [],
            units: Units.imperial,
            storage: storage,
            clock: () => now,
            fetchWeather: (lat, _) async {
              calls.add(lat);
              return online ? campingForecast(DateTime(2026, 12, 30)) : null;
            },
            fetchLeg:
                ({
                  required double fromLat,
                  required double fromLon,
                  required double toLat,
                  required double toLon,
                  required String targetName,
                }) async => throw UnimplementedError(),
          ),
        ),
      );
      await settle(tester);
    }

    Finder inSection(Finder f) =>
        find.descendant(of: find.byKey(const Key('trip-weather-section')), matching: f);

    testWidgets('trip in the window shows the forecast and saves it', (
      tester,
    ) async {
      await open(tester, trip());
      expect(find.byKey(const Key('trip-weather-section')), findsOneWidget);
      expect(inSection(find.text('Weather')), findsOneWidget);
      expect(find.byKey(const Key('trip-weather-night-n1')), findsOneWidget);
      expect(find.byKey(const Key('trip-weather-night-n2')), findsOneWidget);
      expect(inSection(find.textContaining('High ')), findsNWidgets(2));
      expect(inSection(find.textContaining('Updated ')), findsOneWidget);
      expect(find.byKey(const Key('trip-weather-check')), findsNothing);
      // One fetch per camp, shared with the night cards.
      expect(calls.length, 2);
      expect(storage.trip.weatherByNight, hasLength(2));
    });

    testWidgets('trip partly beyond the window shows available-on and button', (
      tester,
    ) async {
      await open(tester, trip(startDate: DateTime(2027, 1, 4), nights: 3));
      expect(find.byKey(const Key('trip-weather-beyond')), findsOneWidget);
      expect(inSection(find.textContaining('Available on')), findsWidgets);
      expect(find.byKey(const Key('trip-weather-check')), findsOneWidget);
    });

    testWidgets('trip fully beyond the window is not fetched until asked', (
      tester,
    ) async {
      await open(tester, trip(startDate: DateTime(2027, 2, 10)));
      expect(calls, isEmpty);
      expect(
        find.text(
          'Forecast for Wed, Feb 10 – Thu, Feb 11 available on Feb 4, 2027.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('trip-weather-check')), findsOneWidget);
      await tester.tap(find.byKey(const Key('trip-weather-check')));
      await settle(tester);
      expect(calls.length, 2);
      // Still beyond the window: the button stays.
      expect(find.byKey(const Key('trip-weather-check')), findsOneWidget);
    });

    testWidgets('offline shows the saved forecast with a retry', (
      tester,
    ) async {
      final t = trip();
      await open(
        tester,
        t.copyWith(weatherByNight: savedFor(t)),
        online: false,
      );
      expect(
        inSection(find.textContaining('Showing the saved forecast from')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('trip-weather-check')), findsOneWidget);
      expect(inSection(find.textContaining('High ')), findsNWidgets(2));
    });

    testWidgets('no location and no start date are explained', (tester) async {
      await open(tester, trip(nights: 0));
      expect(find.byKey(const Key('trip-weather-no-location')), findsOneWidget);
      await open(tester, trip(dated: false));
      expect(find.byKey(const Key('trip-weather-no-date')), findsOneWidget);
    });

    testWidgets('past trips keep their saved forecast and do not fetch', (
      tester,
    ) async {
      final t = trip(startDate: DateTime(2026, 12, 20));
      await open(tester, t.copyWith(weatherByNight: savedFor(t)));
      expect(calls, isEmpty);
      expect(
        inSection(find.textContaining('Last forecast from')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('trip-weather-check')), findsNothing);
    });
  });
}
