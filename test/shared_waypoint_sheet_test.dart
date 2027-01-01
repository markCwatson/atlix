import 'package:atlix/screens/map/shared_waypoint_sheet.dart';
import 'package:atlix/services/waypoint_share_codec.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const waypoint = SharedWaypoint(
    latitude: 44.6488,
    longitude: -63.5752,
    typeId: 'tree_stand',
    name: 'North Stand',
    note: 'By the creek',
  );

  Future<SharedWaypointAction?> open(
    WidgetTester tester, {
    bool alreadySaved = false,
  }) async {
    SharedWaypointAction? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await SharedWaypointSheet.show(
                  context,
                  waypoint,
                  alreadySaved: alreadySaved,
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('shows the shared waypoint details', (tester) async {
    await open(tester);
    expect(find.text('SHARED WAYPOINT'), findsOneWidget);
    expect(find.text('North Stand'), findsOneWidget);
    expect(find.text('Tree Stand'), findsOneWidget);
    expect(find.text('By the creek'), findsOneWidget);
    expect(find.text('44.64880, -63.57520'), findsOneWidget);
    expect(find.text('Save Waypoint'), findsOneWidget);
  });

  testWidgets('Save returns save, Dismiss returns dismiss', (tester) async {
    SharedWaypointAction? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  result = await SharedWaypointSheet.show(context, waypoint),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sharedWaypointSave')));
    await tester.pumpAndSettle();
    expect(result, SharedWaypointAction.save);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sharedWaypointDismiss')));
    await tester.pumpAndSettle();
    expect(result, SharedWaypointAction.dismiss);
  });

  testWidgets('already-saved waypoints cannot be saved twice', (tester) async {
    await open(tester, alreadySaved: true);
    expect(find.text('Already in Your Waypoints'), findsOneWidget);
    final button = tester.widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text('Already in Your Waypoints'),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      ),
    );
    expect(button.onPressed, isNull);
  });
}
