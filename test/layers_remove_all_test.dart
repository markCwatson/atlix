import 'package:atlix/widgets/toolbar_sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

LayersMenuSheet _sheet({
  Set<String> on = const {},
  bool hunting = true,
  VoidCallback? onRemoveAll,
}) => LayersMenuSheet(
  isPro: true,
  showHuntingLayers: hunting,
  landOverlayEnabled: on.contains('land'),
  setbackOverlayEnabled: on.contains('setbacks'),
  parcelOverlayEnabled: on.contains('property'),
  huntingUnitOverlayEnabled: on.contains('units'),
  trailsEnabled: on.contains('trails'),
  campsitesEnabled: on.contains('campsites'),
  contoursEnabled: on.contains('contours'),
  reliefEnabled: on.contains('relief'),
  slopeEnabled: on.contains('slope'),
  naipImageryEnabled: on.contains('naip'),
  radarEnabled: on.contains('radar'),
  onLandOverlay: () {},
  onSetbacks: () {},
  onPropertyLines: () {},
  onHuntingUnits: () {},
  onTrails: () {},
  onCampsites: () {},
  onContours: () {},
  onRelief: () {},
  onSlope: () {},
  onNaipImagery: () {},
  onRadar: () {},
  onUpgrade: () {},
  onRemoveAll: onRemoveAll,
);

const _all = ['land', 'setbacks', 'property', 'units', 'trails', 'campsites', 'contours', 'relief', 'slope', 'naip', 'radar'];
const _button = Key('layers-remove-all');

Future<void> _open(WidgetTester tester, Widget sheet, {Size? size}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size ?? const Size(390, 844);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () =>
                  showToolbarSheet<void>(context, builder: (_) => sheet),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  test('activeCount counts every overlay', () {
    expect(_sheet().activeCount, 0);
    for (final o in _all) {
      expect(_sheet(on: {o}).activeCount, 1, reason: o);
    }
    expect(_sheet(on: _all.toSet()).activeCount, 11);
    expect(_sheet(on: {'units'}, hunting: false).activeCount, 1);
  });

  testWidgets('sits above every overlay and removes them in one tap', (
    tester,
  ) async {
    var removed = 0;
    await _open(
      tester,
      _sheet(on: {'property', 'setbacks'}, onRemoveAll: () => removed++),
    );
    expect(find.text('Remove all overlays (2)'), findsOneWidget);
    final button = tester.getRect(find.byKey(_button));
    for (final option in find.byType(ToolbarSheetOption).evaluate()) {
      final rect = tester.getRect(find.byWidget(option.widget));
      expect(button.bottom, lessThanOrEqualTo(rect.top));
    }
    await tester.tap(find.byKey(_button));
    expect(removed, 1);
  });

  testWidgets('is disabled when no overlay is on', (tester) async {
    var removed = 0;
    await _open(tester, _sheet(onRemoveAll: () => removed++));
    expect(find.text('Remove all overlays'), findsOneWidget);
    expect(
      tester.widget<ButtonStyleButton>(find.byKey(_button)).enabled,
      false,
    );
    await tester.tap(find.byKey(_button));
    expect(removed, 0);
  });

  testWidgets('stays pinned at the top on a short screen', (tester) async {
    await _open(
      tester,
      _sheet(on: {'land'}, onRemoveAll: () {}),
      size: const Size(375, 480),
    );
    final before = tester.getRect(find.byKey(_button));
    await tester.ensureVisible(
      find.byKey(const Key('layers-option-campsites')),
    );
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(_button)), before);
    expect(find.byKey(_button).hitTestable(), findsOneWidget);
  });
}
