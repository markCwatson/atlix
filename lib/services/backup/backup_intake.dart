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
  final _seen = <String>{};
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
    if (!isBackupUri(u) || !_seen.add(u.toString())) return;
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
    } catch (e) {
      debugPrint('[BackupIntake] could not receive file: $e');
    }
  }
}
