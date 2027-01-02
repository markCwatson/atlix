import 'package:atlix/widgets/map_menu_layers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    '3D controller shows 2D exit button only in 3D, exits on one tap, and stays above bottom cards',
    (tester) async {
      var is3D = false;
      late StateSetter setOuterState;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                setOuterState = setState;
                return MapMenuLayerStack(
                  menuOpen: false,
                  children: [
                    // Simulated bottom card (e.g. thermals panel).
                    const Positioned(
                      left: 12,
                      right: 12,
                      bottom: 84,
                      child: MapMenuCard(
                        child: SizedBox(
                          key: Key('sample-bottom-card'),
                          height: 160,
                        ),
                      ),
                    ),
                    if (is3D)
                      Positioned(
                        right: 12,
                        bottom: 84,
                        child: MapMenuCard(
                          isTerrainController: true,
                          child: Container(
                            key: const Key('terrain-exaggeration-control'),
                            padding: const EdgeInsets.symmetric(
                              vertical: 6,
                              horizontal: 4,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                InkWell(
                                  key: const Key('terrain-exit-3d-button'),
                                  onTap: () => setState(() => is3D = false),
                                  child: const SizedBox(
                                    width: 36,
                                    height: 28,
                                    child: Center(child: Text('2D')),
                                  ),
                                ),
                                const SizedBox(height: 110, width: 36),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      );

      // Hidden in 2D.
      expect(find.byKey(const Key('terrain-exit-3d-button')), findsNothing);

      // Enter 3D -> button appears and sits above the bottom card without overlapping.
      setOuterState(() => is3D = true);
      await tester.pumpAndSettle();
      final exitBtn = find.byKey(const Key('terrain-exit-3d-button'));
      final ctrl = find.byKey(const Key('terrain-exaggeration-control'));
      final card = find.byKey(const Key('sample-bottom-card'));
      expect(exitBtn, findsOneWidget);
      expect(
        tester.getRect(ctrl).bottom,
        lessThanOrEqualTo(tester.getRect(card).top),
      );

      // One tap exits 3D immediately.
      await tester.tap(exitBtn);
      await tester.pumpAndSettle();
      expect(is3D, isFalse);
      expect(find.byKey(const Key('terrain-exit-3d-button')), findsNothing);
    },
  );
}
