import 'dart:convert';

import 'package:atlix/models/location_weather.dart';
import 'package:atlix/models/weather_profile.dart';
import 'package:atlix/screens/saved_weather_screen.dart';
import 'package:atlix/services/location_weather_service.dart';
import 'package:atlix/services/weather_profile_service.dart';
import 'package:atlix/widgets/weather/location_weather_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fixtures/open_meteo_location_weather.dart';

LocationWeatherService _service({bool offline = false}) =>
    LocationWeatherService(
      clock: () => DateTime(2026, 12, 11, 14),
      client: MockClient((_) async {
        if (offline) throw http.ClientException('offline');
        return http.Response(jsonEncode(openMeteoFixture()), 200);
      }),
    );

final _legacy = WeatherProfile.fromJson({
  'id': 'legacy-1',
  'label': 'NW 12 mph — 10/4 6:00',
  'latitude': 45.0,
  'longitude': -63.0,
  'windSpeedMph': 12.5,
  'windDirectionDeg': 315.0,
  'targetTime': '2026-10-04T06:00:00.000',
  'fetchedAt': '2026-10-03T20:00:00.000',
});

WeatherProfile _v2() => WeatherProfile.snapshot(
  id: 'v2-1',
  name: 'Cabin Ridge',
  latitude: 45.36,
  longitude: -63.28,
  weather: LocationWeather.fromOpenMeteo(openMeteoFixture())!,
  savedAt: DateTime.now().toUtc().subtract(const Duration(hours: 2)),
);

/// In-memory stand-in for [WeatherProfileService]. Hive file IO awaited from
/// inside testWidgets' fake-async zone (and Hive.close() in tearDown) can
/// hang, so widget tests use this; Hive persistence is covered by
/// saved_weather_profile_test.dart.
class _MemoryStore extends WeatherProfileService {
  final List<WeatherProfile> _items = [];

  @override
  Future<List<WeatherProfile>> loadAll() async => List.of(_items);

  @override
  Future<void> save(WeatherProfile profile) async {
    _items.insert(0, profile);
  }

  @override
  Future<void> update(WeatherProfile profile) async {
    final i = _items.indexWhere((p) => p.id == profile.id);
    if (i < 0) {
      _items.insert(0, profile);
    } else {
      _items[i] = profile;
    }
  }

  @override
  Future<void> delete(String id) async {
    _items.removeWhere((p) => p.id == id);
  }
}

