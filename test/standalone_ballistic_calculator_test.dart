import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/ballistics/pattern_engine.dart';
import 'package:atlix/ballistics/solver.dart';
import 'package:atlix/ballistics/standalone_calculator.dart';
import 'package:atlix/blocs/profile_cubit.dart';
import 'package:atlix/blocs/shotgun_pattern_cubit.dart';
import 'package:atlix/blocs/subscription_cubit.dart';
import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/models/rifle_profile.dart';
import 'package:atlix/models/weather_data.dart';
import 'package:atlix/screens/ballistic_calculator_screen.dart';
import 'package:atlix/services/profile_service.dart';
import 'package:atlix/services/shotgun_service.dart';
import 'package:atlix/services/subscription_service.dart';
import 'package:atlix/services/units.dart';
import 'package:atlix/services/units_service.dart';
import 'package:atlix/widgets/solution_card.dart';

class _TestProfileCubit extends ProfileCubit {
  _TestProfileCubit(ProfileState initial) : super(ProfileService()) {
    emit(initial);
  }
}

class _TestUnitsCubit extends UnitsCubit {
  _TestUnitsCubit(Units initial) : super(UnitsService(), countryCode: 'US') {
    emit(initial);
  }
}

class _TestSubscriptionCubit extends SubscriptionCubit {
  _TestSubscriptionCubit({bool isPro = false}) : super(SubscriptionService()) {
    emit(isPro ? const SubscriptionPro() : const SubscriptionFree());
  }
}

class _TestShotgunPatternCubit extends ShotgunPatternCubit {
  _TestShotgunPatternCubit()
    : super(engine: PatternEngine(), service: ShotgunService());
}

Widget _wrapCalculator({
  required ProfileState profileState,
  Units units = Units.imperial,
  bool isPro = false,
  double? initialLat,
  double? initialLon,
  WeatherFetcher? weatherFetcher,
  BallisticCalcInput? initialInput,
}) {
  return MultiBlocProvider(
    providers: [
      BlocProvider<ProfileCubit>.value(
        value: _TestProfileCubit(profileState),
      ),
      BlocProvider<UnitsCubit>.value(value: _TestUnitsCubit(units)),
      BlocProvider<SubscriptionCubit>.value(
        value: _TestSubscriptionCubit(isPro: isPro),
      ),
      BlocProvider<ShotgunPatternCubit>.value(
        value: _TestShotgunPatternCubit(),
      ),
    ],
    child: MaterialApp(
      theme: ThemeData.dark().copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.orangeAccent,
          brightness: Brightness.dark,
        ),
      ),
      home: BallisticCalculatorScreen(
        initialLat: initialLat,
        initialLon: initialLon,
        weatherFetcher: weatherFetcher,
        initialInput: initialInput,
      ),
    ),
  );
}

final _rifle308 = RifleProfile.default308();

final _rifle65 = RifleProfile(
  id: 'rifle-65cm',
  name: 'Bergara B-14 HMR — 6.5 CM 140gr ELD-M',
  caliber: '6.5 Creedmoor',
  caliberId: '65cm',
  barrelLengthInches: 24,
  twistRateInches: 8,
  sightHeightInches: 1.8,
  zeroDistanceYards: 100,
  clickValueMoa: 0.25,
  muzzleVelocityFps: 2710,
  bulletWeightGrains: 140,
  ballisticCoefficient: 0.326,
  dragModel: DragModel.g7,
);

