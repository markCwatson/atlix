import 'dart:async';
import 'dart:io';

import 'package:atlix/blocs/hike_calorie_prefs_cubit.dart';
import 'package:atlix/blocs/hike_track_cubit.dart';
import 'package:atlix/blocs/shown_hike_cubit.dart';
import 'package:atlix/blocs/trip_session_cubit.dart';
import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/models/activity_profile.dart';
import 'package:atlix/models/hike_calorie_profile.dart';
import 'package:atlix/models/hike_track.dart';
import 'package:atlix/services/hike_calorie_calculator.dart';
import 'package:atlix/services/hike_calorie_prefs_service.dart';
import 'package:atlix/services/hike_track_service.dart';
import 'package:atlix/services/units_service.dart';
import 'package:atlix/screens/hike_summary_screen.dart';
import 'package:atlix/widgets/hike_calorie_info_sheet.dart';
import 'package:atlix/widgets/settings_sheet.dart';
import 'package:atlix/widgets/trip/trip_hud.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:hive/hive.dart';

/// Generates a synthetic straight-north GPS track at constant speed & grade.
/// 1 degree of latitude is ~111,195 m (haversine on Earth radius 6,371,000 m).
List<HikePoint> _syntheticTrack({
  required double distanceMeters,
  required double speedMs,
  required double elevationChangeMeters,
  double stepSeconds = 5.0,
  double startAlt = 100.0,
  double Function(int index)? altNoiseMeters,
  DateTime? startTime,
}) {
  final t0 = startTime ?? DateTime(2026, 12, 28, 10, 0, 0);
  final totalSec = distanceMeters / speedMs;
  final steps = (totalSec / stepSeconds).round();
  const metersPerDegLat = 111194.92664455873;
  final pts = <HikePoint>[];
  for (var i = 0; i <= steps; i++) {
    final frac = i / steps;
    final d = distanceMeters * frac;
    final lat = 44.65 + (d / metersPerDegLat);
    final noise = altNoiseMeters != null ? altNoiseMeters(i) : 0.0;
    final alt = startAlt + elevationChangeMeters * frac + noise;
    pts.add(
      HikePoint(
        lat: lat,
        lon: -63.57,
        altitudeMeters: alt,
        timestamp: t0.add(Duration(milliseconds: (totalSec * frac * 1000).round())),
      ),
    );
  }
  return pts;
}

class _FakeLocationSource implements HikeLocationSource {
  final controller = StreamController<Position>.broadcast();

  @override
  Future<String?> ensureReady() async => null;

  @override
  Stream<Position> positions() => controller.stream;

  void add(double lat, double lon, double alt) {
    controller.add(
      Position(
        latitude: lat,
        longitude: lon,
        timestamp: DateTime.now(),
        accuracy: 5,
        altitude: alt,
        altitudeAccuracy: 5,
        heading: 0,
        headingAccuracy: 5,
        speed: 1.1,
        speedAccuracy: 0.5,
      ),
    );
  }

  Future<void> dispose() => controller.close();
}

