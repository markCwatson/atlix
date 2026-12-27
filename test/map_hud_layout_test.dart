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

  test('native Mapbox scale bar is always disabled', () {
    for (final android in [true, false]) {
      expect(mapScaleBarSettings(pad, android: android).enabled, isFalse);
    }
    expect(
      mapScaleBarSettings(pad, android: false, isMetric: true).isMetricUnits,
      isTrue,
    );
    expect(mapScaleBarSettings(pad, android: false).isMetricUnits, isNull);
    // A units toggle re-sends settings; it must still disable the bar.
    expect(
      mapScaleBarSettings(pad, android: true, isMetric: false).enabled,
      isFalse,
    );
  });

  test('logo and subtle (i) tucked together bottom-left on both platforms', () {
    for (final android in [true, false]) {
      final inset = android ? 34 : 0;
      final l = mapLogoSettings(pad, android: android);
      expect(l.position, OrnamentPosition.BOTTOM_LEFT);
      expect(l.marginLeft, kMapOrnamentMargin);
      expect(l.marginBottom, inset + kMapOrnamentMargin);
      final a = mapAttributionSettings(pad, android: android);
      expect(a.position, OrnamentPosition.BOTTOM_LEFT);
      expect(a.marginLeft, kMapOrnamentMargin + kMapLogoWidth + 6);
      expect(a.marginLeft, kMapAttributionMarginLeft);
      // Vertically centred on the wordmark.
      expect(
        a.marginBottom! + kMapAttributionHeight / 2,
        closeTo(l.marginBottom! + kMapLogoHeight / 2, 0.01),
      );
      // Subtle, but still shown and tappable (attribution sheet).
      expect(a.iconColor, kMapAttributionIconColor);
      expect(a.enabled, isTrue);
      expect(a.clickable, isTrue);
    }
  });

  test('(i) sits right of the wordmark without overlapping it', () {
    const logoRight = kMapOrnamentMargin + kMapLogoWidth;
    expect(kMapAttributionLeft, greaterThanOrEqualTo(logoRight));
    expect(kMapAttributionLeft - logoRight, kMapAttributionGap);
    // Whole strip is well inside the narrowest phone.
    for (final w in widths) {
      expect(kMapBottomStripRight, lessThan(w / 2), reason: '@ $w');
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

  test('compass is always visible top-left (no fade at north)', () {
    for (final android in [true, false]) {
      final c = mapCompassSettings(pad, android: android);
      expect(c.enabled, isTrue);
      expect(c.visibility, isTrue);
      expect(c.fadeWhenFacingNorth, isFalse);
      expect(c.position, OrnamentPosition.TOP_LEFT);
      expect(c.marginTop, (android ? 47 : 0) + kMapCompassMargin);
      expect(c.marginLeft, kMapCompassMargin);
      // Weather pill column moved up to top margin now that compass is top-left.
      expect(topRightHudTop(pad), pad.top + kMapCompassMargin);
      // Full-width top banners sit cleanly below the compass & weather pill row.
      expect(
        topBannerTop(pad) - pad.top,
        greaterThan(kMapCompassMargin + kMapCompassSize),
      );
    }
  });
}
