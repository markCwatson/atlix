import 'dart:io';

import 'package:atlix/models/camping_trip.dart';
import 'package:atlix/models/location_weather.dart';
import 'package:atlix/screens/camping/camping_trip_detail_screen.dart';
import 'package:atlix/services/camping/camping_storage_service.dart';
import 'package:atlix/services/camping/camping_trip_forecast.dart';
import 'package:atlix/services/units.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'camping_plan_fixtures.dart';

final now = DateTime(2026, 12, 30, 10);

CampingTripNight night(int n, {double lat = 44.5, String? name}) =>
    CampingTripNight(
      id: 'n$n',
      nightNumber: n,
      campName: name ?? 'Camp $n',
      lat: lat,
      lon: -63.5,
    );

CampingTrip trip({
  DateTime? start = null,
  bool dated = true,
  int nights = 2,
  List<CampingTripNight>? camps,
  CampingTripStatus status = CampingTripStatus.planned,
  CampingTripForecast? forecast,
  DateTime? startDate,
}) {
  final s = startDate ?? (dated ? DateTime(2027, 1, 1) : null);
  return CampingTrip(
    id: 'trip-1',
    name: 'Winter Camp',
    startDate: s,
    nights: camps ?? [for (var i = 1; i <= nights; i++) night(i)],
    status: status,
    startedAt: status == CampingTripStatus.planned
        ? null
        : DateTime(2026, 12, 1),
    endedAt: status == CampingTripStatus.completed
        ? DateTime(2026, 12, 3)
        : null,
    tripForecast: forecast,
    createdAt: DateTime(2026, 12, 1),
    updatedAt: DateTime(2026, 12, 2),
  );
}

/// A 16-day forecast starting on [first].
LocationWeather forecast16(DateTime first) => campingForecast(first);

