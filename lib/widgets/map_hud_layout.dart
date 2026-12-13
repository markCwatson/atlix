import 'package:flutter/widgets.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';

import 'weather/wind_pill.dart';

/// Gap (pt) between the safe-area top and the top-left weapon profile pill.
/// Nothing sits above the pill (the scale bar lives bottom-right).
const double kProfilePillTopGap = 8;

/// Margin (pt) of the bottom ornament strip (Mapbox logo, scale bar and
/// attribution (i) button) from the bottom/left/right safe edges.
const double kMapOrnamentMargin = 8;

/// Mapbox wordmark size (pt): 85 x 21 on iOS, ~88 wide on Android.
const double kMapLogoWidth = 88;
const double kMapLogoHeight = 21;

/// Attribution (i) button width (pt, 24 native + slack).
const double kMapAttributionWidth = 28;

/// Height (pt) of the scale bar ornament (iOS 16, Android a bit more).
const double kMapScaleBarHeight = 16;

/// Slack (pt) for the scale bar's last label, which hangs half a label width
/// past the end of the bar.
const double kMapScaleBarLabelSlack = 24;

/// Gap (pt) between neighbours in the bottom ornament strip.
const double kMapOrnamentGap = 12;

/// Left margin of the scale bar: starts right of the Mapbox wordmark.
const double kMapScaleBarMarginLeft =
    kMapOrnamentMargin + kMapLogoWidth + kMapOrnamentGap;

/// Bottom margin of the scale bar: vertically centred on the wordmark.
const double kMapScaleBarMarginBottom =
    kMapOrnamentMargin + (kMapLogoHeight - kMapScaleBarHeight) / 2;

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

/// Bottom ornament strip, left to right: Mapbox wordmark, scale bar, (i).
///
/// The scale bar is anchored BOTTOM_LEFT, right of the wordmark. It must not
/// be BOTTOM_RIGHT: mapbox_maps_flutter maps that to the iOS SDK's
/// .bottomTrailing, but the SDK only right-aligns the bars for .bottomRight
/// (MapboxScaleBarOrnamentView.isOnRight), so the bars were drawn from the
/// left of a half-screen-wide container pinned to the right edge and ran off
/// screen. Left-anchored bars grow rightwards, which is what iOS lays out
/// correctly. Android draws edge-to-edge, so the bottom inset is added there;
/// iOS already lays ornaments out inside the safe area.
ScaleBarSettings mapScaleBarSettings(
  EdgeInsets padding, {
  required bool android,
  bool? isMetric,
}) => ScaleBarSettings(
  enabled: true,
  position: OrnamentPosition.BOTTOM_LEFT,
  marginLeft: kMapScaleBarMarginLeft,
  marginBottom: (android ? padding.bottom : 0) + kMapScaleBarMarginBottom,
  marginRight: 0,
  marginTop: 0,
  isMetricUnits: isMetric,
);

/// Mapbox wordmark, bottom-left.
LogoSettings mapLogoSettings(EdgeInsets padding, {required bool android}) =>
    LogoSettings(
      position: OrnamentPosition.BOTTOM_LEFT,
      marginLeft: kMapOrnamentMargin,
      marginBottom: (android ? padding.bottom : 0) + kMapOrnamentMargin,
      marginRight: 0,
      marginTop: 0,
    );

/// Attribution (i) button, bottom-right. (Android's default puts it next to
/// the logo, where the scale bar now lives.)
AttributionSettings mapAttributionSettings(
  EdgeInsets padding, {
  required bool android,
}) => AttributionSettings(
  position: OrnamentPosition.BOTTOM_RIGHT,
  marginRight: kMapOrnamentMargin,
  marginBottom: (android ? padding.bottom : 0) + kMapOrnamentMargin,
  marginLeft: 0,
  marginTop: 0,
);

/// Right edge (pt) of the scale bar's widest possible extent (bar up to half
/// the screen, plus the last label) on a map [screenWidth] pt wide.
double mapScaleBarMaxRight(double screenWidth) =>
    kMapScaleBarMarginLeft + screenWidth / 2 + kMapScaleBarLabelSlack;

/// Left edge (pt) of the attribution (i) button on a [screenWidth] pt screen.
double mapAttributionLeft(double screenWidth) =>
    screenWidth - kMapOrnamentMargin - kMapAttributionWidth;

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
