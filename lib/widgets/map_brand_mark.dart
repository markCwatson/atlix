import 'package:flutter/material.dart';

import 'map_hud_layout.dart';

/// Asset path of the small Atlix app logo shown in [MapBrandMark].
/// A 96 px copy of the launcher icon (icons/AtlixAppIcons/appstore.png).
const String kMapBrandLogoAsset = 'assets/brand/atlix_logo.png';

/// Key of the brand mark, for tests.
const Key kMapBrandMarkKey = Key('map-brand-mark');

/// Small, semi-transparent "Atlix Outdoors" brand mark with a tiny app logo,
/// drawn in the lower right of the main map, opposite the Mapbox wordmark and
/// attribution (i) in the lower left.
///
/// It sits in the bottom ornament strip, below both side button columns (which
/// start [kSideButtonsStripGap] above the strip), so it never covers the
/// right-hand Map Controls button or its expanded menu. It ignores pointers,
/// so map gestures pass straight through, and it never touches the Mapbox
/// ornaments on the left.
///
/// Legibility: the mark is drawn twice, a soft dark halo behind and a light
/// foreground on top, so it reads on light, dark and satellite styles while
/// staying subtle.
class MapBrandMark extends StatelessWidget {
  const MapBrandMark({super.key});

  /// Logo edge length (pt), sized to fit the 21 pt ornament strip.
  static const double logoSize = 16;

  static const double fontSize = 11;

  /// Opacity of the visible mark.
  static const double opacity = 0.72;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      key: kMapBrandMarkKey,
      child: Semantics(
        label: 'Atlix Outdoors',
        excludeSemantics: true,
        child: Stack(
          children: [
            _row(halo: true),
            _row(halo: false),
          ],
        ),
      ),
    );
  }

  Widget _row({required bool halo}) {
    final shadows = halo
        ? const [
            Shadow(color: Color(0xB3000000), blurRadius: 3),
            Shadow(color: Color(0x80000000), blurRadius: 1, offset: Offset(0, 0.5)),
          ]
        : null;
    return Opacity(
      opacity: halo ? 1.0 : opacity,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (halo)
            const SizedBox(width: logoSize, height: logoSize)
          else
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Image.asset(
                kMapBrandLogoAsset,
                width: logoSize,
                height: logoSize,
                filterQuality: FilterQuality.medium,
                excludeFromSemantics: true,
              ),
            ),
          const SizedBox(width: 4),
          Text(
            'Atlix Outdoors',
            style: TextStyle(
              color: halo ? Colors.transparent : Colors.white,
              fontSize: fontSize,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
              height: 1.0,
              shadows: shadows,
              decoration: TextDecoration.none,
            ),
          ),
        ],
      ),
    );
  }
}

/// Bottom offset (pt) of [MapBrandMark] for the safe-area [padding]: vertically
/// centred on the Mapbox wordmark in the bottom ornament strip.
double mapBrandMarkBottom(EdgeInsets padding) =>
    padding.bottom +
    kMapOrnamentMargin +
    (kMapLogoHeight - MapBrandMark.logoSize) / 2;

/// Right margin (pt) of [MapBrandMark], matching the ornament margin.
const double kMapBrandMarkRightMargin = 12;
