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

  test('scale bar is bottom-right, below the right-hand buttons', () {
    for (final android in [true, false]) {
      final s = mapScaleBarSettings(pad, android: android);
      expect(s.position, OrnamentPosition.BOTTOM_RIGHT);
      expect(s.enabled, isTrue);
      expect(s.marginBottom, (android ? 34 : 0) + kMapScaleBarMargin);
      // Buttons leave room above the bar.
      expect(
        rightButtonsBottom(pad) - pad.bottom,
        greaterThan(kMapScaleBarMargin + 18),
      );
    }
  });

  test('3D exaggeration slider keeps a 12 pt gap above the right buttons',
      () {
    for (final h in [252.0, 304.0]) {
      final columnTop = rightButtonsBottom(pad) + h;
      expect(exaggerationSliderBottom(pad, h) - columnTop, 12);
      expect(exaggerationSliderBottom(pad, h) - columnTop,
          kExaggerationSliderGap);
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
