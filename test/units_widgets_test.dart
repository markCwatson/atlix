import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/models/activity_profile.dart';
import 'package:atlix/models/gpx_route.dart';
import 'package:atlix/models/unit_system.dart';
import 'package:atlix/services/location_weather_service.dart';
import 'package:atlix/services/units.dart';
import 'package:atlix/services/units_service.dart';
import 'package:atlix/widgets/gpx/active_route_card.dart';
import 'package:atlix/widgets/settings_sheet.dart';
import 'package:atlix/widgets/weather/location_weather_sheet.dart';

import 'fixtures/open_meteo_location_weather.dart';

final _route = GpxRoute(
  id: 'r1',
  name: 'Ridge Loop',
  importedAt: DateTime(2024),
  segments: const [
    [
      GpxPoint(lat: 45.0, lon: -63.0, elevationMeters: 100),
      GpxPoint(lat: 45.01, lon: -63.0, elevationMeters: 200),
      GpxPoint(lat: 45.02, lon: -63.0, elevationMeters: 150),
    ],
  ],
);

LocationWeatherService _weatherService() => LocationWeatherService(
  clock: () => DateTime(2026, 12, 11, 14),
  client: MockClient(
    (_) async => http.Response(jsonEncode(openMeteoFixture()), 200),
  ),
);

void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('atlix_hive_');
    Hive.init(dir.path);
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Widget host(UnitsCubit cubit, Widget child) => BlocProvider.value(
    value: cubit,
    child: MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(backgroundColor: Colors.grey[900], body: child),
    ),
  );

  Future<void> tapAsync(WidgetTester tester, Finder f) async {
    await tester.runAsync(() async {
      await tester.tap(f);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
  }

  testWidgets('Units section toggles update the cubit', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final cubit = UnitsCubit(UnitsService(), countryCode: 'US');
    addTearDown(cubit.close);

    await tester.pumpWidget(
      host(cubit, const SingleChildScrollView(child: UnitsSettingsSection())),
    );
    expect(find.text('UNITS'), findsOneWidget);
    expect(find.text('Distance & Elevation'), findsOneWidget);
    expect(find.text('mi · ft · mph · in · inHg'), findsOneWidget);
    expect(find.byKey(const ValueKey('units-ballistics-note')), findsOneWidget);

    await tapAsync(tester, find.byKey(const ValueKey('units-system-metric')));
    expect(cubit.state, Units.metric);
    expect(find.text('km · m · km/h · mm · hPa'), findsOneWidget);

    await tapAsync(
      tester,
      find.byKey(const ValueKey('units-temperature-fahrenheit')),
    );
    expect(cubit.state.system, MeasurementSystem.metric);
    expect(cubit.state.temperature, TemperatureUnit.fahrenheit);

    await tapAsync(tester, find.byKey(const ValueKey('units-system-imperial')));
    expect(cubit.state, Units.imperial);
  });

  testWidgets('SettingsSheet includes the Units section', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final cubit = UnitsCubit(UnitsService(), countryCode: 'CA');
    addTearDown(cubit.close);
    await tester.pumpWidget(
      host(
        cubit,
        SettingsSheet(current: ActivityProfile.all, onSelect: (_) {}),
      ),
    );
    expect(find.text('ACTIVITY PROFILE'), findsOneWidget);
    expect(find.text('UNITS'), findsOneWidget);
    expect(find.text('Imperial'), findsOneWidget);
    expect(find.text('Metric'), findsOneWidget);
    expect(find.text('°F'), findsOneWidget);
    expect(find.text('°C'), findsOneWidget);
  });

  testWidgets('weather sheet follows the chosen units', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final cubit = UnitsCubit(UnitsService(), countryCode: 'US');
    addTearDown(cubit.close);
    await tester.pumpWidget(
      host(
        cubit,
        LocationWeatherSheet(
          latitude: 45.36,
          longitude: -63.28,
          isPro: false,
          service: _weatherService(),
          now: DateTime.utc(2026, 12, 11, 18),
          onUpgrade: () {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('32°F'), findsWidgets);
    expect(find.text('N 11 mph'), findsOneWidget);
    expect(find.text('29.41 inHg'), findsOneWidget);

    await tester.runAsync(() => cubit.setSystem(MeasurementSystem.metric));
    await tester.pump();
    expect(find.text('0°C'), findsWidgets);
    expect(find.text('32°F'), findsNothing);
    expect(find.text('N 18 km/h'), findsOneWidget);
    expect(find.text('996 hPa'), findsOneWidget);
    expect(find.textContaining(' mm'), findsWidgets);

    // °F override while staying metric.
    await tester.runAsync(
      () => cubit.setTemperature(TemperatureUnit.fahrenheit),
    );
    await tester.pump();
    expect(find.text('32°F'), findsWidgets);
    expect(find.text('N 18 km/h'), findsOneWidget);
  });

  testWidgets('route card switches between mi/ft and km/m', (tester) async {
    final cubit = UnitsCubit(UnitsService(), countryCode: 'US');
    addTearDown(cubit.close);
    await tester.pumpWidget(
      host(
        cubit,
        Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            width: 320,
            child: ActiveRouteCard(
              route: _route,
              visible: true,
              position: () => null,
              onVisibleChanged: (_) {},
              onClose: () {},
              onDownload: () {},
            ),
          ),
        ),
      ),
    );
    // ~2.22 km route, 100 m gain / 50 m loss.
    expect(find.text('1.4 mi'), findsOneWidget);
    await tester.tap(find.text('Ridge Loop'));
    await tester.pump();
    expect(find.textContaining('↑328 ft'), findsOneWidget);

    await tester.runAsync(() => cubit.setSystem(MeasurementSystem.metric));
    await tester.pump();
    expect(find.text('2.2 km'), findsOneWidget);
    expect(find.textContaining('↑100 m'), findsOneWidget);
    expect(find.textContaining(' ft'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
