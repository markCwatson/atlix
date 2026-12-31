import 'dart:convert';
import 'dart:io';

import 'package:atlix/models/camping_trip.dart';
import 'package:atlix/models/location_weather.dart';
import 'package:atlix/screens/camping/camping_trip_detail_screen.dart';
import 'package:atlix/services/camping/camping_forecast.dart';
import 'package:atlix/services/camping/camping_trip_weather_sync.dart';
import 'package:atlix/services/location_weather_service.dart';
import 'package:atlix/services/camping/camping_storage_service.dart';
import 'package:atlix/services/units.dart';
import 'package:atlix/widgets/camping/camping_trip_weather_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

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

/// A 16-day forecast starting on [first], like the camping fetch returns.
LocationWeather forecast16(DateTime first) {
  final base = campingForecast(first);
  return LocationWeather(
    latitude: base.latitude,
    longitude: base.longitude,
    utcOffsetSeconds: base.utcOffsetSeconds,
    pressureTrend: base.pressureTrend,
    current: base.current,
    hourly: base.hourly,
    daily: [
      for (var d = 0; d < 16; d++)
        DailyWeather(
          dateKey: campingDateKey(campingAddDays(first, d)),
          highF: 30.0 + d,
          lowF: 15.0 + d,
          weatherCode: 0,
          precipitationIn: 0,
        ),
    ],
  );
}

CampingTripNight night(int n, {double? lat}) => CampingTripNight(
  id: 'n$n',
  nightNumber: n,
  campName: 'Camp $n',
  lat: lat ?? 44.0 + n / 10,
  lon: -63.5,
);

CampingTrip trip({
  String id = 'trip-1',
  bool dated = true,
  int nights = 2,
  DateTime? startDate,
  CampingTripStatus status = CampingTripStatus.planned,
  List<CampingNightWeather> weather = const [],
}) => CampingTrip(
  id: id,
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
  test('available-on is the first day of the 16-day window', () {
    expect(CampingForecast.forecastDays, 16);
    expect(
      CampingTripWeatherSection.availableOn(DateTime(2027, 1, 20)),
      DateTime(2027, 1, 5),
    );
    // Across a month and a DST change.
    expect(
      CampingTripWeatherSection.availableOn(DateTime(2027, 3, 20)),
      DateTime(2027, 3, 5),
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
              return online ? forecast16(DateTime(2026, 12, 30)) : null;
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
      await open(tester, trip(startDate: DateTime(2027, 1, 13), nights: 3));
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
          'Forecast for Wed, Feb 10 – Thu, Feb 11 available on Jan 26, 2027.',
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

  group('fetch on creation or save', () {
    late Directory tmp;
    late CampingStorageService storage;
    late CampingTripWeatherSync sync;
    late List<double> calls;
    late bool online;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('atlix_trip_weather_sync_');
      Hive.init(tmp.path);
      storage = CampingStorageService(
        boxPrefix: 's_${DateTime.now().microsecondsSinceEpoch}_',
      );
      sync = CampingTripWeatherSync.instance;
      calls = [];
      online = true;
      sync.enabled = true;
      sync.resetForTests();
      sync.clock = () => now;
      sync.fetchOverride = (lat, _) async {
        calls.add(lat);
        return online ? forecast16(DateTime(2026, 12, 30)) : null;
      };
    });
    tearDown(() async {
      sync.enabled = false;
      sync.clock = null;
      sync.fetchOverride = null;
      await Hive.close();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    Future<void> settleBackground() =>
        Future<void>.delayed(const Duration(milliseconds: 80));

    test('creating a trip in the window saves its night forecasts', () async {
      await storage.saveTrip(trip());
      await settleBackground();
      final back = await storage.loadTrip('trip-1');
      expect(back!.weatherByNight, hasLength(2));
      expect(back.savedWeather(0)!.dateKey, '2027-01-01');
      expect(back.updatedAt, DateTime(2026, 12, 2));
      expect(calls.length, 2);
      // Saving again without changing dates or camps doesn't refetch.
      await storage.saveTrip(back.copyWith(name: 'Renamed'));
      await settleBackground();
      expect(calls.length, 2);
    });

    test('a trip 1 to 2 weeks out is inside the 16-day window', () async {
      await storage.saveTrip(trip(startDate: DateTime(2027, 1, 10)));
      await settleBackground();
      final back = await storage.loadTrip('trip-1');
      expect(back!.weatherByNight, hasLength(2));
    });

    test('trips beyond the window, undated, without camps or past are not fetched',
        () async {
      await storage.saveTrip(
        trip(id: 'far', startDate: DateTime(2027, 2, 10)),
      );
      await storage.saveTrip(trip(id: 'undated', dated: false));
      await storage.saveTrip(trip(id: 'nocamp', nights: 0));
      await storage.saveTrip(
        trip(id: 'past', startDate: DateTime(2026, 12, 20)),
      );
      await settleBackground();
      expect(calls, isEmpty);
    });

    test('offline creation saves nothing and retries on the next save', () async {
      online = false;
      await storage.saveTrip(trip());
      await settleBackground();
      expect((await storage.loadTrip('trip-1'))!.weatherByNight, isEmpty);
      online = true;
      await storage.saveTrip((await storage.loadTrip('trip-1'))!);
      await settleBackground();
      expect((await storage.loadTrip('trip-1'))!.weatherByNight, hasLength(2));
    });

    test('saving an older copy keeps a newer background forecast', () async {
      final t = trip();
      await storage.saveTrip(t);
      await settleBackground();
      await storage.saveTrip(t.copyWith(name: 'Edited'));
      final back = await storage.loadTrip('trip-1');
      expect(back!.name, 'Edited');
      expect(back.weatherByNight, hasLength(2));
    });
  });

  test('camping asks Open-Meteo for 16 days; other screens keep 10', () {
    expect(
      LocationWeatherService.buildUri(46.8, -60.8, forecastDays: 16).toString(),
      contains('forecast_days=16'),
    );
    expect(
      LocationWeatherService.buildUri(46.8, -60.8).toString(),
      contains('forecast_days=10'),
    );
    expect(
      LocationWeatherService.cacheKey(46.8, -60.8, forecastDays: 16),
      isNot(LocationWeatherService.cacheKey(46.8, -60.8)),
    );
  });
}
