import 'dart:math' as math;

import 'package:atlix/services/map_scale_bar_math.dart';
import 'package:atlix/services/units.dart';
import 'package:atlix/widgets/map_hud_layout.dart';
import 'package:atlix/widgets/zoom_scale_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('scale math', () {
    test('512 px tiles: meters per pixel at zoom 0 equator', () {
      expect(metersPerPixel(0, 0), closeTo(78271.516964, 0.001));
    });

    test('meters per pixel at Halifax (44.65 N)', () {
      final expected =
          78271.51696402048 * math.cos(44.65 * math.pi / 180) / 1024;
      expect(metersPerPixel(10, 44.65), closeTo(expected, 1e-6));
      expect(metersPerPixel(10, 44.65), lessThan(metersPerPixel(10, 0)));
    });

    test('latitude is clamped away from the poles', () {
      expect(metersPerPixel(5, 90), metersPerPixel(5, 85));
      expect(metersPerPixel(5, -90), metersPerPixel(5, -85));
      expect(metersPerPixel(5, 90), greaterThan(0));
      expect(metersPerPixel(5, double.nan).isFinite, isTrue);
    });

    test('each zoom level halves meters per pixel', () {
      expect(
        metersPerPixel(13, 44.65) / metersPerPixel(12, 44.65),
        closeTo(0.5, 1e-12),
      );
    });

    for (final units in [Units.metric, Units.imperial]) {
      test('nice steps keep width near 60-110 px (${units.system})', () {
        final steps = units.isMetric ? kMetricScaleSteps : kImperialScaleSteps;
        final labels = steps.map((s) => s.label).toSet();
        for (final lat in [0.0, 44.65, -33.9, 64.0]) {
          for (var z = 1.0; z <= 21.0; z += 0.25) {
            final c = chooseScaleBar(zoom: z, latitude: lat, units: units);
            final mpp = metersPerPixel(z, lat);
            expect(labels, contains(c.label));
            expect(c.widthPx, closeTo(c.meters / mpp, 1e-9));
            final widths = steps.map((s) => s.meters / mpp).toList();
            final anyFits = widths.any(
              (w) => w >= kScaleBarMinWidth && w <= kScaleBarMaxWidth,
            );
            if (anyFits) {
              expect(
                c.widthPx,
                inInclusiveRange(kScaleBarMinWidth, kScaleBarMaxWidth),
                reason: 'z=$z lat=$lat ${c.label}',
              );
            } else {
              // 1-2-5 steps can straddle the window at low zooms; then the
              // chosen step must be the one closest to it.
              double dist(double w) => w < kScaleBarMinWidth
                  ? kScaleBarMinWidth - w
                  : (w > kScaleBarMaxWidth ? w - kScaleBarMaxWidth : 0);
              final nearest = widths.map(dist).reduce(math.min);
              expect(dist(c.widthPx), closeTo(nearest, 1e-9));
              expect(c.widthPx, inInclusiveRange(40, 140));
            }
          }
        }
      });

      test('bar width is accurate for a known camera (${units.system})', () {
        final c = chooseScaleBar(zoom: 14, latitude: 44.65, units: units);
        expect(c.widthPx * metersPerPixel(14, 44.65), closeTo(c.meters, 1e-9));
      });
    }

    test('metric labels use m / km', () {
      final labels = kMetricScaleSteps.map((s) => s.label).toList();
      expect(labels, containsAll(['10 m', '500 m', '1 km', '2 km', '50 km']));
      expect(
        labels.every((l) => l.endsWith(' m') || l.endsWith(' km')),
        isTrue,
      );
    });

    test('imperial labels use ft / mi', () {
      final labels = kImperialScaleSteps.map((s) => s.label).toList();
      expect(
        labels,
        containsAll([
          '50 ft',
          '100 ft',
          '1000 ft',
          '0.25 mi',
          '0.5 mi',
          '5 mi',
        ]),
      );
      expect(
        labels.every((l) => l.endsWith(' ft') || l.endsWith(' mi')),
        isTrue,
      );
    });

    test('zooming in shrinks the labelled distance', () {
      for (final u in [Units.metric, Units.imperial]) {
        final far = chooseScaleBar(zoom: 6, latitude: 44.65, units: u);
        final near = chooseScaleBar(zoom: 16, latitude: 44.65, units: u);
        expect(near.meters, lessThan(far.meters));
      }
    });
  });

  group('zoom-only visibility', () {
    late ZoomScaleVisibility v;
    setUp(() => v = ZoomScaleVisibility());
    tearDown(() => v.dispose());

    test('hidden on load and on initial camera callbacks', () {
      expect(v.visible, isFalse);
      v.onCameraChanged(4);
      v.onCameraChanged(12); // startup placement changes zoom
      v.onCameraChanged(14);
      expect(v.visible, isFalse);
    });

    test('pan-only moves never show it', () {
      v.onCameraChanged(14);
      v.onMapIdle();
      v.onCameraChanged(14);
      v.onCameraChanged(14.005);
      expect(v.visible, isFalse);
    });

    testWidgets('shows on zoom, holds 3 s after zoom stops, then hides', (
      tester,
    ) async {
      v.onCameraChanged(14);
      v.onMapIdle();
      v.onCameraChanged(14.5);
      expect(v.visible, isTrue);
      await tester.pump(const Duration(seconds: 1));
      v.onCameraChanged(15.0); // still zooming: hold restarts
      expect(v.visible, isTrue);
      await tester.pump(const Duration(milliseconds: 2900));
      expect(v.visible, isTrue);
      await tester.pump(const Duration(milliseconds: 200));
      expect(v.visible, isFalse);
    });

    testWidgets('pan while visible does not extend the hold', (tester) async {
      v.onCameraChanged(14);
      v.onMapIdle();
      v.onCameraChanged(15);
      await tester.pump(const Duration(seconds: 2));
      v.onCameraChanged(15); // pan
      await tester.pump(const Duration(milliseconds: 1100));
      expect(v.visible, isFalse);
    });

    test('user zoom gesture settles startup when the map never goes idle',
        () {
      // iOS: onMapIdle may never fire; without the gesture the bar would
      // stay hidden forever.
      v.onCameraChanged(15);
      v.onCameraChanged(15.2);
      expect(v.visible, isFalse);
      v.onUserZoomGesture();
      v.onCameraChanged(15.4);
      expect(v.visible, isTrue);
    });

    test('startup placement before any gesture or idle stays hidden', () {
      v.onCameraChanged(4);
      v.onCameraChanged(15); // startup fly to the user location
      expect(v.visible, isFalse);
    });

    test('pans after a user zoom gesture do not show the bar', () {
      v.onCameraChanged(15);
      v.onUserZoomGesture();
      v.onCameraChanged(15.002);
      expect(v.visible, isFalse);
    });

    test('dispose cancels the hold timer', () {
      final d = ZoomScaleVisibility();
      d.onCameraChanged(14);
      d.onMapIdle();
      d.onCameraChanged(15);
      d.dispose();
      // No pending timer -> the test framework would fail otherwise.
    });
  });

  group('ZoomScaleBar widget', () {
    Widget host(ZoomScaleVisibility v, {Units units = Units.imperial}) =>
        MaterialApp(
          home: Stack(
            children: [
              Positioned(
                top: zoomScaleBarTop(const EdgeInsets.only(top: 47)),
                left: 12,
                child: ZoomScaleBar(
                  visibility: v,
                  zoom: 12,
                  latitude: 44.65,
                  units: units,
                ),
              ),
            ],
          ),
        );

    double opacity(WidgetTester t) => t
        .widget<AnimatedOpacity>(
          find.byKey(const ValueKey('zoomScaleBarOpacity')),
        )
        .opacity;

    testWidgets('hidden by default, ignores pointers, shows on zoom', (
      tester,
    ) async {
      final v = ZoomScaleVisibility();
      addTearDown(v.dispose);
      await tester.pumpWidget(host(v));
      expect(opacity(tester), 0.0);
      expect(
        find.ancestor(
          of: find.byKey(const ValueKey('zoomScaleBarLabel')),
          matching: find.byType(IgnorePointer),
        ),
        findsWidgets,
      );
      expect(
        tester.getTopLeft(find.byType(ZoomScaleBar)),
        Offset(12, zoomScaleBarTop(const EdgeInsets.only(top: 47))),
      );
      // Sits below the profile pill and above the top-centre banners (+64).
      expect(
        zoomScaleBarTop(const EdgeInsets.only(top: 47)),
        greaterThanOrEqualTo(
          profilePillTop(const EdgeInsets.only(top: 47)) + kProfilePillHeight,
        ),
      );

      v.onCameraChanged(12);
      v.onMapIdle();
      v.onCameraChanged(13);
      await tester.pump();
      await tester.pump(kZoomScaleFadeIn);
      expect(opacity(tester), 1.0);
      final label = tester.widget<Text>(
        find.byKey(const ValueKey('zoomScaleBarLabel')),
      );
      expect(
        label.data,
        chooseScaleBar(zoom: 12, latitude: 44.65, units: Units.imperial).label,
      );
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(kZoomScaleFadeOut);
      expect(opacity(tester), 0.0);
    });
  });
}
