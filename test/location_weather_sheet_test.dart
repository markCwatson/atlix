import 'dart:convert';

import 'package:atlix/services/location_weather_service.dart';
import 'package:atlix/widgets/weather/location_weather_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fixtures/open_meteo_location_weather.dart';

LocationWeatherService _service({bool offline = false, int days = 10}) =>
    LocationWeatherService(
      clock: () => DateTime(2026, 12, 11, 14),
      client: MockClient((_) async {
        if (offline) throw http.ClientException('offline');
        return http.Response(jsonEncode(openMeteoFixture(days: days)), 200);
      }),
    );

void main() {
  late int upgrades;
  late List<bool> overlayChanges;
  late int manualTaps;

  setUp(() {
    upgrades = 0;
    overlayChanges = [];
    manualTaps = 0;
  });

  Future<void> pump(
    WidgetTester tester, {
    required bool isPro,
    bool offline = false,
  }) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.grey[900],
          body: LocationWeatherSheet(
            latitude: 45.36,
            longitude: -63.28,
            isPro: isPro,
            service: _service(offline: offline),
            now: DateTime.utc(2026, 12, 11, 18),
            onUpgrade: () => upgrades++,
            onWindOverlayChanged: (on, _) => overlayChanges.add(on),
            onManualWind: () => manualTaps++,
            onSavedProfiles: () {},
            onForecastTime: () {},
            onPickOnMap: () {},
          ),
        ),
      ),
    );
    await tester.pump(); // fetch completes
    await tester.pump();
  }

  testWidgets('shows current conditions, stats and sun times', (tester) async {
    await pump(tester, isPro: false);
    expect(find.text('45.36°N, 63.28°W'), findsOneWidget);
    expect(find.text('32°F'), findsWidgets);
    expect(find.text('H:33°F | L:31°F'), findsOneWidget);
    expect(find.text('Feels like 26°F'), findsOneWidget);
    expect(find.text('N 11 mph'), findsOneWidget);
    expect(find.text('0.06 in'), findsWidgets);
    expect(find.text('29.41 inHg'), findsOneWidget);
    expect(find.text('Sunrise'), findsOneWidget);
    expect(find.text('Sunset'), findsOneWidget);
    expect(find.text('Today'), findsWidgets);
    expect(find.text('Tomorrow'), findsWidgets);
    expect(find.text('Sun 12/13'), findsWidgets);
    expect(find.text('10-Day Forecast'), findsOneWidget);
    expect(find.byKey(const ValueKey('daily-row-9')), findsOneWidget);
    expect(find.text('2 PM'), findsOneWidget);
  });

  testWidgets('free user: Today unlocked, future days + overlay locked', (
    tester,
  ) async {
    await pump(tester, isPro: false);
    expect(find.byKey(const ValueKey('hourly-2026-12-11')), findsOneWidget);
    // 9 locked day tabs (days 2..10) + overlay + forecast time + saved profiles.
    expect(find.byIcon(Icons.lock), findsNWidgets(12));

    await tester.tap(find.byKey(const ValueKey('day-tab-1')));
    await tester.pump();
    expect(upgrades, 1);
    expect(find.byKey(const ValueKey('hourly-2026-12-11')), findsOneWidget);

    expect(find.byType(Switch), findsNothing);
    await tester.tap(find.byKey(const ValueKey('wind-overlay-tile')));
    await tester.pump();
    expect(upgrades, 2);
    expect(overlayChanges, isEmpty);
  });

  testWidgets('pro user: switches all 7 days and toggles wind overlay', (
    tester,
  ) async {
    await pump(tester, isPro: true);
    expect(find.byIcon(Icons.lock), findsNothing);
    const days = [
      '2026-12-11',
      '2026-12-12',
      '2026-12-13',
      '2026-12-14',
      '2026-12-15',
      '2026-12-16',
      '2026-12-17',
    ];
    for (var i = 0; i < days.length; i++) {
      await tester.ensureVisible(find.byKey(ValueKey('day-tab-$i')));
      await tester.tap(find.byKey(ValueKey('day-tab-$i')));
      await tester.pump();
      expect(find.byKey(ValueKey('hourly-${days[i]}')), findsOneWidget);
    }
    expect(upgrades, 0);

    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(overlayChanges, [true]);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(overlayChanges, [true, false]);
  });

  testWidgets('offline: still shows sun times and wind tools', (tester) async {
    await pump(tester, isPro: false, offline: true);
    expect(find.textContaining('Weather unavailable offline'), findsOneWidget);
    expect(find.text('Sunrise'), findsOneWidget);
    expect(find.text('Sunset'), findsOneWidget);
    expect(find.text('Hourly Forecast'), findsNothing);
    expect(find.text('Manual Wind Entry'), findsOneWidget);
    expect(find.text('Saved Weather Profiles'), findsOneWidget);
    await tester.tap(find.text('Manual Wind Entry'));
    await tester.pump();
    expect(manualTaps, 1);
  });

  test('formatting helpers', () {
    expect(
      LocationWeatherSheet.formatCoords(45.3612, -63.2799),
      '45.36°N, 63.28°W',
    );
    expect(LocationWeatherSheet.dayLabel('2026-12-13', 2), 'Sun 12/13');
    expect(
      LocationWeatherSheet.hourLabel(DateTime(2026, 1, 1, 0), use24h: false),
      '12 AM',
    );
    expect(
      LocationWeatherSheet.hourLabel(DateTime(2026, 1, 1, 14), use24h: true),
      '14:00',
    );
  });
}
