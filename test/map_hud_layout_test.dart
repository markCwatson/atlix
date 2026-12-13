import 'package:atlix/widgets/map_hud_layout.dart';
import 'package:atlix/widgets/weather/wind_pill.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';

void main() {
  const pad = EdgeInsets.only(top: 47, bottom: 34);

  test('profile pill sits right under the safe-area top', () {
    expect(profilePillTop(pad), 47 + kProfilePillTopGap);
  });

  const widths = [360.0, 375.0, 390.0, 393.0, 412.0, 430.0];

  test('scale bar is bottom-left, right of the Mapbox wordmark', () {
    // BOTTOM_RIGHT is mis-laid-out by the iOS SDK (bars run off screen), so
    // the bar is left-anchored beside the logo.
    for (final android in [true, false]) {
      final s = mapScaleBarSettings(pad, android: android);
      expect(s.position, OrnamentPosition.BOTTOM_LEFT);
      expect(s.enabled, isTrue);
      expect(s.marginLeft, kMapScaleBarMarginLeft);
      expect(s.marginBottom, (android ? 34 : 0) + kMapScaleBarMarginBottom);
      // Starts clear of the wordmark.
      expect(
        s.marginLeft! - (kMapOrnamentMargin + kMapLogoWidth),
        greaterThanOrEqualTo(kMapOrnamentGap),
      );
    }
    expect(
      mapScaleBarSettings(pad, android: false, isMetric: true).isMetricUnits,
      isTrue,
    );
    expect(mapScaleBarSettings(pad, android: false).isMetricUnits, isNull);
  });

  test('logo bottom-left and (i) bottom-right on both platforms', () {
    for (final android in [true, false]) {
      final inset = android ? 34 : 0;
      final l = mapLogoSettings(pad, android: android);
      expect(l.position, OrnamentPosition.BOTTOM_LEFT);
      expect(l.marginLeft, kMapOrnamentMargin);
      expect(l.marginBottom, inset + kMapOrnamentMargin);
      final a = mapAttributionSettings(pad, android: android);
      expect(a.position, OrnamentPosition.BOTTOM_RIGHT);
      expect(a.marginRight, kMapOrnamentMargin);
      expect(a.marginBottom, inset + kMapOrnamentMargin);
    }
  });

  test('widest scale bar stays on screen and clear of (i) on 360-430 pt', () {
    for (final w in widths) {
      expect(mapScaleBarMaxRight(w), lessThan(w), reason: 'on screen @ $w');
      expect(
        mapAttributionLeft(w) - mapScaleBarMaxRight(w),
        greaterThanOrEqualTo(kMapOrnamentGap / 2),
        reason: 'clear of (i) @ $w',
      );
    }
  });

  test('both button columns share one elevation above the ornament strip', () {
    expect(leftButtonsBottom(pad), rightButtonsBottom(pad));
    expect(leftButtonsBottom(pad), sideButtonsBottom(pad));
    for (final p in [pad, EdgeInsets.zero]) {
      // Column bottom is above the top of the logo / scale bar / (i).
      expect(
        sideButtonsBottom(p) - p.bottom - kMapBottomStripHeight,
        greaterThanOrEqualTo(kSideButtonsStripGap),
      );
      expect(
        kMapBottomStripHeight,
        greaterThanOrEqualTo(kMapOrnamentMargin + kMapLogoHeight),
      );
    }
  });

  test('3D exaggeration slider keeps a 12 pt gap above the right buttons', () {
    for (final h in [252.0, 304.0]) {
      final columnTop = rightButtonsBottom(pad) + h;
      expect(exaggerationSliderBottom(pad, h) - columnTop, 12);
      expect(
        exaggerationSliderBottom(pad, h) - columnTop,
        kExaggerationSliderGap,
      );
    }
  });

  test('compass is always visible top-right (no fade at north)', () {
    for (final android in [true, false]) {
      final c = mapCompassSettings(pad, android: android);
      expect(c.enabled, isTrue);
      expect(c.visibility, isTrue);
      expect(c.fadeWhenFacingNorth, isFalse);
      expect(c.position, OrnamentPosition.TOP_RIGHT);
      expect(c.marginTop, (android ? 47 : 0) + kMapCompassMargin);
      // Weather pill column clears the compass.
      expect(
        topRightHudTop(pad) - pad.top,
        greaterThan(kMapCompassMargin + kMapCompassSize),
      );
    }
  });
}
