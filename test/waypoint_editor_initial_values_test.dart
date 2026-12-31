import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/models/waypoint_folder.dart';
import 'package:atlix/screens/map/waypoint_editor_sheet.dart';

/// Regression: WaypointEditorSheet.show passes folder, tag, good-wind summary,
/// walk-in route and parking spot values into the editor and preserves them on
/// save; good winds are edited on the map via the Hunting Spot section button.
void main() {
  testWidgets('show passes good winds, walk-in, parking, folder and tags into the editor', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    WaypointEditResult? result;
    final folder = WaypointFolder(
      id: 'f1',
      name: 'North Woodlot',
      createdAt: DateTime(2026, 1, 1),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await WaypointEditorSheet.show(
                    context,
                    title: 'Edit Waypoint',
                    initialName: 'Oak Ridge Stand',
                    initialTypeId: 'tree_stand',
                    recentTypeIds: const ['tree_stand'],
                    folders: [folder],
                    initialFolderId: 'f1',
                    initialTags: const ['rut'],
                    initialGoodWinds: const ['NW', 'W', 'N'],
                    initialWalkInRouteName: 'North Creek Walk-In',
                    initialParkingName: 'Gate Pullout',
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // Hunting Spot section replaces the inline GoodWindPicker.
    expect(find.byKey(const ValueKey('editor-hunting-spot-section')), findsOneWidget);
    expect(find.byKey(const ValueKey('editor-set-good-winds-map')), findsOneWidget);
    expect(find.byKey(const ValueKey('editor-set-walk-in')), findsOneWidget);
    expect(find.byKey(const ValueKey('editor-set-parking')), findsOneWidget);
    expect(find.text('N, W, NW'), findsOneWidget);
    expect(find.text('North Creek Walk-In'), findsOneWidget);
    expect(find.text('Gate Pullout'), findsOneWidget);

    final folderChip = find.byKey(const ValueKey('waypoint-folder-f1'));
    await tester.scrollUntilVisible(
      folderChip,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(folderChip, findsOneWidget);
    expect(tester.widget<ChoiceChip>(folderChip).selected, isTrue);
    expect(find.byKey(const ValueKey('waypoint-tag-chip-rut')), findsOneWidget);

    await tester.tap(find.text('Save').first);
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.action, WaypointEditorAction.save);
    expect(result!.goodWinds.toSet(), {'NW', 'W', 'N'});
    expect(result!.folderId, 'f1');
    expect(result!.tags, contains('rut'));
  });

  testWidgets('tapping Set on map / Walk-in / Parking returns the matching action', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    for (final (key, expected) in const [
      (ValueKey('editor-set-good-winds-map'), WaypointEditorAction.pickGoodWindsOnMap),
      (ValueKey('editor-set-walk-in'), WaypointEditorAction.setWalkInRoute),
      (ValueKey('editor-set-parking'), WaypointEditorAction.setParkingSpot),
    ]) {
      WaypointEditResult? result;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    result = await WaypointEditorSheet.show(
                      context,
                      title: 'Edit Waypoint',
                      initialName: 'Oak Ridge Stand',
                      initialTypeId: 'tree_stand',
                      recentTypeIds: const ['tree_stand'],
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(key));
      await tester.pumpAndSettle();
      expect(result, isNotNull);
      expect(result!.action, expected);
    }
  });
}
