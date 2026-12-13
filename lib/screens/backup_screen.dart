import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';

import '../services/backup/backup_container.dart';
import '../services/backup/backup_intake.dart';
import '../services/backup/backup_service.dart';
import '../widgets/app_restarter.dart';

/// Minimum passphrase length for a backup.
const backupMinPassphraseLength = 10;

/// Email providers usually cap attachments at 20-25 MB.
const backupEmailLimitBytes = 20 * 1024 * 1024;

enum PassphraseStrength { tooShort, weak, fair, strong }

PassphraseStrength passphraseStrength(String p) {
  if (p.length < backupMinPassphraseLength) return PassphraseStrength.tooShort;
  var classes = 0;
  if (RegExp('[a-z]').hasMatch(p)) classes++;
  if (RegExp('[A-Z]').hasMatch(p)) classes++;
  if (RegExp('[0-9]').hasMatch(p)) classes++;
  if (RegExp('[^a-zA-Z0-9]').hasMatch(p)) classes++;
  final score = p.length + classes * 3;
  if (p.length >= 16 || score >= 22) return PassphraseStrength.strong;
  if (score >= 17) return PassphraseStrength.fair;
  return PassphraseStrength.weak;
}

String formatBytes(int b) {
  if (b < 1024 * 1024) return '${(b / 1024).ceil()} KB';
  return '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// User-facing text for a progress stage.
String backupStageLabel(String stage, double? fraction) {
  final pct = fraction == null ? '' : ' ${(fraction * 100).round()}%';
  return switch (stage) {
    'prepare' => 'Preparing...',
    'zip' => 'Packing your data...',
    'key' => 'Checking passphrase...',
    'encrypt' => 'Encrypting$pct',
    'decrypt' => 'Decrypting$pct',
    'verify' => 'Checking the backup...',
    'photos' => 'Restoring photos...',
    'data' => 'Restoring data...',
    _ => 'Working...',
  };
}

Future<BackupAppInfo> currentBackupAppInfo() async {
  try {
    final info = await PackageInfo.fromPlatform();
    return BackupAppInfo(
      version: info.version,
      build: info.buildNumber,
      platform: Platform.operatingSystem,
    );
  } catch (_) {
    return BackupAppInfo(
      version: 'unknown',
      build: '0',
      platform: Platform.operatingSystem,
    );
  }
}

class _ProgressLine extends StatelessWidget {
  final String label;
  final double? fraction;
  const _ProgressLine(this.label, this.fraction);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LinearProgressIndicator(value: fraction),
        const SizedBox(height: 6),
        Text(label, key: const Key('backup-progress')),
      ],
    ),
  );
}

/// Export: passphrase twice, photos toggle, size estimate, then share sheet.
class BackupExportScreen extends StatefulWidget {
  final BackupService? service;
  const BackupExportScreen({super.key, this.service});

  @override
  State<BackupExportScreen> createState() => _BackupExportScreenState();
}

