import 'dart:convert';

import 'package:atlix/services/location_weather_service.dart';
import 'package:atlix/widgets/weather/location_weather_sheet.dart';
import 'package:atlix/widgets/weather/solunar_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fixtures/open_meteo_location_weather.dart';

void main() {
  Future<void> pumpSection(
    WidgetTester tester, {
    required bool isPro,
    required VoidCallback onUpgrade,
  }) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.grey[900],
          body: SingleChildScrollView(
            child: SolunarSection(
              latitude: 44.6488,
              longitude: -63.5752,
              nowUtc: DateTime.utc(2026, 12, 31, 14),
              utcOffset: const Duration(hours: -4),
              isPro: isPro,
              onUpgrade: onUpgrade,
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('shows today periods, rating, moon and legal hours', (
    tester,
  ) async {
    await pumpSection(tester, isPro: false, onUpgrade: () {});
    expect(find.text('Solunar Times'), findsOneWidget);
    expect(find.byKey(const ValueKey('solunar-day-title')), findsOneWidget);
    expect(find.textContaining('Major'), findsWidgets);
    expect(find.textContaining('Minor'), findsWidgets);
    expect(find.byKey(const ValueKey('solunar-prime-star')), findsWidgets);
    final legal = tester.widget<Row>(
      find.byKey(const ValueKey('solunar-legal')),
    );
    expect(legal, isNotNull);
    expect(
      find.textContaining('vary by province and state'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('solunar-outlook')), findsOneWidget);
    // Free: later outlook days show a lock.
    expect(find.byIcon(Icons.lock_outline), findsWidgets);
  });

  testWidgets('free users tapping a later day get the upgrade prompt', (
    tester,
  ) async {
    var upgrades = 0;
    await pumpSection(tester, isPro: false, onUpgrade: () => upgrades++);
    final before = tester
        .widget<Text>(find.byKey(const ValueKey('solunar-day-title')))
        .data;
    await tester.tap(find.byKey(const ValueKey('solunar-day-2')));
    await tester.pump();
    expect(upgrades, 1);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('solunar-day-title'))).data,
      before,
    );
  });

  testWidgets('Pro users can open later days', (tester) async {
    var upgrades = 0;
    await pumpSection(tester, isPro: true, onUpgrade: () => upgrades++);
    expect(find.byIcon(Icons.lock_outline), findsNothing);
    await tester.tap(find.byKey(const ValueKey('solunar-day-2')));
    await tester.pump();
    expect(upgrades, 0);
    expect(find.textContaining('Jan 2'), findsWidgets);
  });

  testWidgets('weather sheet includes the solunar section offline', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LocationWeatherSheet(
            latitude: 44.6488,
            longitude: -63.5752,
            isPro: false,
            service: LocationWeatherService(
              clock: () => DateTime(2026, 12, 31, 10),
              client: MockClient((_) async {
                throw http.ClientException('offline');
              }),
            ),
            now: DateTime.utc(2026, 12, 31, 14),
            onUpgrade: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('solunar-section')), findsOneWidget);
  });

  test('fixture import stays valid', () {
    expect(jsonEncode(openMeteoFixture(days: 1)), isNotEmpty);
  });
}