void main() {
  late _MemoryStore store;

  setUp(() {
    store = _MemoryStore();
  });

  void bigView(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  group('LocationWeatherSheet save button', () {
    Future<void> pump(
      WidgetTester tester, {
      required bool isPro,
      required List<LocationWeather> saved,
      required void Function() onUpgrade,
      bool savedMode = false,
    }) async {
      bigView(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LocationWeatherSheet(
              latitude: 45.36,
              longitude: -63.28,
              isPro: isPro,
              service: _service(),
              now: DateTime.utc(2026, 12, 11, 18),
              onUpgrade: onUpgrade,
              savedProfile: savedMode ? _v2() : null,
              onSaveSnapshot: savedMode ? null : (w) async => saved.add(w),
              onSavedProfiles: () {},
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('Pro: tapping Save for offline saves the loaded forecast', (
      tester,
    ) async {
      final saved = <LocationWeather>[];
      await pump(tester, isPro: true, saved: saved, onUpgrade: () {});
      final btn = find.byKey(const ValueKey('save-weather-snapshot'));
      expect(btn, findsOneWidget);
      expect(find.byIcon(Icons.bookmark_add_outlined), findsOneWidget);
      await tester.tap(btn);
      await tester.pump();
      expect(saved.length, 1);
      expect(saved.first.hourly, isNotEmpty);
    });

    testWidgets('Free: save and saved profiles are locked and prompt upgrade', (
      tester,
    ) async {
      final saved = <LocationWeather>[];
      var upgrades = 0;
      await pump(
        tester,
        isPro: false,
        saved: saved,
        onUpgrade: () => upgrades++,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('save-weather-snapshot')),
          matching: find.byIcon(Icons.lock_outline),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('save-weather-snapshot')));
      await tester.pump();
      expect(saved, isEmpty);
      expect(upgrades, 1);

      await tester.tap(
        find.byKey(const ValueKey('saved-weather-profiles-tile')),
      );
      await tester.pump();
      expect(upgrades, 2);
    });

    testWidgets('saved mode shows the snapshot banner and no save button', (
      tester,
    ) async {
      await pump(
        tester,
        isPro: true,
        saved: [],
        onUpgrade: () {},
        savedMode: true,
      );
      expect(
        find.byKey(const ValueKey('saved-weather-banner')),
        findsOneWidget,
      );
      expect(find.textContaining('Saved weather · 10 km area'), findsOneWidget);
      expect(find.text('Cabin Ridge'), findsOneWidget);
      expect(find.byKey(const ValueKey('save-weather-snapshot')), findsNothing);
      expect(find.text('Hourly Forecast'), findsOneWidget);
    });

    testWidgets('saved mode works offline and reports the picked hour', (
      tester,
    ) async {
      bigView(tester);
      HourlyWeather? picked;
      final p = _v2();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LocationWeatherSheet(
              latitude: p.latitude,
              longitude: p.longitude,
              isPro: true,
              service: _service(offline: true),
              savedProfile: p,
              onUpgrade: () {},
              onHourSelected: (h) => picked = h,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Hourly Forecast'), findsOneWidget);
      // Future days are available offline from the snapshot.
      await tester.tap(find.byKey(const ValueKey('day-tab-2')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('saved-hour-3')));
      await tester.pump();
      expect(picked, isNotNull);
      expect(picked!.dateKey, p.weather!.dayKeys[2]);
    });
  });

  group('SavedWeatherScreen', () {
    Future<void> pump(
      WidgetTester tester, {
      bool isPro = true,
      void Function(WeatherProfile)? onApply,
      VoidCallback? onUpgrade,
      LocationWeatherService? weather,
    }) async {
      bigView(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: SavedWeatherScreen(
            isPro: isPro,
            onApply: onApply,
            onUpgrade: onUpgrade,
            service: store,
            weatherService: weather ?? _service(),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('renders v2 snapshots and legacy wind-only records', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await store.save(_legacy);
        await store.save(_v2());
      });
      await pump(tester);
      expect(find.text('Cabin Ridge'), findsOneWidget);
      expect(find.text('NW 12 mph — 10/4 6:00'), findsOneWidget);
      expect(find.text('Wind only'), findsOneWidget);
      expect(find.textContaining('10 km area'), findsNWidgets(2));
      expect(find.textContaining('Saved 2h ago'), findsOneWidget);
      // Rich summary: condition, temperature and wind.
      expect(find.textContaining('Overcast'), findsOneWidget);
      expect(find.textContaining('32°F'), findsOneWidget);
    });

    testWidgets('tap plays back the tapped profile', (tester) async {
      await tester.runAsync(() => store.save(_v2()));
      WeatherProfile? applied;
      await pump(tester, onApply: (p) => applied = p);
      await tester.tap(find.text('Cabin Ridge'));
      await tester.pumpAndSettle();
      expect(applied?.id, 'v2-1');
    });

    testWidgets('rename updates the stored name', (tester) async {
      await tester.runAsync(() => store.save(_v2()));
      await pump(tester);
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('rename-saved-weather-field')),
        'Moose Camp',
      );
      await tester.tap(find.text('Save'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Moose Camp'), findsOneWidget);
      final all = await tester.runAsync(() => store.loadAll());
      expect(all!.single.name, 'Moose Camp');
    });

    testWidgets('refresh upgrades a legacy wind-only record to a snapshot', (
      tester,
    ) async {
      await tester.runAsync(() => store.save(_legacy));
      await pump(tester);
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Upgrade to forecast'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      final all = await tester.runAsync(() => store.loadAll());
      expect(all!.single.hasSnapshot, isTrue);
      expect(find.text('Wind only'), findsNothing);
    });

    testWidgets('refresh while offline keeps the saved forecast', (
      tester,
    ) async {
      await tester.runAsync(() => store.save(_v2()));
      await pump(tester, weather: _service(offline: true));
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Refresh forecast'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
      final all = await tester.runAsync(() => store.loadAll());
      expect(all!.single.hasSnapshot, isTrue);
    });

    testWidgets('free users see the Pro lock', (tester) async {
      await tester.runAsync(() => store.save(_v2()));
      var upgrades = 0;
      await pump(tester, isPro: false, onUpgrade: () => upgrades++);
      expect(find.text('Saved weather is a Pro feature'), findsOneWidget);
      expect(find.text('Cabin Ridge'), findsNothing);
      await tester.tap(find.text('Upgrade to Pro'));
      await tester.pumpAndSettle();
      expect(upgrades, 1);
    });

    testWidgets('empty state points to Save for offline', (tester) async {
      await pump(tester);
      expect(find.text('No saved weather yet'), findsOneWidget);
      expect(find.textContaining('Save for offline'), findsOneWidget);
    });
  });
}