void main() {
  group('window and date logic', () {
    test('window is 16 days: today through 15 days ahead', () {
      expect(CampingTripForecastPlanner.forecastDays, 16);
      expect(
        CampingTripForecastPlanner.windowFor(DateTime(2026, 12, 29), now),
        TripDayWindow.past,
      );
      expect(
        CampingTripForecastPlanner.windowFor(DateTime(2026, 12, 30), now),
        TripDayWindow.inRange,
      );
      expect(
        CampingTripForecastPlanner.windowFor(DateTime(2027, 1, 14), now),
        TripDayWindow.inRange,
      );
      expect(
        CampingTripForecastPlanner.windowFor(DateTime(2027, 1, 15), now),
        TripDayWindow.beyond,
      );
    });

    test('available-on is 15 days before the trip day', () {
      expect(
        CampingTripForecastPlanner.availableOn(DateTime(2027, 1, 20)),
        DateTime(2027, 1, 5),
      );
      // Across a month and a DST change.
      expect(
        CampingTripForecastPlanner.availableOn(DateTime(2027, 3, 20)),
        DateTime(2027, 3, 5),
      );
    });

    test('trip days run from the first night through the leaving day', () {
      final days = CampingTripForecastPlanner.tripDays(
        trip(camps: [night(1), night(2, lat: 45.0)]),
      );
      expect(days.length, 3);
      expect(days.map((d) => d.dateKey), [
        '2027-01-01',
        '2027-01-02',
        '2027-01-03',
      ]);
      expect(days[0].camp.id, 'n1');
      expect(days[1].camp.id, 'n2');
      expect(days[2].camp.id, 'n2');
    });

    test('no start date or no nights means no trip days', () {
      expect(CampingTripForecastPlanner.tripDays(trip(dated: false)), isEmpty);
      expect(CampingTripForecastPlanner.tripDays(trip(nights: 0)), isEmpty);
      expect(
        CampingTripForecastPlanner.shouldFetch(trip(nights: 0), now),
        false,
      );
    });

    test('past and completed trips are not fetched', () {
      final past = trip(startDate: DateTime(2026, 12, 20));
      expect(CampingTripForecastPlanner.isPastTrip(past, now), true);
      expect(CampingTripForecastPlanner.shouldFetch(past, now), false);
      // Leaving today: still current.
      final leaving = trip(startDate: DateTime(2026, 12, 28));
      expect(CampingTripForecastPlanner.isPastTrip(leaving, now), false);
      final done = trip(status: CampingTripStatus.completed);
      expect(CampingTripForecastPlanner.shouldFetch(done, now), false);
    });

    test('spots to fetch skip trips entirely beyond the window', () {
      expect(
        CampingTripForecastPlanner.spotsToFetch(
          trip(startDate: DateTime(2027, 2, 1)),
          now,
        ),
        isEmpty,
      );
      final partial = trip(
        startDate: DateTime(2027, 1, 13),
        camps: [night(1), night(2, lat: 45.0), night(3, lat: 46.0)],
      );
      expect(CampingTripForecastPlanner.spotsToFetch(partial, now).length, 3);
    });

    test('window judged on the fetched forecast days', () {
      final w = forecast16(DateTime(2026, 12, 30));
      expect(w.daily.length, 7);
      expect(
        CampingTripForecastPlanner.windowIn(DateTime(2027, 1, 6), w, now),
        TripDayWindow.beyond,
      );
      expect(
        CampingTripForecastPlanner.windowIn(DateTime(2027, 1, 5), w, now),
        TripDayWindow.inRange,
      );
    });
  });

  group('persistence', () {
    late Directory tmp;
    late CampingStorageService storage;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('atlix_trip_weather_');
      Hive.init(tmp.path);
      storage = CampingStorageService(
        boxPrefix: 't_${DateTime.now().microsecondsSinceEpoch}_',
      );
    });
    tearDown(() async {
      await Hive.close();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    CampingTripForecast saved() => CampingTripForecast(
      fetchedAt: DateTime.utc(2026, 12, 30, 13),
      days: const [
        CampingTripForecastDay(
          dateKey: '2027-01-01',
          campName: 'Camp 1',
          lat: 44.5,
          lon: -63.5,
          highF: 30,
          lowF: 12,
          weatherCode: 3,
          precipitationIn: 0.1,
          precipitationProbability: 60,
          windSpeedMph: 14,
          windDirectionDeg: 270,
          overnightLowF: 9,
        ),
      ],
    );

    test('trip forecast round-trips through JSON', () {
      final t = trip(forecast: saved());
      final back = CampingTrip.fromJson(t.toJson());
      expect(back.tripForecast, saved());
      expect(back, t);
    });

    test('old trips without a forecast still load', () {
      final json = trip().toJson();
      expect(json.containsKey('tripForecast'), false);
      expect(CampingTrip.fromJson(json).tripForecast, isNull);
    });

    test('a damaged forecast never blocks loading the trip', () {
      final json = trip().toJson();
      json['tripForecast'] = {'fetchedAt': 'nope', 'days': 'bad'};
      expect(CampingTrip.fromJson(json).tripForecast, isNull);
      json['tripForecast'] = {
        'fetchedAt': '2026-12-30T13:00:00Z',
        'days': [
          {'dateKey': '2027-01-01'},
          saved().days.first.toJson(),
          'junk',
        ],
      };
      expect(CampingTrip.fromJson(json).tripForecast!.days.length, 1);
    });

    test('copyWith keeps, replaces and clears the forecast', () {
      final t = trip(forecast: saved());
      expect(t.copyWith(name: 'x').tripForecast, saved());
      expect(t.copyWith(clearTripForecast: true).tripForecast, isNull);
    });

    test('saving a forecast keeps updatedAt and survives reload', () async {
      final t = trip();
      await storage.saveTrip(t);
      final stored = await storage.updateTripForecast(t.id, (_) => saved());
      expect(stored!.tripForecast, saved());
      expect(stored.updatedAt, t.updatedAt);
      final back = await storage.loadTrip(t.id);
      expect(back!.tripForecast, saved());
      expect(back.updatedAt, t.updatedAt);
    });

    test('merge keeps saved days the fetch did not cover', () {
      final t = trip(
        startDate: DateTime(2026, 12, 29),
        forecast: CampingTripForecast(
          fetchedAt: DateTime.utc(2026, 12, 28),
          days: [
            saved().days.first,
            const CampingTripForecastDay(
              dateKey: '2026-12-29',
              campName: 'Camp 1',
              lat: 44.5,
              lon: -63.5,
              highF: 20,
              lowF: 5,
              weatherCode: 0,
              precipitationIn: 0,
            ),
          ],
        ),
      );
      final merged = CampingTripForecastPlanner.merge(
        trip: t,
        fetched: {'44.5,-63.5': forecast16(DateTime(2026, 12, 30))},
        fetchedAt: {'44.5,-63.5': now},
        now: now,
      )!;
      // Dec 29 is before the fetched forecast, so its saved copy stays.
      expect(merged.dayFor('2026-12-29')!.highF, 20);
      expect(merged.dayFor('2027-01-01'), isNotNull);
      expect(merged.fetchedAt, now);
    });

    test('a changed camp does not reuse the old camp forecast', () {
      final t = trip(camps: [night(1, lat: 40.0), night(2)], forecast: saved());
      expect(
        CampingTripForecastPlanner.savedDay(
          t,
          CampingTripForecastPlanner.tripDays(t).first,
        ),
        isNull,
      );
    });

    test('background sync fetches a saved trip once per plan', () async {
      final sync = CampingTripForecastSync.instance;
      var calls = 0;
      sync.enabled = true;
      sync.clock = () => now;
      sync.fetchOverride = (_, _) async {
        calls++;
        return forecast16(DateTime(2026, 12, 30));
      };
      addTearDown(() {
        sync.enabled = false;
        sync.clock = null;
        sync.fetchOverride = null;
      });
      final t = trip();
      await storage.saveTrip(t);
      await sync.refresh(storage, t.id);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final back = await storage.loadTrip(t.id);
      expect(back!.tripForecast, isNotNull);
      expect(back.tripForecast!.dayFor('2027-01-02'), isNotNull);
      final before = calls;
      await storage.saveTrip(back.copyWith(name: 'Renamed'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(calls, before);
    });
  });

  group('trip details Weather section', () {
    late Directory tmp;
    late CampingStorageService storage;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('atlix_trip_weather_ui_');
      Hive.init(tmp.path);
      storage = CampingStorageService(
        boxPrefix: 'u_${DateTime.now().microsecondsSinceEpoch}_',
      );
    });
    tearDown(() async {
      await Hive.close();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    Future<void> open(
      WidgetTester tester,
      CampingTrip t, {
      required Future<LocationWeather?> Function(double, double) fetch,
    }) async {
      await storage.saveTrip(t);
      tester.view.physicalSize = const Size(1200, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: CampingTripDetailScreen(
            trip: t,
            availableSites: const [],
            units: Units.imperial,
            storage: storage,
            clock: () => now,
            fetchWeather: (_, _) async => null,
            fetchTripWeather: fetch,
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
      await tester.pumpAndSettle();
    }

    testWidgets('trip in the window shows the forecast and saves it', (
      tester,
    ) async {
      var calls = 0;
      await open(
        tester,
        trip(),
        fetch: (_, _) async {
          calls++;
          return forecast16(DateTime(2026, 12, 30));
        },
      );
      expect(find.byKey(const Key('trip-weather-section')), findsOneWidget);
      expect(find.text('Weather'), findsOneWidget);
      expect(find.byKey(const Key('trip-weather-day-1')), findsOneWidget);
      expect(find.byKey(const Key('trip-weather-day-3')), findsOneWidget);
      expect(find.textContaining('Updated '), findsOneWidget);
      expect(find.byKey(const Key('trip-weather-check')), findsNothing);
      expect(calls, 1);
      final stored = await storage.loadTrip('trip-1');
      expect(stored!.tripForecast, isNotNull);
      expect(stored.tripForecast!.days.length, 3);
    });

    testWidgets('trip partly beyond the window shows available-on and button', (
      tester,
    ) async {
      await open(
        tester,
        trip(startDate: DateTime(2027, 1, 12), nights: 4),
        fetch: (_, _) async => forecast16(DateTime(2026, 12, 30)),
      );
      expect(find.byKey(const Key('trip-weather-beyond')), findsOneWidget);
      expect(find.textContaining('available on'), findsWidgets);
      expect(find.byKey(const Key('trip-weather-check')), findsOneWidget);
    });

    testWidgets('trip fully beyond the window is not fetched until asked', (
      tester,
    ) async {
      var calls = 0;
      await open(
        tester,
        trip(startDate: DateTime(2027, 2, 10)),
        fetch: (_, _) async {
          calls++;
          return forecast16(DateTime(2026, 12, 30));
        },
      );
      expect(calls, 0);
      expect(
        find.text(
          'Forecast for Thu, Feb 11 – Sat, Feb 13 available on Jan 27, 2027.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('trip-weather-check')), findsOneWidget);
      await tester.tap(find.byKey(const Key('trip-weather-check')));
      await tester.pumpAndSettle();
      expect(calls, 1);
    });

    testWidgets('offline shows the saved forecast with a retry', (
      tester,
    ) async {
      final t = trip();
      final withForecast = t.copyWith(
        tripForecast: CampingTripForecastPlanner.merge(
          trip: t,
          fetched: {'44.5,-63.5': forecast16(DateTime(2026, 12, 30))},
          fetchedAt: {'44.5,-63.5': DateTime(2026, 12, 29, 18)},
          now: now,
        ),
      );
      await open(tester, withForecast, fetch: (_, _) async => null);
      expect(
        find.textContaining("Couldn't update. Saved forecast from"),
        findsOneWidget,
      );
      expect(find.byKey(const Key('trip-weather-check')), findsOneWidget);
      expect(find.textContaining('High '), findsWidgets);
    });

    testWidgets('no location and no start date are explained', (tester) async {
      await open(tester, trip(nights: 0), fetch: (_, _) async => null);
      expect(find.byKey(const Key('trip-weather-no-location')), findsOneWidget);
      await open(tester, trip(dated: false), fetch: (_, _) async => null);
      expect(find.byKey(const Key('trip-weather-no-date')), findsOneWidget);
    });

    testWidgets('past trips keep their saved forecast and do not fetch', (
      tester,
    ) async {
      var calls = 0;
      final t = trip(
        startDate: DateTime(2026, 12, 20),
        forecast: CampingTripForecast(
          fetchedAt: DateTime.utc(2026, 12, 19),
          days: [
            CampingTripForecastDay(
              dateKey: '2026-12-20',
              campName: 'Camp 1',
              lat: 44.5,
              lon: -63.5,
              highF: 25,
              lowF: 10,
              weatherCode: 0,
              precipitationIn: 0,
            ),
          ],
        ),
      );
      await open(
        tester,
        t,
        fetch: (_, _) async {
          calls++;
          return null;
        },
      );
      expect(calls, 0);
      expect(find.textContaining('Last forecast from'), findsOneWidget);
      expect(find.byKey(const Key('trip-weather-check')), findsNothing);
    });
  });
}
