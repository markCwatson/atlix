import 'package:flutter/widgets.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';

import 'weather/wind_pill.dart';

/// Gap (pt) between the safe-area top and the top-left weapon profile pill.
/// Nothing sits above the pill (the scale bar lives bottom-right).
const double kProfilePillTopGap = 8;

/// Margin (pt) of the Mapbox scale bar from the bottom/right safe edge.
const double kMapScaleBarMargin = 6;

/// Space (pt) kept under the right-hand map button column for the scale bar
/// (bar + labels ~18 pt, plus breathing room above and below).
const double kRightButtonsBottomGap = 30;

/// Top of the top-left weapon profile pill for the safe-area [padding].
double profilePillTop(EdgeInsets padding) => padding.top + kProfilePillTopGap;

/// Bottom of the right-hand map button column; leaves room for the scale bar
/// beneath it.
double rightButtonsBottom(EdgeInsets padding) =>
    padding.bottom + kRightButtonsBottomGap;

/// Gap (pt) between the top of the right-hand button column and the 3D
/// elevation exaggeration slider above it.
const double kExaggerationSliderGap = 12;

/// Bottom of the 3D exaggeration slider: sits [kExaggerationSliderGap]
/// above the right-hand button column of height [sideButtonsHeight].
double exaggerationSliderBottom(EdgeInsets padding, double sideButtonsHeight) =>
    rightButtonsBottom(padding) + sideButtonsHeight + kExaggerationSliderGap;

/// Scale bar pinned to the bottom-right corner, below the right-hand map
/// buttons. Android draws edge-to-edge, so the bottom inset is added there;
/// iOS already lays ornaments out inside the safe area.
ScaleBarSettings mapScaleBarSettings(
  EdgeInsets padding, {
  required bool android,
}) => ScaleBarSettings(
  enabled: true,
  position: OrnamentPosition.BOTTOM_RIGHT,
  marginBottom: (android ? padding.bottom : 0) + kMapScaleBarMargin,
  marginRight: 12,
  marginTop: 0,
  marginLeft: 0,
);

/// Compass pinned top-right and always shown (also when facing north), so
/// the top-right HUD column (weather pill etc.) always sits under it.
CompassSettings mapCompassSettings(
  EdgeInsets padding, {
  required bool android,
}) => CompassSettings(
  enabled: true,
  visibility: true,
  fadeWhenFacingNorth: false,
  position: OrnamentPosition.TOP_RIGHT,
  marginTop: (android ? padding.top : 0) + kMapCompassMargin,
  marginRight: kMapCompassMargin,
);
