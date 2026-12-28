import 'dart:io';

import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/models/activity_profile.dart';
import 'package:atlix/screens/backup_screen.dart';
import 'package:atlix/services/backup/backup_intake.dart';
import 'package:atlix/services/units_service.dart';
import 'package:atlix/widgets/app_restarter.dart';
import 'package:atlix/widgets/on_device_data_notice.dart';
import 'package:atlix/widgets/settings_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  late Directory dir;
  late Box settings;

  const key = OnDeviceDataNotice.acknowledgementKey;
  final card = find.byKey(const Key('on-device-notice-card'));
  final agree = find.byKey(const Key('on-device-notice-agree'));

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('atlix_notice_');
    Hive.init(dir.path);
    settings = await Hive.openBox('settings');
  });

  tearDown(() async {
    BackupIntake.instance.pending.value = null;
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Widget app({Key? appKey}) => MaterialApp(
    key: appKey,
    theme: ThemeData.dark(),
    home: const OnDeviceDataGate(child: Scaffold(body: Text('app home'))),
  );

  Future<void> tapAgree(WidgetTester tester) async {
    await tester.runAsync(() async {
      await tester.tap(agree);
      for (var i = 0; i < 100; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        if (settings.get(key) == true && i >= 5) break;
      }
    });
    await tester.pumpAndSettle();
  }

  testWidgets('shows the notice before the app when the key is unset', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    expect(card, findsOneWidget);
    expect(find.text('Your data stays on this device'), findsOneWidget);
    expect(find.text('app home'), findsNothing);
    expect(settings.containsKey(key), isFalse);
    expect(find.byIcon(Icons.close), findsNothing);
  });

  testWidgets('cannot be dismissed without the agree button', (tester) async {
    await tester.pumpWidget(app());
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);

    await tester.dragFrom(const Offset(1, 300), const Offset(400, 0));
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);

    expect(find.text('app home'), findsNothing);
    expect(settings.containsKey(key), isFalse);

    // Closing the app before agreeing shows the notice again.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app(appKey: UniqueKey()));
    expect(card, findsOneWidget);
  });

  testWidgets('agree saves the key persistently and opens the app', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await tapAgree(tester);

    expect(settings.get(key), isTrue);
    expect(card, findsNothing);
    expect(find.text('app home'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await Hive.close();
      Hive.init(dir.path);
      settings = await Hive.openBox('settings');
    });
    expect(settings.get(key), isTrue);
    await tester.pumpWidget(app(appKey: UniqueKey()));
    expect(card, findsNothing);
    expect(find.text('app home'), findsOneWidget);
  });

  testWidgets('does not show when the key is set', (tester) async {
    await tester.runAsync(() => settings.put(key, true));
    await tester.pumpWidget(app());
    expect(card, findsNothing);
    expect(find.byType(OnDeviceDataNoticeContent), findsNothing);
    expect(find.text('app home'), findsOneWidget);
  });

  testWidgets('fits a small phone and keeps the agree button reachable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app());
    expect(tester.takeException(), isNull);
    expect(agree.hitTestable(), findsOneWidget);
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -2000),
    );
    await tester.pumpAndSettle();
    expect(
      find
          .text(
            'You can read this again anytime under BACKUP & RESTORE in Settings.',
          )
          .hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  for (final initial in <bool?>[true, null]) {
    testWidgets('Settings reopens the same notice without changing the key '
        '(initial: $initial)', (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      if (initial != null) {
        await tester.runAsync(() => settings.put(key, initial));
      }
      final cubit = UnitsCubit(UnitsService(), countryCode: 'CA');
      addTearDown(cubit.close);
      await tester.pumpWidget(
        BlocProvider.value(
          value: cubit,
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: SettingsSheet(
                current: ActivityProfile.all,
                onSelect: (_) {},
              ),
            ),
          ),
        ),
      );

      final entry = find.byKey(const Key('settings-on-device-notice'));
      final review = find.byKey(const Key('on-device-notice-review'));
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();

      Future<void> open() async {
        await tester.tap(entry);
        await tester.pumpAndSettle();
        expect(review, findsOneWidget);
        expect(
          find.descendant(
            of: review,
            matching: find.byType(OnDeviceDataNoticeContent),
          ),
          findsOneWidget,
        );
        expect(agree, findsNothing);
      }

      await open();
      await tester.tap(find.byKey(const Key('on-device-notice-close')));
      await tester.pumpAndSettle();
      expect(review, findsNothing);
      expect(find.byType(SettingsSheet), findsOneWidget);

      await open();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(review, findsNothing);

      await open();
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      expect(review, findsNothing);

      expect(settings.get(key), initial);
      expect(settings.containsKey(key), initial != null);
    });
  }

  testWidgets('an incoming backup waits until the notice is acknowledged', (
    tester,
  ) async {
    BackupIntake.instance.pending.value = BackupIncomingFile(
      File('${dir.path}/missing.atlix'),
    );
    await tester.pumpWidget(
      AppRestarter(
        waitForDataNotice: true,
        builder: (navigatorKey) => MaterialApp(
          navigatorKey: navigatorKey,
          home: const OnDeviceDataGate(child: Scaffold(body: Text('app home'))),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    expect(find.byType(BackupImportScreen), findsNothing);
    expect(BackupIntake.instance.pending.value, isNotNull);

    await tapAgree(tester);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(find.byType(BackupImportScreen), findsOneWidget);
    expect(BackupIntake.instance.pending.value, isNull);
  });
}
