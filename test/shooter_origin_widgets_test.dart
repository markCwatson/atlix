import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/blocs/shooter_origin_cubit.dart';
import 'package:atlix/models/pattern_result.dart';
import 'package:atlix/models/shot_solution.dart';
import 'package:atlix/models/weather_data.dart';
import 'package:atlix/widgets/pattern_card.dart';
import 'package:atlix/widgets/shooter_origin_bar.dart';
import 'package:atlix/widgets/shooter_origin_sheet.dart';
import 'package:atlix/widgets/shot_pick_banner.dart';
import 'package:atlix/widgets/solution_card.dart';

const _solution = ShotSolution(
  rangeYards: 450,
  shotAngleDeg: 5.7,
  dropInches: -40,
  dropMoa: -8.5,
  dropClicks: -34,
  windDriftInches: 6,
  windDriftMoa: 1.3,
  windDriftClicks: 5,
  velocityAtTargetFps: 1900,
  energyAtTargetFtLbs: 1300,
  timeOfFlightSec: 0.62,
  densityAltitudeFt: 4200,
  weatherSource: WeatherSource.estimated,
  headwindMph: 1,
  crosswindMph: 5,
);

const _pattern = PatternResult(
  distanceYards: 32,
  spreadDiameterInches: 30,
  r50Inches: 9,
  r75Inches: 13,
  pelletsIn10Circle: 70,
  pelletsIn20Circle: 160,
  poiOffsetXInches: 0,
  poiOffsetYInches: 0,
  isCalibrated: false,
  totalPellets: 281,
);

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  group('SolutionCard shooter origin', () {
    testWidgets('default card has no From strip (existing look)', (t) async {
      await t.pumpWidget(
        _host(SolutionCard(solution: _solution, onDismiss: () {})),
      );
      expect(find.byKey(const Key('shooter-origin-label')), findsNothing);
      expect(find.text('TARGET SOLUTION'), findsOneWidget);
      expect(find.text('450 yds'), findsOneWidget);
    });

    testWidgets('GPS shot says current location and hides Use GPS', (t) async {
      await t.pumpWidget(
        _host(
          SolutionCard(
            solution: _solution,
            onDismiss: () {},
            onSetShooter: () {},
            onMoveTarget: () {},
            onSwap: () {},
            onUseGps: () {},
          ),
        ),
      );
      expect(find.text('From: your current location'), findsOneWidget);
      expect(find.byKey(const Key('set-shooter-button')), findsOneWidget);
      expect(find.byKey(const Key('move-target-button')), findsOneWidget);
      expect(find.byKey(const Key('swap-button')), findsOneWidget);
      expect(find.byKey(const Key('use-gps-button')), findsNothing);
    });

    testWidgets('custom origin is clearly labelled and offers Use GPS', (
      t,
    ) async {
      var usedGps = 0, setShooter = 0, moveTarget = 0, swapped = 0;
      await t.pumpWidget(
        _host(
          SolutionCard(
            solution: _solution,
            fromCustomOrigin: true,
            onDismiss: () {},
            onSetShooter: () => setShooter++,
            onMoveTarget: () => moveTarget++,
            onSwap: () => swapped++,
            onUseGps: () => usedGps++,
          ),
        ),
      );
      expect(find.text('From: custom shooter point'), findsOneWidget);

      await t.tap(find.byKey(const Key('set-shooter-button')));
      await t.tap(find.byKey(const Key('move-target-button')));
      await t.tap(find.byKey(const Key('swap-button')));
      await t.tap(find.byKey(const Key('use-gps-button')));
      expect([setShooter, moveTarget, swapped, usedGps], [1, 1, 1, 1]);
    });

    testWidgets('custom origin label shows even with no actions', (t) async {
      await t.pumpWidget(
        _host(
          SolutionCard(
            solution: _solution,
            fromCustomOrigin: true,
            onDismiss: () {},
          ),
        ),
      );
      expect(find.text('From: custom shooter point'), findsOneWidget);
      expect(find.byKey(const Key('set-shooter-button')), findsNothing);
    });

    testWidgets('warns when terrain elevation was unavailable', (t) async {
      await t.pumpWidget(
        _host(
          SolutionCard(
            solution: _solution,
            elevationAvailable: false,
            onDismiss: () {},
          ),
        ),
      );
      expect(
        find.byKey(const Key('elevation-unavailable-note')),
        findsOneWidget,
      );

      await t.pumpWidget(
        _host(SolutionCard(solution: _solution, onDismiss: () {})),
      );
      expect(find.byKey(const Key('elevation-unavailable-note')), findsNothing);
    });

    testWidgets('still shows the rifle numbers', (t) async {
      await t.pumpWidget(
        _host(
          SolutionCard(
            solution: _solution,
            fromCustomOrigin: true,
            onDismiss: () {},
            onSetShooter: () {},
          ),
        ),
      );
      expect(find.text('Elevation'), findsOneWidget);
      expect(find.text('34 clicks'), findsOneWidget);
      expect(find.text('+5.7°'), findsOneWidget);
    });
  });

  group('PatternCard (shotgun) shooter origin', () {
    testWidgets('default card has no From strip', (t) async {
      await t.pumpWidget(
        _host(PatternCard(result: _pattern, onDismiss: () {})),
      );
      expect(find.byKey(const Key('shooter-origin-label')), findsNothing);
      expect(find.text('PATTERN ESTIMATE'), findsOneWidget);
    });

    testWidgets('custom origin shows label and wired actions', (t) async {
      var usedGps = 0, setShooter = 0, moveTarget = 0, swapped = 0;
      await t.pumpWidget(
        _host(
          PatternCard(
            result: _pattern,
            fromCustomOrigin: true,
            onDismiss: () {},
            onSetShooter: () => setShooter++,
            onMoveTarget: () => moveTarget++,
            onSwap: () => swapped++,
            onUseGps: () => usedGps++,
          ),
        ),
      );
      expect(find.text('From: custom shooter point'), findsOneWidget);
      expect(find.text('32 yds'), findsOneWidget);
      await t.tap(find.byKey(const Key('set-shooter-button')));
      await t.tap(find.byKey(const Key('move-target-button')));
      await t.tap(find.byKey(const Key('swap-button')));
      await t.tap(find.byKey(const Key('use-gps-button')));
      expect([setShooter, moveTarget, swapped, usedGps], [1, 1, 1, 1]);
    });

    testWidgets('GPS shot offers Set shooter but not Use GPS', (t) async {
      await t.pumpWidget(
        _host(
          PatternCard(
            result: _pattern,
            onDismiss: () {},
            onSetShooter: () {},
            onUseGps: () {},
          ),
        ),
      );
      expect(find.text('From: your current location'), findsOneWidget);
      expect(find.byKey(const Key('set-shooter-button')), findsOneWidget);
      expect(find.byKey(const Key('use-gps-button')), findsNothing);
    });
  });

  group('ShooterOriginBar', () {
    testWidgets('only shows the actions it is given', (t) async {
      await t.pumpWidget(
        _host(ShooterOriginBar(customOrigin: false, onSetShooter: () {})),
      );
      expect(find.byKey(const Key('set-shooter-button')), findsOneWidget);
      expect(find.byKey(const Key('move-target-button')), findsNothing);
      expect(find.byKey(const Key('swap-button')), findsNothing);
    });
  });

  group('ShooterOriginSheet', () {
    testWidgets('GPS mode: pick on map works, Use GPS disabled', (t) async {
      var picked = 0, gps = 0;
      await t.pumpWidget(
        _host(
          ShooterOriginSheet(
            customOrigin: false,
            onPickOnMap: () => picked++,
            onUseGps: () => gps++,
          ),
        ),
      );
      expect(
        find.text('Shots are calculated from your current location.'),
        findsOneWidget,
      );
      await t.tap(find.byKey(const Key('shooter-sheet-pick')));
      await t.tap(find.byKey(const Key('shooter-sheet-use-gps')));
      expect([picked, gps], [1, 0]);
    });

    testWidgets('custom mode: Use GPS resets', (t) async {
      var gps = 0;
      await t.pumpWidget(
        _host(
          ShooterOriginSheet(
            customOrigin: true,
            onPickOnMap: () {},
            onUseGps: () => gps++,
          ),
        ),
      );
      expect(
        find.text('Shots are calculated from your custom shooter point.'),
        findsOneWidget,
      );
      await t.tap(find.byKey(const Key('shooter-sheet-use-gps')));
      expect(gps, 1);
    });
  });

  group('ShotPickBanner', () {
    testWidgets('explains what the next tap does and can be cancelled', (
      t,
    ) async {
      var cancelled = 0;
      await t.pumpWidget(
        _host(
          ShotPickBanner(
            mode: ShotPickMode.shooter,
            onCancel: () => cancelled++,
          ),
        ),
      );
      expect(find.text('Tap the map to set the shooter point'), findsOneWidget);
      await t.tap(find.byKey(const Key('shot-pick-cancel')));
      expect(cancelled, 1);

      await t.pumpWidget(
        _host(ShotPickBanner(mode: ShotPickMode.target, onCancel: () {})),
      );
      expect(find.text('Tap the map to move the target'), findsOneWidget);
    });

    testWidgets('renders nothing when not picking', (t) async {
      await t.pumpWidget(
        _host(ShotPickBanner(mode: ShotPickMode.none, onCancel: () {})),
      );
      expect(find.byKey(const Key('shot-pick-banner')), findsNothing);
    });
  });

  group('map zoom buttons are gone', () {
    // MapScreen needs a live Mapbox view, so check its sources directly.
    final mapSources = [
      File('lib/screens/map/map_screen.dart'),
      ...Directory(
        'lib/screens/map',
      ).listSync().whereType<File>().where((f) => f.path.endsWith('.dart')),
    ];
    final source = mapSources.map((f) => f.readAsStringSync()).join('\n');

    test('no + / - zoom buttons or handlers on the map screen', () {
      expect(source.contains('_zoomIn'), isFalse);
      expect(source.contains('_zoomOut'), isFalse);
      expect(source.contains('_mapButton(Icons.add'), isFalse);
      expect(source.contains('_mapButton(Icons.remove'), isFalse);
    });

    test('shooter button replaces them in the side bar', () {
      expect(source.contains('_shooterButton()'), isTrue);
      // Pinch-zoom/profile-based camera zoom stays.
      expect(source.contains('_adjustZoomForProfile'), isTrue);
    });
  });
}