class _BackupExportScreenState extends State<BackupExportScreen> {
  late final BackupService _service = widget.service ?? BackupService();
  final _pass = TextEditingController();
  final _confirm = TextEditingController();
  bool _includePhotos = true;
  bool _obscure = true;
  bool _busy = false;
  String _stage = '';
  double? _fraction;
  BackupEstimate? _estimate;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadEstimate();
  }

  Future<void> _loadEstimate() async {
    try {
      final e = await _service.estimate();
      if (mounted) setState(() => _estimate = e);
    } catch (e) {
      debugPrint('[Backup] estimate failed: $e');
    }
  }

  @override
  void dispose() {
    _pass.dispose();
    _confirm.dispose();
    super.dispose();
  }

  bool get _valid =>
      _pass.text.length >= backupMinPassphraseLength &&
      _pass.text == _confirm.text;

  void _onProgress(String stage, double? fraction) {
    if (mounted) {
      setState(() {
        _stage = backupStageLabel(stage, fraction);
        _fraction = fraction;
      });
    }
  }

  Future<void> _export() async {
    if (!_valid || _busy) return;
    final box = context.findRenderObject() as RenderBox?;
    final origin = box != null && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    setState(() {
      _busy = true;
      _error = null;
      _stage = backupStageLabel('prepare', null);
      _fraction = null;
    });
    File? file;
    try {
      file = await _service.export(
        passphrase: _pass.text,
        app: await currentBackupAppInfo(),
        includePhotos: _includePhotos,
        onProgress: _onProgress,
      );
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: BackupService.fileMimeType)],
          subject: 'Atlix backup',
          sharePositionOrigin: origin,
        ),
      );
      if (mounted) {
        setState(() => _busy = false);
        Navigator.of(context).maybePop();
      }
    } on BackupException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      debugPrint('[Backup] export failed: $e');
      if (mounted) {
        setState(
          () => _error = "Couldn't create the backup. Please try again.",
        );
      }
    } finally {
      try {
        if (file != null && await file.exists()) await file.delete();
      } catch (_) {}
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strength = passphraseStrength(_pass.text);
    final est = _estimate;
    final size = est?.total(_includePhotos);
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Export backup')),
        body: AbsorbPointer(
          absorbing: _busy,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                'Creates one encrypted .atlix file with your waypoints, trips, '
                'hikes, routes, AI identifications, profiles and settings. Send '
                'it to yourself and open it in Atlix on your new phone.',
              ),
              const SizedBox(height: 16),
              Card(
                key: const Key('backup-warning'),
                color: Colors.orange.withValues(alpha: 0.15),
                child: const Padding(
                  padding: EdgeInsets.all(12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.warning_amber_rounded, color: Colors.orange),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Remember this passphrase. If you forget it, the '
                          'backup can never be opened. Nobody, including us, '
                          'can recover it.',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('backup-pass'),
                controller: _pass,
                obscureText: _obscure,
                autocorrect: false,
                enableSuggestions: false,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Passphrase',
                  helperText: _strengthLabel(strength),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscure ? Icons.visibility : Icons.visibility_off,
                    ),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('backup-confirm'),
                controller: _confirm,
                obscureText: _obscure,
                autocorrect: false,
                enableSuggestions: false,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Confirm passphrase',
                  errorText:
                      _confirm.text.isNotEmpty && _confirm.text != _pass.text
                      ? "Passphrases don't match"
                      : null,
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Include photos'),
                subtitle: const Text('Waypoint and identification photos'),
                value: _includePhotos,
                onChanged: (v) => setState(() => _includePhotos = v),
              ),
              Text(
                size == null
                    ? 'Estimating size...'
                    : 'Estimated size: ${formatBytes(size)}',
              ),
              if (size != null && size > backupEmailLimitBytes)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text(
                    'This is too big for most email. Use AirDrop, Files or '
                    'Google Drive instead, or turn off photos.',
                    style: TextStyle(color: Colors.orangeAccent),
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _error!,
                    key: const Key('backup-error'),
                    style: const TextStyle(color: Colors.redAccent),
                  ),
                ),
              const SizedBox(height: 20),
              FilledButton.icon(
                key: const Key('backup-export'),
                onPressed: _valid && !_busy ? _export : null,
                icon: const Icon(Icons.ios_share),
                label: const Text('Create and share backup'),
              ),
              if (_busy) _ProgressLine(_stage, _fraction),
            ],
          ),
        ),
      ),
    );
  }

  static String _strengthLabel(PassphraseStrength s) => switch (s) {
    PassphraseStrength.tooShort =>
      'At least $backupMinPassphraseLength characters',
    PassphraseStrength.weak => 'Weak: try a longer phrase of a few words',
    PassphraseStrength.fair => 'Fair',
    PassphraseStrength.strong => 'Strong',
  };
}

/// Import: pick or receive a .atlix file, check it is a backup, unlock,
/// preview, then Merge or Replace all.
class BackupImportScreen extends StatefulWidget {
  final File? file;

  /// Delete [file] when done (copies the OS handed us, e.g. iOS Inbox).
  final bool deleteWhenDone;
  final BackupService? service;

  const BackupImportScreen({
    super.key,
    this.file,
    this.deleteWhenDone = false,
    this.service,
  });

  @override
  State<BackupImportScreen> createState() => _BackupImportScreenState();
}

