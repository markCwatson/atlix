import 'package:atlix/screens/offline_regions_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Force Offline switch is shown by default in debug builds', (
    tester,
  ) async {
    expect(kDebugMode, isTrue, reason: 'widget tests run in debug mode');
    await tester.pumpWidget(const MaterialApp(home: OfflineRegionsScreen()));
    await tester.pump();

    expect(find.text('Force Offline'), findsOneWidget);
    expect(find.byType(Switch), findsOneWidget);
  });

  testWidgets('Force Offline switch is hidden in the release layout', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: OfflineRegionsScreen(showForceOffline: false)),
    );
    await tester.pump();

    expect(find.text('Force Offline'), findsNothing);
    expect(find.text('Offline Mode Active'), findsNothing);
    expect(find.byType(Switch), findsNothing);
    // The rest of the screen is unaffected.
    expect(find.text('Download Map Area'), findsOneWidget);
    expect(find.text('Downloaded Regions'), findsOneWidget);
  });
}
