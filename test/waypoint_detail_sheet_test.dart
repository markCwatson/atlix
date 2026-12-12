import 'package:atlix/models/poi.dart';
import 'package:atlix/screens/map/waypoint_detail_sheet.dart';
import 'package:atlix/widgets/backcountry/pin_backcountry_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Classified animal waypoint with photo + AI notes, like the iPhone report.
  final poi = Poi(
    id: 'wp1',
    typeId: 'deer',
    name: 'White-tailed Deer',
    latitude: 49.97012,
    longitude: -123.11845,
    timestamp: DateTime(2026, 12, 11, 19, 4),
    note:
        'AI ID: White-tailed Deer (94% confidence). Runner-ups: Mule Deer '
        '(4%), Elk (1%). Buck bedded on the north slope above the creek, '
        'tracks heading toward the old cut block.',
    photoPath: '/nonexistent/atlix/test/deer.jpg',
  );

  final calls = <String>[];

  void setPhone(WidgetTester tester, {required Size logical}) {
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = logical * 3;
    // Notch/status bar and home indicator insets (iPhone-style).
    tester.view.padding = const FakeViewPadding(top: 47 * 3, bottom: 34 * 3);
    addTearDown(tester.view.reset);
  }

  Widget sheet(BuildContext ctx) => WaypointDetailSheet(
    poi: poi,
    timestampLabel: 'Yesterday 19:04',
    backcountrySection: PinBackcountrySection(
      latitude: poi.latitude,
      longitude: poi.longitude,
      activeKind: null,
      onSetTarget: (_) => calls.add('target'),
      onShareTripPlan: () => calls.add('tripPlan'),
    ),
    onPhotoTap: () => calls.add('photo'),
    onEdit: () => calls.add('edit'),
    onMove: () => calls.add('move'),
    onEditNotes: () => calls.add('notes'),
    onChangePhoto: () => calls.add('changePhoto'),
    onDirections: () => calls.add('directions'),
    onShare: (_) => calls.add('share'),
    onDelete: () => calls.add('delete'),
  );

  Future<void> open(WidgetTester tester) async {
    calls.clear();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () =>
                    showWaypointDetailSheet<void>(context, builder: sheet),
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

  final sheetFinder = find.byKey(const ValueKey('waypoint-detail-sheet'));
  final bodyScrollable = find.descendant(
    of: find.byKey(const ValueKey('waypoint-sheet-body')),
    matching: find.byType(Scrollable),
  );

  for (final (name, size) in [
    ('iPhone 15 Pro', const Size(393, 852)),
    ('iPhone SE', const Size(375, 667)),
  ]) {
    testWidgets('sheet is capped below the status bar on $name', (
      tester,
    ) async {
      setPhone(tester, logical: size);
      await open(tester);

      expect(tester.takeException(), isNull); // no RenderFlex overflow
      expect(sheetFinder, findsOneWidget);
      final rect = tester.getRect(sheetFinder);
      expect(rect.height, lessThan(size.height));
      expect(
        rect.height,
        lessThanOrEqualTo(size.height * kWaypointSheetMaxHeightFraction + 0.5),
      );
      // Never under the status bar / notch: dimmed map scrim stays visible.
      expect(rect.top, greaterThanOrEqualTo(47));
      expect(rect.top, greaterThan(size.height * 0.1));

      // Header pieces are present and pinned.
      expect(find.text('White-tailed Deer'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('waypoint-sheet-handle')),
        findsOneWidget,
      );
      expect(find.byTooltip('Close'), findsOneWidget);
      final closeSize = tester.getSize(
        find.byKey(const ValueKey('waypoint-sheet-close')),
      );
      expect(closeSize.width, greaterThanOrEqualTo(48));
      expect(closeSize.height, greaterThanOrEqualTo(48));
    });
  }

  testWidgets('close button dismisses the sheet', (tester) async {
    setPhone(tester, logical: const Size(393, 852));
    await open(tester);
    expect(sheetFinder, findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('waypoint-sheet-close')));
    await tester.pumpAndSettle();

    expect(sheetFinder, findsNothing);
    expect(find.text('open'), findsOneWidget);
    expect(calls, isEmpty);
  });

  testWidgets('tapping the map scrim above the sheet dismisses it', (
    tester,
  ) async {
    setPhone(tester, logical: const Size(393, 852));
    await open(tester);
    await tester.tapAt(const Offset(200, 70));
    await tester.pumpAndSettle();
    expect(sheetFinder, findsNothing);
  });

  testWidgets('bottom actions are reachable by scrolling; header stays put', (
    tester,
  ) async {
    setPhone(tester, logical: const Size(375, 667));
    await open(tester);
    final titleTop = tester.getTopLeft(find.text('White-tailed Deer')).dy;

    await tester.scrollUntilVisible(
      find.text('Get Directions'),
      150,
      scrollable: bodyScrollable,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Get Directions'));
    await tester.pump();
    expect(calls, contains('directions'));

    await tester.scrollUntilVisible(
      find.text('Delete Pin'),
      150,
      scrollable: bodyScrollable,
    );
    await tester.pumpAndSettle();
    final sheetRect = tester.getRect(sheetFinder);
    final deleteRect = tester.getRect(find.text('Delete Pin'));
    expect(deleteRect.bottom, lessThanOrEqualTo(sheetRect.bottom));
    await tester.tap(find.text('Delete Pin'));
    await tester.pump();
    expect(calls, contains('delete'));

    // Header (title + close) did not scroll away.
    expect(tester.getTopLeft(find.text('White-tailed Deer')).dy, titleTop);
    expect(find.byTooltip('Close').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