class _BackupImportScreenState extends State<BackupImportScreen> {
  late final BackupService _service = widget.service ?? BackupService();
  final _pass = TextEditingController();
  File? _file;
  bool _ownsFile = false;
  bool _headerChecked = false;
  BackupSession? _session;
  bool _busy = false;
  bool _obscure = true;
  String _stage = '';
  double? _fraction;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ownsFile = widget.deleteWhenDone;
    final f = widget.file;
    if (f == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _pick());
    } else {
      _checkHeader(f);
    }
  }

  @override
  void dispose() {
    _pass.dispose();
    _session?.dispose();
    final f = _file ?? widget.file;
    if (_ownsFile && f != null) _deleteQuietly(f);
    super.dispose();
  }

  /// Rejects non-backups before asking for a passphrase.
  Future<void> _checkHeader(File f) async {
    try {
      await readBackupHeader(f);
      if (mounted) {
        setState(() {
          _file = f;
          _headerChecked = true;
          _error = null;
        });
      }
    } on BackupException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) {
        setState(() => _error = const BackupNotAtlixFileException().message);
      }
    }
  }

  Future<void> _pick() async {
    try {
      final files = await FilePicker.pickFiles(dialogTitle: 'Import backup');
      if (files.isEmpty) return;
      final path = files.first.path;
      if (path == null) return;
      _ownsFile = false;
      await _checkHeader(File(path));
    } catch (e) {
      debugPrint('[Backup] pick failed: $e');
      if (mounted) setState(() => _error = "Couldn't open that file.");
    }
  }

  void _onProgress(String stage, double? fraction) {
    if (mounted) {
      setState(() {
        _stage = backupStageLabel(stage, fraction);
        _fraction = fraction;
      });
    }
  }

  Future<void> _unlock() async {
    final f = _file;
    if (f == null || _pass.text.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _stage = backupStageLabel('key', null);
      _fraction = null;
    });
    try {
      final s = await _service.open(f, _pass.text, onProgress: _onProgress);
      if (!mounted) {
        await s.dispose();
        return;
      }
      setState(() => _session = s);
    } on BackupException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      debugPrint('[Backup] open failed: $e');
      if (mounted) {
        setState(() => _error = const BackupCorruptException().message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply(BackupImportMode mode) async {
    final s = _session;
    if (s == null || _busy) return;
    if (mode == BackupImportMode.replace) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Replace everything?'),
          content: Text(
            'Everything of each kind in this backup (waypoints, trips, '
            'hikes, routes, identifications, profiles, settings) will be '
            'replaced with the backup. Kinds the backup doesn\'t contain are '
            'kept. This cannot be undone.'
            '${s.includesPhotos ? '' : '\n\nThis backup has no photos. Photos of items in the backup that are already on this phone are kept; other photos on this phone will be deleted.'}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('backup-replace-confirm'),
              style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Replace all'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _stage = backupStageLabel('prepare', null);
      _fraction = null;
    });
    try {
      final r = await _service.apply(s, mode, onProgress: _onProgress);
      final added = r.added.values.fold<int>(0, (a, b) => a + b);
      if (!mounted) return;
      setState(() => _busy = false);
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Backup restored'),
          content: Text(
            mode == BackupImportMode.merge
                ? 'Added $added items and ${r.photosRestored} photos. '
                      'Items already on this phone were kept.'
                : 'Restored $added items and ${r.photosRestored} photos.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Done'),
            ),
          ],
        ),
      );
      if (mounted) AppRestarter.restart(context);
    } on BackupException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      debugPrint('[Backup] apply failed: $e');
      if (mounted) {
        setState(() => _error = const BackupRestoreFailedException().message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _session;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Import backup')),
        body: AbsorbPointer(
          absorbing: _busy,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (_file == null || !_headerChecked) ...[
                const Text('Choose an Atlix backup (.atlix) file.'),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _pick,
                  icon: const Icon(Icons.folder_open),
                  label: const Text('Choose file'),
                ),
              ] else if (s == null) ...[
                const Text(
                  'Enter the passphrase used when this backup was made.',
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('backup-import-pass'),
                  controller: _pass,
                  obscureText: _obscure,
                  autocorrect: false,
                  enableSuggestions: false,
                  onSubmitted: (_) => _unlock(),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: 'Passphrase',
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscure ? Icons.visibility : Icons.visibility_off,
                      ),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  key: const Key('backup-unlock'),
                  onPressed: _pass.text.isNotEmpty && !_busy ? _unlock : null,
                  child: const Text('Unlock'),
                ),
              ] else ...[
                Text(
                  s.createdAt == null
                      ? 'Backup contents'
                      : 'Backup from ${MaterialLocalizations.of(context).formatMediumDate(s.createdAt!.toLocal())}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                for (final e in s.counts.entries)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(BackupDomains.labelFor(e.key)),
                    trailing: Text('${e.value}'),
                  ),
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Photos'),
                  trailing: Text(
                    s.includesPhotos ? '${s.photoCount}' : 'Not included',
                  ),
                ),
                if (!s.includesPhotos)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text(
                      'This backup has no photos.',
                      key: Key('backup-no-photos'),
                      style: TextStyle(color: Colors.orangeAccent),
                    ),
                  ),
                const SizedBox(height: 16),
                FilledButton(
                  key: const Key('backup-merge'),
                  onPressed: () => _apply(BackupImportMode.merge),
                  child: const Text('Merge with this phone'),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    'Adds anything that is not already here. Nothing is deleted.',
                    style: TextStyle(color: Colors.white60, fontSize: 12),
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  key: const Key('backup-replace'),
                  onPressed: () => _apply(BackupImportMode.replace),
                  child: const Text('Replace all'),
                ),
              ],
              if (_busy) _ProgressLine(_stage, _fraction),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(
                    _error!,
                    key: const Key('backup-error'),
                    style: const TextStyle(color: Colors.redAccent),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _deleteQuietly(File f) async {
  try {
    if (await f.exists()) await f.delete();
  } catch (_) {}
}

/// Opens the import screen for files handed to Atlix by the OS. The screen
/// checks the file's header before asking for a passphrase.
void openIncomingBackup(NavigatorState nav, BackupIncomingFile f) {
  nav.push(
    MaterialPageRoute<void>(
      builder: (_) =>
          BackupImportScreen(file: f.file, deleteWhenDone: f.deleteWhenDone),
    ),
  );
}
