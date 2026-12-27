import 'dart:io';

import 'package:atlix/models/camping_trip.dart';
import 'package:atlix/models/campsite.dart';
import 'package:atlix/models/location_weather.dart';
import 'package:atlix/screens/camping/camping_trip_detail_screen.dart';
import 'package:atlix/services/camping/camping_storage_service.dart';
import 'package:atlix/services/units.dart';
import 'package:atlix/services/waypoint_directions_service.dart';
import 'package:atlix/widgets/camping/camping_menu_sheet.dart';
import 'package:atlix/widgets/camping/campsite_info_sheet.dart';
import 'package:atlix/widgets/settings_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  group('CampingMenuSheet & Pro gating', () {
    testWidgets('free user sees Pro locks and tapping triggers onUpgrade', (tester) async {
      var upgrades = 0;
      var toggles = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: CampingMenuSheet(
                isPro: false,
                layerEnabled: false,
                visibleSiteCount: 0,
                downloadedAreaCount: 0,
                filter: CampsiteFilter.empty,
                onToggleLayer: () => toggles++,
                onDownloadArea: () {},
                onFilters: () {},
                onNearestCamps: () {},
                onMyCamps: () {},
                onCampingTrips: () {},
                onUpgrade: () => upgrades++,
              ),
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('pro-lock')), findsNWidgets(6));
      await tester.tap(find.byKey(const Key('camping-option-layer')));
      expect(upgrades, 1);
      expect(toggles, 0);
      expect(find.byKey(const Key('camping-disclaimer-banner')), findsOneWidget);
    });

    testWidgets('Pro user sees ON badge and can invoke options', (tester) async {
      var toggles = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: CampingMenuSheet(
                isPro: true,
                layerEnabled: true,
                visibleSiteCount: 42,
                downloadedAreaCount: 2,
                filter: const CampsiteFilter(feeFilter: CampsiteFeeFilter.freeOnly),
                onToggleLayer: () => toggles++,
                onDownloadArea: () {},
                onFilters: () {},
                onNearestCamps: () {},
                onMyCamps: () {},
                onCampingTrips: () {},
                onUpgrade: () {},
              ),
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('pro-lock')), findsNothing);
      expect(find.byKey(const ValueKey('sheet-option-on')), findsNWidgets(2));
      expect(find.text('Showing 42 campsites on map'), findsOneWidget);
      await tester.tap(find.byKey(const Key('camping-option-layer')));
      expect(toggles, 1);
    });
  });

  group('CampsiteInfoSheet', () {
    testWidgets('shows details, sunrise/sunset, overnight low, attribution & disclaimer', (tester) async {
      const site = Campsite(
        id: 'pc_cg_tunnel',
        source: CampsiteSource.parksCanada,
        name: 'Tunnel Mountain Village I',
        type: CampsiteType.developed,
        fee: CampsiteFee.fee,
        reservable: true,
        tent: true,
        url: 'https://parks.canada.ca/pn-np/ab/banff/activ/camping',
        lat: 51.192,
        lon: -115.524,
        agency: 'Parks Canada',
        siteCount: 120,
      );
      final fakeWeather = LocationWeather(
        latitude: 51.192,
        longitude: -115.524,
        utcOffsetSeconds: -21600,
        pressureTrend: PressureTrend.steady,
        current: CurrentWeather(
          time: DateTime(2026, 7, 15, 12),
          temperatureF: 68,
          feelsLikeF: 68,
          weatherCode: 0,
          precipitationIn: 0,
          pressureInHg: 29.9,
          windSpeedMph: 5,
          windDirectionDeg: 180,
          isDay: true,
        ),
        hourly: const [],
        daily: const [
          DailyWeather(
            dateKey: '2026-07-15',
            highF: 72,
            lowF: 41,
            weatherCode: 0,
            precipitationIn: 0,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: CampsiteInfoSheet(
              site: site,
              units: Units.imperial,
              distanceMeters: 3218.7,
              now: DateTime.utc(2026, 7, 15, 18),
              fetchWeather: (_, _) async => fakeWeather,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Tunnel Mountain Village I'), findsOneWidget);
      expect(find.text('Developed Campground'), findsOneWidget);
      expect(find.text('Reservable'), findsOneWidget);
      expect(find.text('120 sites'), findsOneWidget);
      expect(find.text('Sunrise'), findsOneWidget);
      expect(find.text('Sunset'), findsOneWidget);
      expect(find.text('Overnight Low'), findsOneWidget);
      expect(find.text('41°F'), findsOneWidget);
      expect(
        find.text('Contains information licensed under the Open Government Licence – Canada (Parks Canada)'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('campsite-disclaimer')), findsOneWidget);
    });
  });

  group('CampingTripDetailScreen & packing checklist', () {
    late Directory tmpDir;
    late CampingStorageService storage;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('atlix_trip_widget_');
      Hive.init(tmpDir.path);
      storage = CampingStorageService(boxPrefix: 'w_${DateTime.now().microsecondsSinceEpoch}_');
    });

    tearDown(() async {
      await Hive.close();
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });

    testWidgets('shows nights, route leg, weather, and interactive packing list', (tester) async {
      final now = DateTime(2026, 12, 26);
      final trip = CampingTrip(
        id: 't1',
        name: 'Utah Overland',
        nights: const [
          CampingTripNight(id: 'n1', nightNumber: 1, campName: 'Cowboy Camp', lat: 38.56, lon: -109.79, sourceLabel: 'BLM (UT)'),
          CampingTripNight(id: 'n2', nightNumber: 2, campName: 'Bridger Jack Mesa', lat: 38.08, lon: -109.59, sourceLabel: 'BLM (UT)'),
        ],
        packingList: defaultCampingPackingList(),
        createdAt: now,
        updatedAt: now,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: CampingTripDetailScreen(
            trip: trip,
            availableSites: const [],
            storage: storage,
            fetchWeather: (_, _) async => null,
            fetchLeg: ({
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

      expect(find.text('Cowboy Camp'), findsOneWidget);
      expect(find.text('Bridger Jack Mesa'), findsOneWidget);
      expect(find.byIcon(Icons.directions_car), findsOneWidget);

      // Switch to Packing tab and check off first item
      await tester.tap(find.text('Packing (0/12)'));
      await tester.pumpAndSettle();
      expect(find.text('Tent / shelter & stakes'), findsOneWidget);
      await tester.tap(find.text('Tent / shelter & stakes'));
      await tester.pumpAndSettle();
      expect(find.text('Packing (1/12)'), findsOneWidget);
    });
  });

  testWidgets('DataSourcesSettingsSection displays all required credits', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(body: DataSourcesSettingsSection()),
      ),
    );
    await tester.tap(find.byKey(const Key('settings-data-attribution')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Open Government Licence – Canada (Parks Canada)'), findsOneWidget);
    expect(find.textContaining('Data Source: Recreation.gov'), findsOneWidget);
    expect(find.textContaining('Bureau of Land Management'), findsOneWidget);
    expect(find.textContaining('U.S. Forest Service'), findsOneWidget);
  });
}
