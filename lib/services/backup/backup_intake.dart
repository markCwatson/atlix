import 'dart:async';
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A backup file the OS handed to Atlix.
class BackupIncomingFile {
  final File file;
  final bool deleteWhenDone;
  const BackupIncomingFile(this.file, {this.deleteWhenDone = false});
}

/// Turns "open with Atlix" events for `.atlix` files into [pending] files.
///
/// iOS delivers a file:// URL (a copy in Documents/Inbox, since
/// LSSupportsOpeningDocumentsInPlace is false). Android delivers a content://
/// URI, which MainActivity copies into the cache over [channel].
class BackupIntake {
  BackupIntake._();
  static final instance = BackupIntake._();

  static const channel = MethodChannel('dev.markcwatson.atlix/backup_files');

  final pending = ValueNotifier<BackupIncomingFile?>(null);

  /// A message for the user when an opened file couldn't be received.
  final errors = ValueNotifier<String?>(null);

  static const notAtlixMessage = "That file isn't an Atlix backup.";
  static const receiveFailedMessage = "Couldn't open that file.";

  /// When each URI was last handled. Only the cold-start duplicate (the
  /// initial link and the stream both deliver it) is dropped, so the same
  /// attachment can be opened again later.
  final _recent = <String, DateTime>{};
  static const dedupeWindow = Duration(seconds: 5);

  /// Clock, replaceable in tests.
  @visibleForTesting
  DateTime Function() clock = DateTime.now;
  StreamSubscription<Uri>? _sub;

  static bool isBackupUri(Uri u) =>
      (u.scheme == 'file' && u.path.toLowerCase().endsWith('.atlix')) ||
      u.scheme == 'content';

  void start() {
    if (_sub != null) return;
    try {
      final links = AppLinks();
      _sub = links.uriLinkStream.listen(
        handle,
        onError: (Object e) {
          debugPrint('[BackupIntake] link error: $e');
        },
      );
      links
          .getInitialLink()
          .then((u) {
            if (u != null) handle(u);
          })
          .catchError((Object _) {});
    } catch (e) {
      debugPrint('[BackupIntake] app links unavailable: $e');
    }
  }

  Future<void> handle(Uri u) async {
    if (!isBackupUri(u)) return;
    final now = clock();
    _recent.removeWhere((_, t) => now.difference(t) > dedupeWindow);
    if (_recent.containsKey(u.toString())) return;
    _recent[u.toString()] = now;
    try {
      if (u.scheme == 'file') {
        final path = u.toFilePath();
        pending.value = BackupIncomingFile(
          File(path),
          deleteWhenDone: path.contains('/Inbox/'),
        );
      } else {
        final path = await channel.invokeMethod<String>('copyToCache', {
          'uri': u.toString(),
        });
        if (path == null || path.isEmpty) return;
        pending.value = BackupIncomingFile(File(path), deleteWhenDone: true);
      }
    } on PlatformException catch (e) {
      debugPrint('[BackupIntake] could not receive file: $e');
      errors.value = e.code == 'not_atlix'
          ? notAtlixMessage
          : receiveFailedMessage;
    } catch (e) {
      debugPrint('[BackupIntake] could not receive file: $e');
      errors.value = receiveFailedMessage;
    }
  }
}
