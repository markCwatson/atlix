import 'dart:math' as math;

import 'package:atlix/services/stand_wind_service.dart';
import 'package:atlix/widgets/stands/map_good_wind_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MapGoodWindOverlay.directionAt', () {
    const size = Size.square(MapGoodWindOverlay.ringRadius * 2);
    final center = Offset(size.width / 2, size.height / 2);

    Offset atScreenDeg(double deg, double radius) {
      final rad = (deg - 90) * math.pi / 180;
      return center + Offset(math.cos(rad) * radius, math.sin(rad) * radius);
    }

    test('returns null inside hub and outside outer ring', () {
      expect(MapGoodWindOverlay.directionAt(center, size), isNull);
      expect(
        MapGoodWindOverlay.directionAt(
          center + const Offset(0, MapGoodWindOverlay.hubRadius - 2),
          size,
        ),
        isNull,
      );
      expect(
        MapGoodWindOverlay.directionAt(
          center + const Offset(0, MapGoodWindOverlay.ringRadius + 2),
          size,
        ),
        isNull,
      );
    });

    test('maps all 8 directions accurately at 0 deg map bearing', () {
      for (final dir in StandWindService.compassDirections) {
        final deg = StandWindService.directionDegrees[dir]!;
        expect(
          MapGoodWindOverlay.directionAt(atScreenDeg(deg, 85), size),
          dir,
          reason: '0 deg bearing -> $dir',
        );
      }
    });

    test('rotates sectors with mapBearingDeg so top of screen matches map heading', () {
      // When map is rotated 90 deg clockwise (East is at top of screen),
      // tapping the top of the ring (screen 0 deg) selects East.
      expect(
        MapGoodWindOverlay.directionAt(
          atScreenDeg(0, 85),
          size,
          mapBearingDeg: 90,
        ),
        'E',
      );
      // Tapping left of the ring (screen 270 deg) selects North.
      expect(
        MapGoodWindOverlay.directionAt(
          atScreenDeg(270, 85),
          size,
          mapBearingDeg: 90,
        ),
        'N',
      );
      // When map is rotated 180 deg (South is at top of screen):
      expect(
        MapGoodWindOverlay.directionAt(
          atScreenDeg(0, 85),
          size,
          mapBearingDeg: 180,
        ),
        'S',
      );
      expect(
        MapGoodWindOverlay.directionAt(
          atScreenDeg(180, 85),
          size,
          mapBearingDeg: 180,
        ),
        'N',
      );
    });
  });

  group('MapGoodWindOverlay widget', () {
    testWidgets('toggles sectors, clears, and fires Done / Cancel', (
      tester,
    ) async {
      var selected = <String>['NW'];
      var doneCount = 0;
      var cancelCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => MapGoodWindOverlay(
                standName: 'North Oak',
                selected: selected,
                currentWindDirectionDeg: 270,
                onChanged: (v) => setState(() => selected = v),
                onCancel: () => cancelCount++,
                onDone: () => doneCount++,
              ),
            ),
          ),
        ),
      );

      expect(find.text('Good Winds · North Oak'), findsOneWidget);
      expect(find.text('Good winds: NW'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('map-good-wind-W')));
      await tester.pump();
      expect(selected, ['W', 'NW']);
      expect(find.text('Good winds: W, NW'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('map-good-wind-clear')));
      await tester.pump();
      expect(selected, isEmpty);
      expect(find.text('No good winds selected'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('map-good-wind-N')));
      await tester.pump();
      expect(selected, ['N']);

      await tester.tap(find.byKey(const ValueKey('map-good-wind-done')));
      await tester.tap(find.byKey(const ValueKey('map-good-wind-cancel')));
      expect(doneCount, 1);
      expect(cancelCount, 1);
    });
  });
}
