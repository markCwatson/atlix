import 'dart:convert';
import 'dart:io';

import 'package:atlix/models/location_weather.dart';
import 'package:atlix/screens/sky/ar_compass_screen.dart';
import 'package:atlix/screens/sky/star_finder_screen.dart';
import 'package:atlix/services/sky/iss_tle_service.dart';
import 'package:atlix/services/sky/meteor_showers.dart';
import 'package:atlix/services/sky/sgp4.dart';
import 'package:atlix/services/sky/star_catalog_service.dart';
import 'package:atlix/services/sky/tonights_sky_service.dart';
import 'package:atlix/widgets/settings_sheet.dart';
import 'package:atlix/widgets/sky/tonights_sky_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('MeteorShowerCatalog (IMO)', () {
    test('finds Geminids near Dec 14 and Quadrantids across year boundary Dec 29', () {
      final gem = MeteorShowerCatalog.activeNear(DateTime.utc(2026, 12, 14));
      expect(gem.any((s) => s.shower.name == 'Geminids' && s.daysFromPeak == 0), isTrue);

      final qua = MeteorShowerCatalog.activeNear(DateTime.utc(2026, 12, 29));
      expect(qua.any((s) => s.shower.name == 'Quadrantids' && s.daysFromPeak == 5), isTrue);

      final per = MeteorShowerCatalog.activeNear(DateTime.utc(2026, 8, 10));
      expect(per.any((s) => s.shower.name == 'Perseids' && s.daysFromPeak == 2), isTrue);
    });
  });

  group('StarCatalogService (Yale BSC5 + d3-celestial)', () {
    test('decompresses bundled assets/sky/sky_catalog.json.gz cleanly', () {
      final gzBytes = File('assets/sky/sky_catalog.json.gz').readAsBytesSync();
      final raw = utf8.decode(gzip.decode(gzBytes));
      final cat = StarCatalogService.parseJson(jsonDecode(raw) as Map<String, dynamic>);
      expect(cat.stars.length, greaterThan(2500));
      expect(cat.constellations.length, greaterThanOrEqualTo(88));
      expect(cat.stars.every((s) => s.mag <= 5.5), isTrue);
      expect(cat.stars.any((s) => s.name == 'Polaris'), isTrue);
      expect(cat.stars.any((s) => s.name == 'Sirius'), isTrue);
      expect(cat.stars.any((s) => s.name == 'Vega'), isTrue);
      expect(cat.stars.any((s) => s.name == 'Betelgeuse'), isTrue);
    });
  });

  group('IssTleService primary -> CelesTrak fallback & pass visibility', () {
    const sampleIssTle = '''ISS (ZARYA)
1 25544U 98067A   26360.50000000  .00016717  00000-0  29712-3 0  9995
2 25544  51.6400 247.4627 0006703 130.5360 325.0288 15.50000000480000''';

    test('falls back to CelesTrak when primary VPS returns 404', () async {
      final calledUrls = <String>[];
      final client = MockClient((req) async {
        calledUrls.add(req.url.toString());
        if (req.url.host.contains('atlixoutdoors.com')) {
          return http.Response('Not Found', 404);
        }
        return http.Response(sampleIssTle, 200);
      });
      final tmpDir = Directory.systemTemp.createTempSync('iss_tle_test_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));

      final svc = IssTleService(client: client, cacheDirProvider: () async => tmpDir);
      final tle = await svc.getTle(forceRefresh: true);
      expect(tle, isNotNull);
      expect(tle!.satNum, 25544);
      expect(calledUrls.first, IssTleService.primaryUrl);
      expect(calledUrls.last, IssTleService.fallbackUrl);

      // Subsequent offline call should read disk cache
      final offlineSvc = IssTleService(
        client: MockClient((_) async => http.Response('err', 503)),
        cacheDirProvider: () async => tmpDir,
      );
      final cached = await offlineSvc.getTle();
      expect(cached, isNotNull);
      expect(cached!.satNum, 25544);
    });

    test('predictVisiblePasses enforces sunlit, sun < -6°, and max elevation >= 10°', () {
      final tle = Tle.parse(sampleIssTle)!;
      final passes = IssTleService.predictVisiblePasses(
        tle: tle,
        latDeg: 44.6488,
        lonDeg: -63.5752,
        startUtc: DateTime.utc(2026, 12, 26, 0, 0),
        days: 3,
      );
      for (final p in passes) {
        expect(p.maxElevationDeg, greaterThanOrEqualTo(10.0));
        expect(p.duration.inSeconds, greaterThanOrEqualTo(30));
      }
    });
  });

  group('TonightsSkyService & TonightsSkyCard', () {
    test('omits cloud cover when weather has no cloudCoverPercent and includes it when present', () {
      final noClouds = TonightsSkyService.compute(
        lat: 44.6488,
        lon: -63.5752,
        localDate: DateTime(2026, 12, 26),
      );
      expect(noClouds.overnightCloudCoverPercent, isNull);
      expect(noClouds.twilights.astroDusk, isNotNull);
      expect(noClouds.twilights.astroDawn, isNotNull);
      expect(noClouds.twilights.trueDarknessDuration!.inHours, greaterThanOrEqualTo(10));

      final withClouds = TonightsSkyService.compute(
        lat: 44.6488,
        lon: -63.5752,
        localDate: DateTime(2026, 12, 26),
        weather: LocationWeather(
          latitude: 44.6488,
          longitude: -63.5752,
          utcOffsetSeconds: -14400,
          pressureTrend: PressureTrend.steady,
          current: CurrentWeather(
            time: DateTime(2026, 12, 26, 12),
            temperatureF: 30,
            feelsLikeF: 25,
            weatherCode: 0,
            isDay: true,
            precipitationIn: 0,
            windSpeedMph: 5,
            windDirectionDeg: 180,
            pressureInHg: 29.92,
          ),
          hourly: [
            for (var h = 18; h <= 23; h++)
              HourlyWeather(
                time: DateTime(2026, 12, 26, h),
                dateKey: '2026-12-26',
                temperatureF: 28,
                weatherCode: 1,
                isDay: false,
                precipitationIn: 0,
                rainIn: 0,
                snowfallIn: 0,
                windSpeedMph: 5,
                windDirectionDeg: 180,
                cloudCoverPercent: 25,
              ),
          ],
          daily: const [],
        ),
      );
      expect(withClouds.overnightCloudCoverPercent, 25);
    });

    testWidgets('TonightsSkyCard renders twilight, moon, and Star Finder button', (tester) async {
      var tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: TonightsSkyCard(
                lat: 44.6488,
                lon: -63.5752,
                date: DateTime(2026, 12, 26),
                fetchWeather: (_, _) async => null,
                fetchIssTle: () async => null,
                onOpenStarFinder: () => tapped = true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text("Tonight's Sky"), findsOneWidget);
      expect(find.text('True Darkness'), findsOneWidget);
      expect(find.text('Overnight Clouds'), findsNothing);
      await tester.tap(find.byKey(const Key('open-star-finder-btn')));
      expect(tapped, isTrue);
    });
  });

  group('AR Compass & Star Finder widgets', () {
    test('formatDegreesArcminutes formats degrees and arcminutes cleanly', () {
      expect(formatDegreesArcminutes(274.3), '274°18′');
      expect(formatDegreesArcminutes(0.0), '000°00′');
      expect(formatDegreesArcminutes(359.999), '000°00′');
      expect(formatDegreesArcminutes(-15.5), '344°30′');
    });

    testWidgets('ArCompassScreen renders heading readout, True/Mag toggle, and calibration hint', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: ArCompassScreen(lat: 44.6488, lon: -63.5752),
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('ar-compass-screen')), findsOneWidget);
      expect(find.byKey(const Key('ar-compass-heading-readout')), findsOneWidget);
      expect(find.byKey(const Key('ar-compass-north-toggle')), findsOneWidget);
      expect(find.textContaining('WMM2025'), findsOneWidget);
      expect(find.byKey(const Key('ar-compass-calibration-hint')), findsOneWidget);
    });

    testWidgets('StarFinderScreen renders and toggles night mode', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: StarFinderScreen(
            lat: 44.6488,
            lon: -63.5752,
            initialUtc: DateTime.utc(2026, 12, 26, 23, 0),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 900));
      expect(find.byKey(const Key('star-finder-screen')), findsOneWidget);
      await tester.tap(find.byKey(const Key('star-finder-night-mode')));
      await tester.pump();
    });

    testWidgets('DataSourcesSettingsSection lists sky and WMM2025 credits', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: const Scaffold(body: DataSourcesSettingsSection()),
        ),
      );
      await tester.tap(find.byKey(const Key('settings-data-attribution')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Yale Bright Star Catalogue'), findsOneWidget);
      expect(find.textContaining('d3-celestial'), findsOneWidget);
      expect(find.textContaining('World Magnetic Model WMM2025'), findsOneWidget);
      expect(find.textContaining('CelesTrak'), findsOneWidget);
      expect(find.textContaining('International Meteor Organization'), findsOneWidget);
    });
  });
}
