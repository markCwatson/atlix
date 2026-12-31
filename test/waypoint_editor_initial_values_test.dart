import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/models/waypoint_folder.dart';
import 'package:atlix/screens/map/waypoint_editor_sheet.dart';

/// Regression: WaypointEditorSheet.show accepted folder, tag and good-wind
/// values but did not pass them to the sheet, so editing a waypoint showed
/// them empty and saving could wipe them.
void main() {
  testWidgets('show passes good winds, folder and tags into the editor', (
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

    for (final dir in ['NW', 'W', 'N']) {
      final slice = tester.widget<Semantics>(
        find.byKey(ValueKey('good-wind-$dir')),
      );
      expect(
        slice.properties.selected,
        isTrue,
        reason: '$dir should be preselected',
      );
    }
    final east = tester.widget<Semantics>(
      find.byKey(const ValueKey('good-wind-E')),
    );
    expect(east.properties.selected, isFalse);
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
    expect(result!.goodWinds.toSet(), {'NW', 'W', 'N'});
    expect(result!.folderId, 'f1');
    expect(result!.tags, contains('rut'));
  });
}
