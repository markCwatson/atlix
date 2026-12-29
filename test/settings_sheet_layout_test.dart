import 'dart:io';

import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/models/activity_profile.dart';
import 'package:atlix/services/low_power_prefs.dart';
import 'package:atlix/services/units_service.dart';
import 'package:atlix/widgets/settings_sheet.dart';
import 'package:atlix/widgets/toolbar_sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('atlix_settings_layout_');
    Hive.init(dir.path);
  });
  tearDown(() async {
    await LowPowerPrefs.instance.setEnabled(false);
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<void> open(
    WidgetTester tester,
    Size size, {
    required double top,
    required double bottom,
  }) async {
    const dpr = 3.0;
    tester.view.devicePixelRatio = dpr;
    tester.view.physicalSize = size * dpr;
    final pad = FakeViewPadding(top: top * dpr, bottom: bottom * dpr);
    tester.view.padding = pad;
    tester.view.viewPadding = pad;
    addTearDown(tester.view.reset);
    final units = UnitsCubit(UnitsService(), countryCode: 'US');
    addTearDown(units.close);
    await tester.pumpWidget(
      BlocProvider.value(
        value: units,
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showToolbarSheet<void>(
                    context,
                    builder: (_) => SettingsSheet(
                      current: ActivityProfile.all,
                      onSelect: (_) {},
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  const phones = <String, (Size, double, double)>{
    'iPhone SE': (Size(375, 667), 20, 0),
    'small Android': (Size(320, 568), 24, 48),
    'iPhone Pro Max': (Size(440, 956), 62, 34),
    'landscape': (Size(956, 440), 0, 21),
  };

  for (final MapEntry(key: name, value: (size, top, bottom))
      in phones.entries) {
    for (final lowPower in [false, true]) {
      testWidgets('Settings fits inside the safe area on $name'
          '${lowPower ? ' with Low Power on' : ''}', (tester) async {
        await LowPowerPrefs.instance.setEnabled(lowPower);
        await open(tester, size, top: top, bottom: bottom);
        expect(tester.takeException(), isNull);

        final sheet = tester.getRect(find.byType(SettingsSheet));
        expect(sheet.top, greaterThanOrEqualTo(top + kToolbarSheetTopGap));
        expect(sheet.bottom, lessThanOrEqualTo(size.height));

        final close = find.byKey(const Key('toolbar-sheet-close'));
        final closeRect = tester.getRect(close);
        expect(closeRect.top, greaterThanOrEqualTo(top));
        expect(closeRect.right, lessThanOrEqualTo(size.width));
        expect(close.hitTestable(), findsOneWidget);
        expect(
          tester.getRect(find.text('Settings')).top,
          greaterThanOrEqualTo(top),
        );

        final scrollable = find
            .descendant(
              of: find.byType(SettingsSheet),
              matching: find.byType(Scrollable),
            )
            .first;
        final viewport = tester.getRect(scrollable);
        expect(viewport.top, greaterThanOrEqualTo(closeRect.bottom));
        expect(viewport.bottom, lessThanOrEqualTo(size.height - bottom));

        final position = tester.state<ScrollableState>(scrollable).position;
        expect(position.maxScrollExtent, greaterThan(0));
        position.jumpTo(position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(tester.getRect(close), closeRect);
        expect(
          find.byType(DataSourcesSettingsSection).hitTestable(),
          findsOneWidget,
        );

        await tester.tap(close);
        await tester.pumpAndSettle();
        expect(find.byType(SettingsSheet), findsNothing);
      });
    }
  }
}
