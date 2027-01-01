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

/// Padding of the map area itself, for anything anchored to the map's
/// bottom edge (brand mark, side button columns, Android ornaments).
///
/// The banner ad sits below the map in the body Column, inside a SafeArea
/// that already keeps it above the bottom system inset (home indicator /
/// navigation bar). While the banner is shown the map's bottom edge is
/// therefore above that inset, and the screen's bottom padding must not be
/// added again: doing so lifted the Atlix brand mark and both side button
/// columns above the Mapbox wordmark, which iOS places from the map view's
/// own (now inset-free) bottom edge. Without the banner the map reaches the
/// screen bottom and the padding is returned unchanged.
EdgeInsets mapAreaPadding(EdgeInsets padding, {required bool bannerVisible}) =>
    bannerVisible ? padding.copyWith(bottom: 0) : padding;

/// Bottom of BOTH side button columns (left and right) so they sit at the
/// same elevation, clear of the bottom ornament strip.
double sideButtonsBottom(EdgeInsets padding) =>
    padding.bottom + kMapBottomStripHeight + kSideButtonsStripGap;

/// Kept for callers of the right-hand column; same as [sideButtonsBottom].
double rightButtonsBottom(EdgeInsets padding) => sideButtonsBottom(padding);

/// Bottom of the left-hand button column; same as the right-hand one.
double leftButtonsBottom(EdgeInsets padding) => sideButtonsBottom(padding);

/// Bottom of a full-width map card: 10 pt above the collapsed Tools and
/// Map Controls buttons (both 44 pt tall), so the buttons stay reachable.
double bottomCardAboveButtons(EdgeInsets padding) =>
    sideButtonsBottom(padding) + 44 + 10;

/// Top of the top-left HUD band (compass) for the safe-area [padding].
double profilePillTop(EdgeInsets padding) => padding.top + kProfilePillTopGap;

/// Gap (pt) below the top HUD row (top-left compass and top-right weather pill)
/// before full-width top banners (guided directions, shot pick banner, etc.).
const double kTopBannerGap = 8;

/// Top offset for full-width top-of-map banners/cards so they sit cleanly
/// below the top-left compass and top-right weather pill without overlapping.
double topBannerTop(EdgeInsets padding) =>
    padding.top + kMapCompassMargin + kMapCompassSize + kTopBannerGap;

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

/// Compass pinned top-left and always shown (also when facing north), in
/// the spot previously occupied by the selected-rifle pill.
CompassSettings mapCompassSettings(
  EdgeInsets padding, {
  required bool android,
}) => CompassSettings(
  enabled: true,
  visibility: true,
  fadeWhenFacingNorth: false,
  position: OrnamentPosition.TOP_LEFT,
  marginTop: (android ? padding.top : 0) + kMapCompassMargin,
  marginLeft: kMapCompassMargin,
);
