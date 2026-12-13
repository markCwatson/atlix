import 'package:atlix/screens/backup_screen.dart';
import 'package:atlix/services/backup/backup_intake.dart';
import 'package:atlix/services/backup/backup_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeBackupService extends BackupService {
  @override
  Future<BackupEstimate> estimate() async =>
      const BackupEstimate(4000, 30 * 1024 * 1024, 12);
}

void main() {
  test('passphrase strength', () {
    expect(passphraseStrength('short'), PassphraseStrength.tooShort);
    expect(passphraseStrength('abcdefgh'), PassphraseStrength.weak);
    expect(passphraseStrength('Abcdefgh12'), PassphraseStrength.fair);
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

  testWidgets('export needs matching passphrases of minimum length and warns', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: BackupExportScreen(service: _FakeBackupService())),
    );
    await tester.pump();
    expect(find.textContaining('can never be opened'), findsOneWidget);
    expect(find.text('Include photos'), findsOneWidget);
    expect(find.textContaining('Estimated size: 30.0 MB'), findsOneWidget);
    expect(find.textContaining('too big for most email'), findsOneWidget);
    await tester.tap(find.text('Include photos'));
    await tester.pump();
    expect(find.textContaining('too big for most email'), findsNothing);
    FilledButton button() =>
        tester.widget<FilledButton>(find.byKey(const Key('backup-export')));
    expect(button().onPressed, isNull);

    await tester.enterText(
      find.byKey(const Key('backup-pass')),
      'moose tracks',
    );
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
}