void main() {
  group('HikeCalorieCalculator — published LCDA math', () {
    test('matches Looney et al. (2022) Eq. 2 worked example (5.801 W/kg)', () {
      // 70 kg person, 21 kg pack (L_Bp = 0.30), 5.0 km/h (1.3889 m/s),
      // 0% grade, RMR = 1700 kcal/day, treadmill eta = 1.0.
      const bodyKg = 70.0;
      const packKg = 21.0;
      const speedMs = 5.0 / 3.6;
      const restWPerKg = (1700.0 * 4184.0) / (86400.0 * bodyKg);

      final m = HikeCalorieCalculator.metabolicRateWPerKg(
        speedMs: speedMs,
        gradeDecimal: 0.0,
        loadRatio: packKg / bodyKg,
        terrainFactor: 1.0,
        restWPerKg: restWPerKg,
      );
      expect(m, closeTo(5.801, 0.002));
    });

    test('matches Looney et al. (2019) unloaded standing rate (1.44 W/kg)', () {
      final stand = HikeCalorieCalculator.standingMetabolicRateWPerKg(
        loadRatio: 0.0,
      );
      expect(stand, closeTo(1.44, 1e-9));
    });

    test('downhill J-curve saves energy at -10% and rises on steep descents', () {
      const s = 1.1111; // 4 km/h
      const l = 10.0 / 80.0;
      const eta = 1.1;

      final standing = HikeCalorieCalculator.standingMetabolicRateWPerKg(
        loadRatio: l,
      );
      final flat = HikeCalorieCalculator.metabolicRateWPerKg(
        speedMs: s,
        gradeDecimal: 0.0,
        loadRatio: l,
        terrainFactor: eta,
      );
      final gentleDown = HikeCalorieCalculator.metabolicRateWPerKg(
        speedMs: s,
        gradeDecimal: -0.10,
        loadRatio: l,
        terrainFactor: eta,
      );
      final steepDown = HikeCalorieCalculator.metabolicRateWPerKg(
        speedMs: s,
        gradeDecimal: -0.35,
        loadRatio: l,
        terrainFactor: eta,
      );
      final uphill = HikeCalorieCalculator.metabolicRateWPerKg(
        speedMs: s,
        gradeDecimal: 0.10,
        loadRatio: l,
        terrainFactor: eta,
      );

      expect(gentleDown, greaterThanOrEqualTo(standing));
      expect(gentleDown, lessThan(flat));
      expect(steepDown, greaterThan(gentleDown));
      expect(uphill, greaterThan(flat));
    });

    test('worked example: 80 kg hiker, 10 kg pack, 5 km @ 4 km/h, +300 m gain', () {
      const profile = HikeCalorieProfile(
        bodyWeightKg: 80.0,
        packWeightKg: 10.0,
        terrain: HikeTerrain.trail,
      );

      // Analytical single-segment check (75 min = 4500 s, +6% grade, eta=1.1)
      final analyticalKcal = HikeCalorieCalculator.segmentKcal(
        bodyWeightKg: 80.0,
        packWeightKg: 10.0,
        speedMs: 4.0 / 3.6,
        gradeDecimal: 300.0 / 5000.0,
        durationSeconds: 4500.0,
        terrainFactor: HikeTerrain.trail.factor,
      );
      expect(analyticalKcal, closeTo(568.0, 0.5));

      // Synthetic GPS track check (should match analytical within ~1%)
      final pts = _syntheticTrack(
        distanceMeters: 5000.0,
        speedMs: 4.0 / 3.6,
        elevationChangeMeters: 300.0,
        stepSeconds: 5.0,
      );
      final est = HikeCalorieCalculator.estimateTrack(
        points: pts,
        activeDurationSeconds: 4500,
        profile: profile,
      );
      expect(est.totalKcal, closeTo(analyticalKcal, analyticalKcal * 0.015));
      expect(est.usedDefaultBodyWeight, isFalse);
      expect(est.movingSeconds, closeTo(4500, 1.0));
      expect(est.standingSeconds, closeTo(0, 1.0));
    });
  });

  group('HikeCalorieCalculator — GPS noise, stops & pauses', () {
    const profile = HikeCalorieProfile(
      bodyWeightKg: 80.0,
      packWeightKg: 10.0,
      terrain: HikeTerrain.trail,
    );

    test('altitude jitter is smoothed so noisy flat track matches clean flat', () {
      final cleanPts = _syntheticTrack(
        distanceMeters: 2000.0,
        speedMs: 1.2,
        elevationChangeMeters: 0.0,
        stepSeconds: 5.0,
      );
      final noisyPts = _syntheticTrack(
        distanceMeters: 2000.0,
        speedMs: 1.2,
        elevationChangeMeters: 0.0,
        stepSeconds: 5.0,
        // +/- 4 m alternating vertical GPS noise
        altNoiseMeters: (i) => i.isEven ? 4.0 : -4.0,
      );

      final cleanEst = HikeCalorieCalculator.estimateTrack(
        points: cleanPts,
        activeDurationSeconds: (2000 / 1.2).round(),
        profile: profile,
      );
      final noisyEst = HikeCalorieCalculator.estimateTrack(
        points: noisyPts,
        activeDurationSeconds: (2000 / 1.2).round(),
        profile: profile,
      );

      // Should stay within 5% despite +/-4 m point-to-point altitude bounce
      expect(noisyEst.totalKcal, closeTo(cleanEst.totalKcal, cleanEst.totalKcal * 0.05));
    });

    test('stationary stop without pause accrues standing cost only', () {
      final t0 = DateTime(2026, 12, 28, 10, 0, 0);
      // 10 min standing still with tiny GPS jitter (< 2 m)
      final pts = [
        HikePoint(lat: 44.65000, lon: -63.57000, altitudeMeters: 100, timestamp: t0),
        HikePoint(lat: 44.65001, lon: -63.57000, altitudeMeters: 101, timestamp: t0.add(const Duration(minutes: 5))),
        HikePoint(lat: 44.65000, lon: -63.57001, altitudeMeters: 99, timestamp: t0.add(const Duration(minutes: 10))),
      ];
      final est = HikeCalorieCalculator.estimateTrack(
        points: pts,
        activeDurationSeconds: 600,
        profile: profile,
      );
      final expectedStand = HikeCalorieCalculator.standingKcal(
        profile: profile,
        durationSeconds: 600,
      );
      expect(est.totalKcal, closeTo(expectedStand, 0.1));
      expect(est.movingSeconds, 0);
      expect(est.standingSeconds, closeTo(600, 0.1));
    });

    test('20-minute pause gap is trimmed and excluded from calories', () {
      final t0 = DateTime(2026, 12, 28, 10, 0, 0);
      final leg1 = _syntheticTrack(
        distanceMeters: 1000.0,
        speedMs: 1.0,
        elevationChangeMeters: 0.0,
        startTime: t0,
      );
      // 20-minute pause between leg 1 and leg 2
      final leg2Start = leg1.last.timestamp.add(const Duration(minutes: 20));
      final leg2 = _syntheticTrack(
        distanceMeters: 1000.0,
        speedMs: 1.0,
        elevationChangeMeters: 0.0,
        startTime: leg2Start,
      );
      // Shift leg2 north so it continues from leg1's end
      final latShift = leg1.last.lat - leg2.first.lat;
      final shiftedLeg2 = [
        for (final p in leg2)
          HikePoint(
            lat: p.lat + latShift,
            lon: p.lon,
            altitudeMeters: p.altitudeMeters,
            timestamp: p.timestamp,
          ),
      ];
      final combined = [...leg1, ...shiftedLeg2];

      final estPaused = HikeCalorieCalculator.estimateTrack(
        points: combined,
        activeDurationSeconds: 2000, // 1000 s + 1000 s active (pause excluded)
        profile: profile,
      );
      final estContinuous = HikeCalorieCalculator.estimateTrack(
        points: _syntheticTrack(
          distanceMeters: 2000.0,
          speedMs: 1.0,
          elevationChangeMeters: 0.0,
          startTime: t0,
        ),
        activeDurationSeconds: 2000,
        profile: profile,
      );

      expect(estPaused.totalKcal, closeTo(estContinuous.totalKcal, estContinuous.totalKcal * 0.03));
      expect(estPaused.movingSeconds + estPaused.standingSeconds, closeTo(2000, 1.0));
    });

    test('GPS teleport spike is clamped by maxWalkingSpeedMs', () {
      final t0 = DateTime(2026, 12, 28, 10, 0, 0);
      // 1 km jump in 5 seconds (200 m/s!)
      final pts = [
        HikePoint(lat: 44.65, lon: -63.57, altitudeMeters: 100, timestamp: t0),
        HikePoint(lat: 44.659, lon: -63.57, altitudeMeters: 100, timestamp: t0.add(const Duration(seconds: 5))),
      ];
      final est = HikeCalorieCalculator.estimateTrack(
        points: pts,
        activeDurationSeconds: 5,
        profile: profile,
      );
      final maxExpected = HikeCalorieCalculator.segmentKcal(
        bodyWeightKg: 80.0,
        packWeightKg: 10.0,
        speedMs: HikeCalorieCalculator.maxWalkingSpeedMs,
        gradeDecimal: 0.0,
        durationSeconds: 5.0,
        terrainFactor: HikeTerrain.trail.factor,
      );
      expect(est.totalKcal, closeTo(maxExpected, 0.05));
    });

    test('falls back cleanly for summary-only tracks with < 2 points', () {
      final est = HikeCalorieCalculator.estimateTrack(
        points: const [],
        activeDurationSeconds: 3600,
        profile: profile,
        fallbackDistanceMeters: 4000,
        fallbackElevGainMeters: 200,
        fallbackElevLossMeters: 100,
      );
      expect(est.totalKcal, greaterThan(300));
      expect(est.totalKcal, lessThan(700));
    });
  });

  group('HikeTrack JSON migration & retroactive backfill', () {
    late Directory tmpDir;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('atlix_cal_test_');
      Hive.init(tmpDir.path);
    });

    tearDown(() async {
      await Hive.close();
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    test('legacy HikeTrack JSON without calorie fields deserializes cleanly', () {
      final legacyJson = <String, dynamic>{
        'id': 'legacy-1',
        'name': 'Old Hike',
        'points': [
          {
            'lat': 44.65,
            'lon': -63.57,
            'altitudeMeters': 100.0,
            'timestamp': '2026-12-20T12:00:00.000',
          },
        ],
        'startTime': '2026-12-20T12:00:00.000',
        'endTime': '2026-12-20T13:00:00.000',
        'totalDistanceMeters': 4000.0,
        'activeDurationSeconds': 3600,
        'elevationGainMeters': 150.0,
        'elevationLossMeters': 150.0,
      };
      final track = HikeTrack.fromJson(legacyJson);
      expect(track.caloriesKcal, isNull);
      expect(track.bodyWeightKg, isNull);
      expect(track.usedDefaultBodyWeight, isNull);
    });

    test('loadSaved retroactively backfills legacy hikes and refreshes once custom weight is set', () async {
      final service = HikeTrackService();
      final prefsCubit = HikeCaloriePrefsCubit(HikeCaloriePrefsService());
      final pts = _syntheticTrack(
        distanceMeters: 3000.0,
        speedMs: 1.0,
        elevationChangeMeters: 150.0,
      );
      final legacy = HikeTrack(
        id: 'legacy-hike',
        name: 'Mark Saved Hike',
        points: pts,
        startTime: pts.first.timestamp,
        endTime: pts.last.timestamp,
        totalDistanceMeters: 3000.0,
        activeDurationSeconds: 3000,
        elevationGainMeters: 150.0,
        elevationLossMeters: 0.0,
      );
      await service.save(legacy);

      final cubit = HikeTrackCubit(service: service, caloriePrefs: prefsCubit);
      final backfilled = await cubit.loadSaved();
      expect(backfilled, hasLength(1));
      expect(backfilled.first.caloriesKcal, isNotNull);
      expect(backfilled.first.caloriesKcal!, greaterThan(250));
      expect(backfilled.first.usedDefaultBodyWeight, isTrue);

      // Verify persisted to Hive
      final rawReload = await service.loadAll();
      expect(rawReload.first.caloriesKcal, closeTo(backfilled.first.caloriesKcal!, 1e-6));

      // Now user enters their real body weight (95 kg) -> next loadSaved refreshes
      await prefsCubit.setBodyWeightKg(95.0);
      final refreshed = await cubit.loadSaved();
      expect(refreshed.first.usedDefaultBodyWeight, isFalse);
      expect(refreshed.first.bodyWeightKg, closeTo(95.0, 1e-6));
      expect(refreshed.first.caloriesKcal!, greaterThan(backfilled.first.caloriesKcal!));

      await cubit.close();
      await prefsCubit.close();
    });

    test('HikeTrackCubit computes live calories and stores them on stop/save', () async {
      final service = HikeTrackService();
      final prefs = HikeCaloriePrefsCubit(
        HikeCaloriePrefsService(),
        initial: const HikeCalorieProfile(
          bodyWeightKg: 80.0,
          packWeightKg: 10.0,
          terrain: HikeTerrain.trail,
        ),
      );
      final loc = _FakeLocationSource();
      final cubit = HikeTrackCubit(
        service: service,
        location: loc,
        caloriePrefs: prefs,
      );

      await cubit.start();
      loc.add(44.6500, -63.5700, 100.0);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      loc.add(44.6503, -63.5700, 103.0);
      await Future<void>.delayed(const Duration(milliseconds: 1100));

      expect(cubit.state, isA<HikeTrackRecording>());
      final rec = cubit.state as HikeTrackRecording;
      expect(rec.caloriesKcal, greaterThan(0));

      cubit.stop();
      expect(cubit.state, isA<HikeTrackStopped>());
      final stopped = (cubit.state as HikeTrackStopped).track;
      expect(stopped.caloriesKcal, isNotNull);
      expect(stopped.bodyWeightKg, 80.0);
      expect(stopped.packWeightKg, 10.0);
      expect(stopped.usedDefaultBodyWeight, isFalse);

      await cubit.save('Test Hike');
      final saved = await service.loadAll();
      expect(saved.first.caloriesKcal, closeTo(stopped.caloriesKcal!, 1e-6));

      await loc.dispose();
      await cubit.close();
      await prefs.close();
    });
  });

  group('UI widgets — summary, info sheet, settings, TripHud', () {
    testWidgets('HikeSummaryScreen shows calories card, default-weight hint, and opens model info sheet', (tester) async {
      final track = HikeTrack(
        id: 't1',
        name: 'Ridge Loop',
        points: _syntheticTrack(
          distanceMeters: 5000.0,
          speedMs: 4.0 / 3.6,
          elevationChangeMeters: 300.0,
        ),
        startTime: DateTime(2026, 12, 28, 10, 0),
        endTime: DateTime(2026, 12, 28, 11, 15),
        totalDistanceMeters: 5000.0,
        activeDurationSeconds: 4500,
        elevationGainMeters: 300.0,
        elevationLossMeters: 0.0,
        caloriesKcal: 568.0,
        bodyWeightKg: 77.0,
        packWeightKg: 0.0,
        terrainFactor: 1.1,
        usedDefaultBodyWeight: true,
      );

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider(create: (_) => UnitsCubit(UnitsService(), countryCode: 'CA')),
            BlocProvider(create: (_) => ShownHikeCubit()),
          ],
          child: MaterialApp(
            home: HikeSummaryScreen(
              track: track,
              viewOnly: true,
              mapOverride: const SizedBox.shrink(),
              journalLoader: (_) async => const [],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('hike-summary-calories-card')), findsOneWidget);
      expect(find.text('568 kcal'), findsOneWidget);
      expect(find.byKey(const ValueKey('hike-summary-set-weight-hint')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('hike-summary-calories-info')));
      await tester.pumpAndSettle();

      expect(find.byType(HikeCalorieInfoSheet), findsOneWidget);
      expect(find.text('How Hike Calories Are Estimated'), findsOneWidget);
      final sheetList = find
          .descendant(
            of: find.byType(HikeCalorieInfoSheet),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.textContaining('Looney et al., 2022'),
        200,
        scrollable: sheetList,
      );
      expect(find.textContaining('Looney et al., 2022'), findsWidgets);
      await tester.scrollUntilVisible(
        find.textContaining('Looney et al., 2019'),
        200,
        scrollable: sheetList,
      );
      expect(find.textContaining('Looney et al., 2019'), findsWidgets);
    });

    testWidgets('SettingsSheet includes HIKE CALORIES section', (tester) async {
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider(create: (_) => UnitsCubit(UnitsService(), countryCode: 'US')),
            BlocProvider(create: (_) => HikeCaloriePrefsCubit(HikeCaloriePrefsService())),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SettingsSheet(
                current: ActivityProfile.all,
                onSelect: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('HIKE CALORIES'), findsOneWidget);
      expect(find.byKey(const ValueKey('settings-hike-calories-edit')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings-hike-calories-info')), findsOneWidget);
    });

    testWidgets('TripHud shows live CAL readout while recording', (tester) async {
      final session = ActiveTripSession(
        tripId: 'trip-1',
        name: 'North Ridge',
        startedAt: DateTime(2026, 12, 28, 10, 0),
      );
      const hike = HikeTrackRecording(
        points: [],
        distanceMeters: 1609,
        activeDurationSeconds: 1800,
        elevGainMeters: 120,
        elevLossMeters: 20,
        caloriesKcal: 245.4,
      );

      await tester.pumpWidget(
        BlocProvider(
          create: (_) => UnitsCubit(UnitsService(), countryCode: 'US'),
          child: MaterialApp(
            home: Scaffold(
              body: TripHud(
                session: session,
                hike: hike,
                onFinish: () {},
                onEnd: () {},
                onCollapse: () {},
              ),
            ),
          ),
        ),
      );

      expect(find.byKey(const ValueKey('hud-cal')), findsOneWidget);
      expect(find.text('245 kcal'), findsOneWidget);
    });
  });
}
