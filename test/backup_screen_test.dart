import 'package:atlix/services/backup/backup_intake.dart';
import 'dart:io';

import 'package:atlix/screens/backup_screen.dart';
import 'package:atlix/services/backup/backup_service.dart';
import 'package:atlix/widgets/app_restarter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

int _homeInits = 0;

class _Home extends StatefulWidget {
  const _Home();
  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  @override
  void initState() {
    super.initState();
    _homeInits++;
  }

  @override
  Widget build(BuildContext context) => const Text('home');
}

class _FakeBackupService extends BackupService {
  @override
  Future<BackupEstimate> estimate() async =>
      const BackupEstimate(4000, 30 * 1024 * 1024, 12);
}

void main() {
  test('passphrase strength', () {
    expect(passphraseStrength('short'), PassphraseStrength.tooShort);
    // Minimum length is ${backupMinPassphraseLength}.
    expect(backupMinPassphraseLength, 10);
    expect(passphraseStrength('abcdefgh'), PassphraseStrength.tooShort);
    expect(passphraseStrength('Abcdefg12'), PassphraseStrength.tooShort);
    expect(passphraseStrength('abcdefghij'), PassphraseStrength.weak);
    expect(passphraseStrength('Abcdefgh12'), PassphraseStrength.fair);
    expect(passphraseStrength('abcdefghijklmnop'), PassphraseStrength.strong);
    expect(
      passphraseStrength('moose tracks by the river'),
      PassphraseStrength.strong,
    );
  });

  test('size formatting', () {
    expect(formatBytes(2048), '2 KB');
    expect(formatBytes(25 * 1024 * 1024), '25.0 MB');
  });

  test('backup intake recognises .atlix files and content URIs', () {
    expect(
      BackupIntake.isBackupUri(
        Uri.parse('file:///var/Documents/Inbox/Atlix-backup.atlix'),
      ),
      isTrue,
    );
    expect(
      BackupIntake.isBackupUri(
        Uri.parse('content://com.google.android.gm/attachment/1'),
      ),
      isTrue,
    );
    expect(
      BackupIntake.isBackupUri(Uri.parse('atlix://pin?lat=1&lng=2')),
      isFalse,
    );
    expect(
      BackupIntake.isBackupUri(Uri.parse('https://markcwatson.dev/atlix/pin')),
      isFalse,
    );
    expect(
      BackupIntake.isBackupUri(Uri.parse('file:///tmp/route.gpx')),
      isFalse,
    );
  });

  testWidgets('export passphrase is optional; a set one must match and warns', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: BackupExportScreen(service: _FakeBackupService())),
    );
    await tester.pump();
    expect(find.text('Protect with a passphrase (optional)'), findsOneWidget);
    expect(
      find.textContaining('anyone with Atlix can open it'),
      findsOneWidget,
    );
    expect(find.text('Include photos'), findsOneWidget);
    expect(find.textContaining('Estimated size: 30.0 MB'), findsOneWidget);
    expect(find.textContaining('too big for most email'), findsOneWidget);
    await tester.tap(find.text('Include photos'));
    await tester.pump();
    expect(find.textContaining('too big for most email'), findsNothing);
    FilledButton button() =>
        tester.widget<FilledButton>(find.byKey(const Key('backup-export')));
    expect(button().onPressed, isNotNull);

    await tester.enterText(
      find.byKey(const Key('backup-pass')),
      'moose tracks',
    );
    await tester.pump();
    expect(find.textContaining('can never be opened'), findsOneWidget);
    expect(button().onPressed, isNull);
    await tester.enterText(
      find.byKey(const Key('backup-confirm')),
      'moose track',
    );
    await tester.pump();
    expect(find.text("Passphrases don't match"), findsOneWidget);
    expect(button().onPressed, isNull);

    await tester.enterText(
      find.byKey(const Key('backup-confirm')),
      'moose tracks',
    );
    await tester.pump();
    expect(find.text("Passphrases don't match"), findsNothing);
    expect(button().onPressed, isNotNull);
  });

  test('backup intake drops repeats only within the dedupe window', () async {
    final intake = BackupIntake.instance;
    var now = DateTime(2026, 12, 13, 10);
    intake.clock = () => now;
    final dir = Directory.systemTemp.createTempSync('atlix_intake_');
    addTearDown(() {
      intake.clock = DateTime.now;
      intake.pending.value = null;
      dir.deleteSync(recursive: true);
    });
    final uri = Uri.file('${dir.path}/Atlix-backup.atlix');
    await intake.handle(uri);
    expect(intake.pending.value?.file.path, uri.toFilePath());
    intake.pending.value = null;
    await intake.handle(uri); // duplicate delivery of the same open
    expect(intake.pending.value, isNull);
    now = now.add(BackupIntake.dedupeWindow + const Duration(seconds: 1));
    await intake.handle(uri); // user opens the same attachment again
    expect(intake.pending.value?.file.path, uri.toFilePath());
  });

  testWidgets('restart rebuilds the app and drops pushed routes', (
    tester,
  ) async {
    _homeInits = 0;
    final keys = <GlobalKey<NavigatorState>>[];
    await tester.pumpWidget(
      AppRestarter(
        builder: (navigatorKey) {
          keys.add(navigatorKey);
          return MaterialApp(navigatorKey: navigatorKey, home: const _Home());
        },
      ),
    );
    expect(_homeInits, 1);
    AppRestarter.navigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('import')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('import'), findsOneWidget);

    AppRestarter.restart(tester.element(find.text('import')));
    await tester.pumpAndSettle();

    expect(_homeInits, 2);
    expect(find.text('import'), findsNothing);
    expect(find.text('home'), findsOneWidget);
    expect(keys.toSet().length, greaterThanOrEqualTo(2));
    expect(AppRestarter.navigatorKey, keys.last);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a non-Atlix file opened from Android shows a message', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(BackupIntake.channel, (call) async {
      throw PlatformException(
        code: 'not_atlix',
        message: 'Not an Atlix backup',
      );
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(BackupIntake.channel, null),
    );
    await tester.pumpWidget(
      AppRestarter(
        builder: (navigatorKey) => MaterialApp(
          navigatorKey: navigatorKey,
          home: const Scaffold(body: Text('home')),
        ),
      ),
    );
    await tester.runAsync(
      () => BackupIntake.instance.handle(
        Uri.parse('content://com.google.android.gm/attachment/42'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(BackupIntake.notAtlixMessage), findsOneWidget);
    expect(BackupIntake.instance.pending.value, isNull);
  });
}
