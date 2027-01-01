import 'package:atlix/screens/map/map_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> show(WidgetTester tester, ParcelFeatureInfo info) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ParcelInfoSheet(info: info, onDropWaypoint: () {}),
        ),
      ),
    );
  }

  for (final crown in <bool?>[null, true, false]) {
    testWidgets('PEI sheet asks user to check GeoLinc Plus ($crown)', (
      tester,
    ) async {
      await show(
        tester,
        ParcelFeatureInfo(
          pid: '123456',
          acres: 2.5,
          region: 'ca-pe',
          isCrownLand: crown,
        ),
      );
      expect(find.text('Ownership'), findsOneWidget);
      expect(find.text('check GeoLinc Plus'), findsOneWidget);
      expect(find.text('123456'), findsOneWidget);
      expect(find.text('Land Status'), findsNothing);
      expect(find.textContaining('Private Property'), findsNothing);
      expect(find.textContaining('Crown Land'), findsNothing);
      expect(find.textContaining('Crown / Public Land'), findsNothing);
    });
  }

  testWidgets('NS sheet keeps its Crown and private status', (tester) async {
    await show(
      tester,
      const ParcelFeatureInfo(
        pid: '00123456',
        region: 'ca-ns',
        isCrownLand: true,
        crownLandName: 'Nova Scotia',
      ),
    );
    expect(find.text('Land Status'), findsOneWidget);
    expect(find.text('Crown Land (Nova Scotia)'), findsOneWidget);
    expect(find.text('Ownership'), findsNothing);

    await show(
      tester,
      const ParcelFeatureInfo(
        pid: '00123457',
        region: 'ca-ns',
        isCrownLand: false,
      ),
    );
    expect(find.text('Private Property (not Crown land)'), findsOneWidget);
  });

  testWidgets('other regions do not get the PEI ownership row', (tester) async {
    await show(
      tester,
      const ParcelFeatureInfo(pid: '123', region: 'ca-nb'),
    );
    expect(find.text('Ownership'), findsNothing);
    expect(find.text('check GeoLinc Plus'), findsNothing);
  });
}
