import 'package:flutter/widgets.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';

import 'weather/wind_pill.dart';

/// Gap (pt) between the safe-area top and the top-left weapon profile pill.
/// Nothing sits above the pill.
const double kProfilePillTopGap = 8;

/// Margin (pt) of the bottom ornament strip (Mapbox logo and attribution (i)
/// button) from the bottom/left safe edges.
const double kMapOrnamentMargin = 8;

/// Mapbox wordmark size (pt): 85 x 21 on iOS, ~88 wide on Android.
const double kMapLogoWidth = 88;
const double kMapLogoHeight = 21;

/// Attribution (i) button size (pt, 24 native + slack on width).
const double kMapAttributionWidth = 28;
const double kMapAttributionHeight = 24;

/// Gap (pt) between the Mapbox wordmark and the (i) tucked beside it.
const double kMapAttributionGap = 6;

/// Left margin of the (i): starts right of the Mapbox wordmark.
const double kMapAttributionMarginLeft =
    kMapOrnamentMargin + kMapLogoWidth + kMapAttributionGap;

/// Bottom margin of the (i): vertically centred on the wordmark.
const double kMapAttributionMarginBottom =
    kMapOrnamentMargin + (kMapLogoHeight - kMapAttributionHeight) / 2;

/// Subtle semi-transparent white for the (i) icon (ARGB), readable on
/// satellite imagery without drawing the eye like the default blue.
const int kMapAttributionIconColor = 0xCCFFFFFF;

/// Height (pt) of the bottom ornament strip above the safe-area bottom.
const double kMapBottomStripHeight = kMapOrnamentMargin + kMapLogoHeight;

/// Space (pt) kept between the side button columns and the ornament strip.
const double kSideButtonsStripGap = 8;

/// Bottom of BOTH side button columns (left and right) so they sit at the
/// same elevation, clear of the bottom ornament strip.
double sideButtonsBottom(EdgeInsets padding) =>
    padding.bottom + kMapBottomStripHeight + kSideButtonsStripGap;

/// Kept for callers of the right-hand column; same as [sideButtonsBottom].
double rightButtonsBottom(EdgeInsets padding) => sideButtonsBottom(padding);

/// Bottom of the left-hand button column; same as the right-hand one.
double leftButtonsBottom(EdgeInsets padding) => sideButtonsBottom(padding);

/// Top of the top-left weapon profile pill for the safe-area [padding].
double profilePillTop(EdgeInsets padding) => padding.top + kProfilePillTopGap;

/// Gap (pt) between the top of the right-hand button column and the 3D
/// elevation exaggeration slider above it.
const double kExaggerationSliderGap = 12;

/// Bottom of the 3D exaggeration slider: sits [kExaggerationSliderGap]
/// above the right-hand button column of height [sideButtonsHeight].
double exaggerationSliderBottom(EdgeInsets padding, double sideButtonsHeight) =>
    rightButtonsBottom(padding) + sideButtonsHeight + kExaggerationSliderGap;

/// Bottom ornament strip, left to right: Mapbox wordmark, subtle (i).
///
/// The native Mapbox scale bar is disabled (the app draws its own zoom-only
/// scale bar under the top-left weapon profile pill, see ZoomScaleBar).
/// Android draws edge-to-edge, so the bottom inset is added there; iOS
/// already lays ornaments out inside the safe area.
ScaleBarSettings mapScaleBarSettings(
  EdgeInsets padding, {
  required bool android,
  bool? isMetric,
}) => ScaleBarSettings(enabled: false, isMetricUnits: isMetric);

/// Mapbox wordmark, bottom-left.
LogoSettings mapLogoSettings(EdgeInsets padding, {required bool android}) =>
    LogoSettings(
      position: OrnamentPosition.BOTTOM_LEFT,
      marginLeft: kMapOrnamentMargin,
      marginBottom: (android ? padding.bottom : 0) + kMapOrnamentMargin,
      marginRight: 0,
      marginTop: 0,
    );

/// Attribution (i) button, bottom-left, tucked right beside the wordmark.
/// Stays enabled and clickable so Mapbox's attribution / telemetry sheet
/// still opens on tap.
AttributionSettings mapAttributionSettings(
  EdgeInsets padding, {
  required bool android,
}) => AttributionSettings(
  enabled: true,
  clickable: true,
  iconColor: kMapAttributionIconColor,
  position: OrnamentPosition.BOTTOM_LEFT,
  marginLeft: kMapAttributionMarginLeft,
  marginBottom: (android ? padding.bottom : 0) + kMapAttributionMarginBottom,
  marginRight: 0,
  marginTop: 0,
);

/// Left edge (pt) of the attribution (i) button.
const double kMapAttributionLeft = kMapAttributionMarginLeft;

/// Right edge (pt) of the bottom ornament strip (wordmark + gap + (i)).
const double kMapBottomStripRight =
    kMapAttributionMarginLeft + kMapAttributionWidth;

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