void main() {
  group('StandaloneBallisticCalculator (unit)', () {
    test('matches BallisticSolver.solve exactly for level shot and crosswind', () {
      const input = BallisticCalcInput(
        distanceYards: 500,
        shotAngleDeg: 0,
        windSpeedMph: 10,
        windClockDeg: 90, // 3 o'clock (from right)
        temperatureF: 59,
        pressureInHg: 29.92,
        humidityPercent: 50,
        altitudeFt: 0,
      );

      final calcResult = StandaloneBallisticCalculator.compute(
        profile: _rifle308,
        input: input,
      );

      final direct = BallisticSolver.solve(
        profile: _rifle308,
        weather: const WeatherData(
          temperatureF: 59,
          humidityPercent: 50,
          pressureInHg: 29.92,
          windSpeedMph: 10,
          windDirectionDeg: 90,
          altitudeFt: 0,
          source: WeatherSource.estimated,
        ),
        horizontalRangeYards: 500,
        elevationDiffFt: 0,
        shootingAzimuthDeg: 0,
      );

      expect(calcResult.solution.dropInches, closeTo(direct.dropInches, 1e-6));
      expect(calcResult.solution.dropMoa, closeTo(direct.dropMoa, 1e-6));
      expect(calcResult.solution.dropClicks, direct.dropClicks);
      expect(
        calcResult.solution.windDriftInches,
        closeTo(direct.windDriftInches, 1e-6),
      );
      expect(calcResult.solution.windDirection, 'RIGHT');
      expect(calcResult.dropMil, closeTo(direct.dropMoa / kMoaPerMil, 1e-6));
      expect(calcResult.flightRegime, FlightRegime.supersonic);
    });

    test('9 o\'clock wind produces LEFT windage correction', () {
      const input = BallisticCalcInput(
        distanceYards: 400,
        windSpeedMph: 12,
        windClockDeg: 270, // 9 o'clock (from left)
      );
      final result = StandaloneBallisticCalculator.compute(
        profile: _rifle308,
        input: input,
      );
      expect(result.solution.crosswindMph, closeTo(12.0, 0.01));
      expect(result.solution.windDirection, 'LEFT');
    });

    test('steep uphill/downhill shot angle reduces elevation drop', () {
      const level = BallisticCalcInput(distanceYards: 500, shotAngleDeg: 0);
      const uphill = BallisticCalcInput(distanceYards: 500, shotAngleDeg: 25);
      final rLevel = StandaloneBallisticCalculator.compute(
        profile: _rifle308,
        input: level,
      );
      final rUphill = StandaloneBallisticCalculator.compute(
        profile: _rifle308,
        input: uphill,
      );
      expect(rUphill.solution.shotAngleDeg, closeTo(25.0, 0.05));
      expect(rUphill.solution.dropMoa.abs(), lessThan(rLevel.solution.dropMoa.abs()));
    });

    test('generates 100-1000 yd range card with monotonically increasing drop', () {
      final rows = StandaloneBallisticCalculator.computeRangeCard(
        profile: _rifle308,
        input: const BallisticCalcInput(windSpeedMph: 10, windClockDeg: 90),
        metric: false,
        minRange: 100,
        maxRange: 1000,
        step: 100,
      );
      expect(rows.length, 10);
      expect(rows.first.displayRange, 100);
      expect(rows.last.displayRange, 1000);
      for (int i = 1; i < rows.length; i++) {
        final prev = rows[i - 1].result!.solution.dropMoa.abs();
        final curr = rows[i].result!.solution.dropMoa.abs();
        expect(curr, greaterThan(prev));
      }
      // At 1000 yds, .308 175gr is near transonic/subsonic
      expect(
        rows.last.result!.flightRegime,
        isIn([FlightRegime.transonic, FlightRegime.subsonic]),
      );
    });

    test('clock labels format accurately', () {
      expect(StandaloneBallisticCalculator.clockLabel(0), "12 o'clock");
      expect(StandaloneBallisticCalculator.clockLabel(90), "3 o'clock");
      expect(StandaloneBallisticCalculator.clockLabel(135), "4:30");
      expect(StandaloneBallisticCalculator.clockLabel(270), "9 o'clock");
    });
    test('relativeWindClockDeg converts azimuth + windFromDeg accurately', () {
      // Shooting East (90°)
      expect(relativeWindClockDeg(windFromDeg: 90, shootingAzimuthDeg: 90), 0); // 12 o'clock headwind
      expect(relativeWindClockDeg(windFromDeg: 180, shootingAzimuthDeg: 90), 90); // 3 o'clock from right
      expect(relativeWindClockDeg(windFromDeg: 270, shootingAzimuthDeg: 90), 180); // 6 o'clock tailwind
      expect(relativeWindClockDeg(windFromDeg: 0, shootingAzimuthDeg: 90), 270); // 9 o'clock from left
      // Shooting NW (315°), wind from NE (45°) -> 90° (3 o'clock from right)
      expect(relativeWindClockDeg(windFromDeg: 45, shootingAzimuthDeg: 315), 90);
    });

    test('fromMapShot reproduces exact BallisticSolver.solve elevation and windage', () {
      const mapWeather = WeatherData(
        temperatureF: 38.0,
        humidityPercent: 72.0,
        pressureInHg: 26.85,
        windSpeedMph: 14.5,
        windDirectionDeg: 215.0, // SW wind
        altitudeFt: 3200.0,
        source: WeatherSource.live,
      );
      const horizontalYards = 460.0;
      const elevationDiffFt = 185.0; // uphill
      const shootingAzimuthDeg = 110.0; // ESE

      final mapSolution = BallisticSolver.solve(
        profile: _rifle65,
        weather: mapWeather,
        horizontalRangeYards: horizontalYards,
        elevationDiffFt: elevationDiffFt,
        shootingAzimuthDeg: shootingAzimuthDeg,
      );

      final calcInput = BallisticCalcInput.fromMapShot(
        solution: mapSolution,
        weather: mapWeather,
        shootingAzimuthDeg: shootingAzimuthDeg,
      );
      final calcResult = StandaloneBallisticCalculator.compute(
        profile: _rifle65,
        input: calcInput,
      );

      expect(calcInput.atmoSource, AtmoSource.live);
      expect(calcResult.solution.rangeYards, closeTo(mapSolution.rangeYards, 1e-6));
      expect(calcResult.solution.shotAngleDeg, closeTo(mapSolution.shotAngleDeg, 1e-6));
      expect(calcResult.solution.headwindMph, closeTo(mapSolution.headwindMph, 1e-6));
      expect(calcResult.solution.crosswindMph, closeTo(mapSolution.crosswindMph, 1e-6));
      expect(calcResult.solution.dropInches, closeTo(mapSolution.dropInches, 1e-4));
      expect(calcResult.solution.dropMoa, closeTo(mapSolution.dropMoa, 1e-4));
      expect(calcResult.solution.dropClicks, mapSolution.dropClicks);
      expect(calcResult.solution.windDriftInches, closeTo(mapSolution.windDriftInches, 1e-4));
      expect(calcResult.solution.windDriftMoa, closeTo(mapSolution.windDriftMoa, 1e-4));
      expect(calcResult.solution.windDriftClicks, mapSolution.windDriftClicks);
      expect(calcResult.solution.velocityAtTargetFps, closeTo(mapSolution.velocityAtTargetFps, 1e-3));
      expect(calcResult.solution.energyAtTargetFtLbs, closeTo(mapSolution.energyAtTargetFtLbs, 1e-2));
      expect(calcResult.solution.timeOfFlightSec, closeTo(mapSolution.timeOfFlightSec, 1e-4));
      expect(calcResult.solution.densityAltitudeFt, closeTo(mapSolution.densityAltitudeFt, 1e-4));
    });

    test('fromSolutionFallback reconstructs range, angle, and relative wind clock', () {
      const mapWeather = WeatherData(
        temperatureF: 59,
        humidityPercent: 50,
        pressureInHg: 29.92,
        windSpeedMph: 10,
        windDirectionDeg: 0, // N wind
        altitudeFt: 0,
        source: WeatherSource.estimated,
      );
      final mapSolution = BallisticSolver.solve(
        profile: _rifle308,
        weather: mapWeather,
        horizontalRangeYards: 400,
        elevationDiffFt: -90,
        shootingAzimuthDeg: 90, // shooting E -> N wind is 9 o'clock (270°)
      );

      final fallback = BallisticCalcInput.fromSolutionFallback(mapSolution);
      expect(fallback.distanceYards, closeTo(mapSolution.rangeYards, 1e-6));
      expect(fallback.shotAngleDeg, closeTo(mapSolution.shotAngleDeg, 1e-6));
      expect(fallback.windSpeedMph, closeTo(10.0, 1e-4));
      expect(fallback.windClockDeg, closeTo(270.0, 1e-4));
    });
  });

  group('BallisticCalculatorScreen (widget)', () {
    testWidgets('renders firing solution and updates when distance and scope unit change', (tester) async {
      await tester.pumpWidget(
        _wrapCalculator(
          profileState: ProfileLoaded(_rifle308, profiles: [_rifle308]),
          isPro: false,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Ballistic Calculator'), findsOneWidget);
      expect(find.text('FIRING SOLUTION'), findsOneWidget);
      expect(find.text(_rifle308.name), findsOneWidget);

      // Default distance is 300 yds -> verify MOA matches solver
      final expected300 = StandaloneBallisticCalculator.compute(
        profile: _rifle308,
        input: const BallisticCalcInput(distanceYards: 300),
      );
      expect(
        find.text(expected300.formatElevation(ScopeUnit.moa)),
        findsOneWidget,
      );

      // Switch scope unit to MIL
      await tester.tap(find.byKey(const Key('scope-unit-mil')));
      await tester.pumpAndSettle();
      expect(
        find.text(expected300.formatElevation(ScopeUnit.mil)),
        findsOneWidget,
      );

      // Switch scope unit to Clicks
      await tester.tap(find.byKey(const Key('scope-unit-clicks')));
      await tester.pumpAndSettle();
      expect(
        find.text(expected300.formatElevation(ScopeUnit.clicks)),
        findsOneWidget,
      );

      // Switch back to MOA and change distance to 500 yds
      await tester.tap(find.byKey(const Key('scope-unit-moa')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('input-distance')), '500');
      await tester.pumpAndSettle();

      final expected500 = StandaloneBallisticCalculator.compute(
        profile: _rifle308,
        input: const BallisticCalcInput(distanceYards: 500),
      );
      expect(
        find.text(expected500.formatElevation(ScopeUnit.moa)),
        findsOneWidget,
      );
    });

    testWidgets('empty rifle state works for free user without paywall', (tester) async {
      await tester.pumpWidget(
        _wrapCalculator(
          profileState: const ProfileEmpty(),
          isPro: false,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('ballistic-calc-empty-rifle-banner')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('ballistic-calc-create-rifle-btn')),
        findsOneWidget,
      );
      expect(find.text('SAMPLE'), findsOneWidget);
      // Firing solution still computes using sample .308 Win
      expect(find.byKey(const Key('solution-elevation-box')), findsOneWidget);
      expect(find.byKey(const Key('solution-windage-box')), findsOneWidget);
    });

    testWidgets('tapping wind clock chips flips windage direction', (tester) async {
      await tester.pumpWidget(
        _wrapCalculator(
          profileState: ProfileLoaded(_rifle308, profiles: [_rifle308]),
        ),
      );
      await tester.pumpAndSettle();

      // Default is 3 o'clock (from right) -> dial RIGHT
      expect(find.text('RIGHT'), findsOneWidget);

      // Scroll to wind clock and tap 9 o'clock (from left) -> dial LEFT
      final chip9 = find.byKey(const Key('wind-clock-9'));
      await tester.scrollUntilVisible(
        chip9,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(chip9);
      await tester.pumpAndSettle();
      await tester.tap(chip9);
      await tester.pumpAndSettle();

      // Scroll back up to check windage direction
      await tester.scrollUntilVisible(
        find.byKey(const Key('solution-windage-box')),
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('LEFT'), findsOneWidget);
    });

    testWidgets('environment card expands, loads live weather, and resets ICAO', (tester) async {
      await tester.pumpWidget(
        _wrapCalculator(
          profileState: ProfileLoaded(_rifle308, profiles: [_rifle308]),
          initialLat: 44.65,
          initialLon: -63.57,
          weatherFetcher: (lat, lon) async => const WeatherData(
            temperatureF: 32,
            humidityPercent: 80,
            pressureInHg: 30.25,
            windSpeedMph: 15,
            windDirectionDeg: 90,
            altitudeFt: 200,
            source: WeatherSource.live,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final toggle = find.byKey(const Key('atmosphere-toggle'));
      await tester.scrollUntilVisible(
        toggle,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(toggle);
      await tester.pumpAndSettle();

      final liveBtn = find.byKey(const Key('btn-live-weather'));
      await tester.scrollUntilVisible(
        liveBtn,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(liveBtn);
      await tester.pumpAndSettle();

      expect(find.text('LIVE'), findsOneWidget);

      await tester.tap(find.byKey(const Key('btn-reset-icao')));
      await tester.pumpAndSettle();

      expect(find.text('ICAO'), findsOneWidget);
    });

    testWidgets('renders metric units and DOPE range card', (tester) async {
      await tester.pumpWidget(
        _wrapCalculator(
          profileState: ProfileLoaded(
            _rifle308,
            profiles: [_rifle308, _rifle65],
          ),
          units: Units.metric,
        ),
      );
      await tester.pumpAndSettle();

      // Metric suffixes shown in solution and inputs
      expect(find.textContaining('m/s'), findsWidgets);
      expect(find.textContaining('cm'), findsWidgets);

      // Dropdown switches rifle
      await tester.tap(find.byKey(const Key('ballistic-calc-rifle-dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(_rifle65.name).last);
      await tester.pumpAndSettle();
      expect(find.textContaining('6.5 Creedmoor'), findsOneWidget);

      // Scroll to Range Card (DOPE)
      final step50 = find.byKey(const Key('range-step-50'));
      await tester.scrollUntilVisible(
        step50,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('RANGE CARD (DOPE)'), findsOneWidget);
      await tester.tap(step50);
      await tester.pumpAndSettle();
      expect(find.text('150'), findsOneWidget);
    });
    testWidgets('SolutionCard Open in Calculator launches calculator pre-populated with exact map shot', (tester) async {
      const mapWeather = WeatherData(
        temperatureF: 42,
        humidityPercent: 65,
        pressureInHg: 29.40,
        windSpeedMph: 12,
        windDirectionDeg: 180, // S wind
        altitudeFt: 1200,
        source: WeatherSource.live,
      );
      final mapSolution = BallisticSolver.solve(
        profile: _rifle65,
        weather: mapWeather,
        horizontalRangeYards: 450,
        elevationDiffFt: 100,
        shootingAzimuthDeg: 90, // E -> S wind is 3 o'clock
      );
      final calcInput = BallisticCalcInput.fromMapShot(
        solution: mapSolution,
        weather: mapWeather,
        shootingAzimuthDeg: 90,
      );

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<ProfileCubit>.value(
              value: _TestProfileCubit(
                ProfileLoaded(_rifle308, profiles: [_rifle308, _rifle65]),
              ),
            ),
            BlocProvider<UnitsCubit>.value(
              value: _TestUnitsCubit(Units.imperial),
            ),
            BlocProvider<SubscriptionCubit>.value(
              value: _TestSubscriptionCubit(isPro: false),
            ),
            BlocProvider<ShotgunPatternCubit>.value(
              value: _TestShotgunPatternCubit(),
            ),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: Builder(
              builder: (context) => Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: SolutionCard(
                    solution: mapSolution,
                    onDismiss: () {},
                    onOpenCalculator: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => BallisticCalculatorScreen(
                            initialInput: calcInput,
                            initialRifleId: _rifle65.id,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final openBtn = find.byKey(const Key('solution-open-in-calculator'));
      expect(openBtn, findsOneWidget);
      await tester.tap(openBtn);
      await tester.pumpAndSettle();

      // Verify calculator opened with exact rifle and matching elevation/windage
      expect(find.text('Ballistic Calculator'), findsOneWidget);
      expect(find.textContaining('6.5 Creedmoor'), findsOneWidget);
      expect(
        find.text('${mapSolution.dropMoa.abs().toStringAsFixed(1)} MOA'),
        findsOneWidget,
      );
      expect(
        find.text('${mapSolution.windDriftMoa.abs().toStringAsFixed(1)} MOA'),
        findsOneWidget,
      );
      expect(find.text('RIGHT'), findsOneWidget);
    });

    testWidgets(
      'Pick Shooter & Target on Map button invokes callback with current input',
      (tester) async {
        BallisticCalcInput? pickedInput;
        String? pickedRifleId;
        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<ProfileCubit>.value(
                value: _TestProfileCubit(
                  ProfileLoaded(_rifle65, profiles: [_rifle65]),
                ),
              ),
              BlocProvider<UnitsCubit>.value(
                value: _TestUnitsCubit(Units.imperial),
              ),
              BlocProvider<SubscriptionCubit>.value(
                value: _TestSubscriptionCubit(isPro: false),
              ),
            ],
            child: MaterialApp(
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => BallisticCalculatorScreen(
                              initialInput: const BallisticCalcInput(
                                distanceYards: 350,
                              ),
                              initialRifleId: _rifle65.id,
                              onPickOnMap: (input, rifleId) {
                                pickedInput = input;
                                pickedRifleId = rifleId;
                              },
                            ),
                          ),
                        );
                      },
                      child: const Text('Open Calc'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Calc'));
        await tester.pumpAndSettle();

        final pickBtn = find.byKey(const Key('ballistic-calc-pick-on-map'));
        await tester.scrollUntilVisible(
          pickBtn,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(pickBtn, findsOneWidget);
        await tester.tap(pickBtn);
        await tester.pumpAndSettle();

        expect(pickedInput?.distanceYards, 350);
        expect(pickedRifleId, _rifle65.id);
      },
    );
  });
}

