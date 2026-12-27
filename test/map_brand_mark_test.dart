import 'package:atlix/widgets/map_brand_mark.dart';
import 'package:atlix/widgets/map_hud_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _screen = Size(390, 844);
const _safeBottom = 34.0;

/// Lays out the brand mark the way MapScreen does: lower right, in the bottom
/// ornament strip, above the bottom safe area.
Future<void> _pumpMark(
  WidgetTester tester, {
  required Color background,
  double safeBottom = _safeBottom,
}) async {
  tester.view.physicalSize = _screen * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final padding = EdgeInsets.only(bottom: safeBottom);
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: _screen, padding: padding),
        child: Scaffold(
          backgroundColor: background,
          body: Stack(
            children: [
              Positioned(
                right: kMapBrandMarkRightMargin,
                bottom: mapBrandMarkBottom(padding),
                child: const MapBrandMark(),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the Atlix Outdoors text and the tiny app logo', (
    tester,
  ) async {
    await _pumpMark(tester, background: Colors.black);
    expect(find.text('Atlix Outdoors'), findsWidgets);
    final logo = tester.widget<Image>(
      find.descendant(
        of: find.byKey(kMapBrandMarkKey),
        matching: find.byType(Image),
      ),
    );
    expect((logo.image as AssetImage).assetName, kMapBrandLogoAsset);
    expect(logo.width, MapBrandMark.logoSize);
  });

  testWidgets('is semi-transparent', (tester) async {
    await _pumpMark(tester, background: Colors.black);
    final opacities = tester
        .widgetList<Opacity>(
          find.descendant(
            of: find.byKey(kMapBrandMarkKey),
            matching: find.byType(Opacity),
          ),
        )
        .map((o) => o.opacity);
    expect(opacities, contains(MapBrandMark.opacity));
    expect(MapBrandMark.opacity, lessThan(1.0));
  });

  testWidgets('ignores pointers so map gestures pass through', (tester) async {
    await _pumpMark(tester, background: Colors.black);
    final mark = tester.widget<IgnorePointer>(find.byKey(kMapBrandMarkKey));
    expect(mark.ignoring, isTrue);
  });

  testWidgets(
    'sits in the lower right, inside the ornament strip above the safe area, '
    'and below the right-hand button column',
    (tester) async {
      await _pumpMark(tester, background: Colors.black);
      final rect = tester.getRect(find.byKey(kMapBrandMarkKey));
      // Lower right corner.
      expect(
        rect.right,
        closeTo(_screen.width - kMapBrandMarkRightMargin, 0.01),
      );
      expect(rect.center.dx, greaterThan(_screen.width / 2));
      // Above the bottom safe area (home indicator).
      final safeBottomEdge = _screen.height - _safeBottom;
      expect(rect.bottom, lessThanOrEqualTo(safeBottomEdge - kMapOrnamentMargin));
      // Inside the ornament strip, so below both side button columns.
      final stripTop = safeBottomEdge - kMapBottomStripHeight;
      expect(rect.top, greaterThanOrEqualTo(stripTop - 0.01));
      expect(rect.bottom, lessThanOrEqualTo(safeBottomEdge + 0.01));
      final buttonsBottom = safeBottomEdge - sideButtonsBottom(EdgeInsets.zero);
      expect(rect.top, greaterThan(buttonsBottom));
      // Clear of the Mapbox wordmark and (i) on the lower left.
      const attributionRight =
          kMapAttributionMarginLeft + kMapAttributionWidth;
      expect(rect.left, greaterThan(attributionRight));
    },
  );

  testWidgets('respects a zero bottom safe area', (tester) async {
    await _pumpMark(tester, background: Colors.black, safeBottom: 0);
    final rect = tester.getRect(find.byKey(kMapBrandMarkKey));
    expect(rect.bottom, lessThanOrEqualTo(_screen.height - kMapOrnamentMargin));
    expect(
      rect.top,
      greaterThanOrEqualTo(_screen.height - kMapBottomStripHeight - 0.01),
    );
  });

  for (final style in {
    'light': const Color(0xFFF2EFE9),
    'dark': const Color(0xFF1B1F24),
    'satellite': const Color(0xFF5E6B3A),
  }.entries) {
    testWidgets('text has a dark halo so it stays legible on ${style.key}', (
      tester,
    ) async {
      await _pumpMark(tester, background: style.value);
      final texts = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byKey(kMapBrandMarkKey),
              matching: find.text('Atlix Outdoors'),
            ),
          )
          .toList();
      expect(texts.length, 2);
      final halo = texts.where((t) => t.style?.shadows?.isNotEmpty ?? false);
      expect(halo, isNotEmpty, reason: 'a dark halo sits behind the text');
      final visible = texts.where((t) => t.style?.color == Colors.white);
      expect(visible, isNotEmpty, reason: 'light text reads on dark imagery');
    });
  }
}
