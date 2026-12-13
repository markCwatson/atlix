import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/services/units_service.dart';
import 'package:atlix/widgets/weather/location_weather_sheet.dart';
import 'package:atlix/widgets/weather/wind_pill.dart';

/// Mirrors the map screen's top-right HUD column: the wind pill only shows
/// while ballistics wind is enabled.
class _HudHarness extends StatelessWidget {
  final bool windEnabled;
  final bool manual;
  final double speedMph;
  final double bearingDeg;
  final VoidCallback? onTap;

  const _HudHarness({
    required this.windEnabled,
    this.manual = false,
    this.speedMph = 8,
    this.bearingDeg = 270,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned(
        top: topRightHudTop(MediaQuery.of(context).padding),
        right: 12,
        child: Column(
          key: const ValueKey('top-right-hud'),
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (windEnabled)
              WindPill(
                speedMph: speedMph,
                bearingDeg: bearingDeg,
                manual: manual,
                onTap: onTap,
              ),
          ],
        ),
      ),
    ],
  );
}

void main() {
  Widget host(String country, Widget child, {double topInset = 47}) =>
      BlocProvider(
        create: (_) => UnitsCubit(UnitsService(), countryCode: country),
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: const Size(390, 844),
              padding: EdgeInsets.only(top: topInset),
            ),
            child: Scaffold(body: child),
          ),
        ),
      );

  group('top-right HUD clears the Mapbox compass', () {
    test('offset is at least 52 pt below the safe-area top', () {
      for (final top in [0.0, 24.0, 47.0, 59.0]) {
        final hudTop = topRightHudTop(EdgeInsets.only(top: top));
        expect(hudTop, greaterThanOrEqualTo(top + 52));
        // Compass occupies [top + margin, top + margin + size].
        expect(hudTop, greaterThan(top + kMapCompassMargin + kMapCompassSize));
      }
    });

    testWidgets('HUD column is laid out below the compass area', (
      tester,
    ) async {
      await tester.pumpWidget(
        host('CA', const _HudHarness(windEnabled: true), topInset: 47),
      );
      final topLeft = tester.getTopLeft(
        find.byKey(const ValueKey('top-right-hud')),
      );
      expect(topLeft.dy, greaterThanOrEqualTo(47 + 52));
    });
  });

  group('WindPill', () {
    testWidgets('metric: arrow + km/h + direction, no pencil', (tester) async {
      await tester.pumpWidget(host('CA', const _HudHarness(windEnabled: true)));
      expect(find.byKey(const ValueKey('wind-pill')), findsOneWidget);
      expect(find.byType(WindArrow), findsOneWidget);
      // 8 mph ≈ 13 km/h, from 270° = W.
      expect(find.text('13 km/h W'), findsOneWidget);
      expect(find.textContaining('✎'), findsNothing);
    });

    testWidgets('imperial + manual wind shows mph and ✎', (tester) async {
      await tester.pumpWidget(
        host(
          'US',
          const _HudHarness(
            windEnabled: true,
            manual: true,
            speedMph: 12,
            bearingDeg: 315,
          ),
        ),
      );
      expect(find.text('12 mph NW ✎'), findsOneWidget);
    });

    testWidgets('hidden when wind is off', (tester) async {
      await tester.pumpWidget(
        host('CA', const _HudHarness(windEnabled: false)),
      );
      expect(find.byKey(const ValueKey('wind-pill')), findsNothing);
      expect(find.byType(WindArrow), findsNothing);
    });

    testWidgets('tap fires onTap (opens the weather sheet)', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        host('CA', _HudHarness(windEnabled: true, onTap: () => taps++)),
      );
      await tester.tap(find.byKey(const ValueKey('wind-pill')));
      expect(taps, 1);
    });
  });
}
