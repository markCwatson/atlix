import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';

import '../services/backup/backup_container.dart';
import '../services/backup/backup_intake.dart';
import '../services/backup/backup_service.dart';
import '../services/backup/share_data.dart';
import '../widgets/app_restarter.dart';
import '../services/pending_map_focus.dart';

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
    'open' => 'Opening...',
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

/// Hands an exported file to the system share sheet. Replaceable in tests.
typedef AtlixFileSharer = Future<void> Function(File file, Rect? origin);

/// The subject of a shared .atlix file. No body text is attached, so the
/// recipient gets the file itself.
const atlixShareSubject = 'Open in Atlix';

/// The share sheet request for an .atlix file: the file alone, typed as
/// [BackupService.fileMimeType]. iOS reads the type from the .atlix extension.
ShareParams atlixShareParams(File file, Rect? origin, {String? subject}) {
  final name = file.uri.pathSegments.last;
  final hasExtension = name.toLowerCase().endsWith(BackupService.extension);
  final fileName = hasExtension ? name : '$name${BackupService.extension}';
  return ShareParams(
    files: [
      XFile(file.path, mimeType: BackupService.fileMimeType, name: fileName),
    ],
    fileNameOverrides: hasExtension ? null : [fileName],
    subject: subject ?? atlixShareSubject,
    sharePositionOrigin: origin,
  );
}

Future<void> shareAtlixFile(File file, Rect? origin, {String? subject}) =>
    SharePlus.instance.share(atlixShareParams(file, origin, subject: subject));

/// Whether an optional passphrase and its confirmation can be used.
bool optionalPassphraseValid(String pass, String confirm) =>
    (pass.isEmpty && confirm.isEmpty) ||
    (pass.length >= backupMinPassphraseLength && pass == confirm);

/// The optional passphrase fields shared by backup and share exports.
class OptionalPassphraseFields extends StatefulWidget {
  final TextEditingController pass;
  final TextEditingController confirm;
  final VoidCallback onChanged;

  const OptionalPassphraseFields({
    super.key,
    required this.pass,
    required this.confirm,
    required this.onChanged,
  });

  @override
  State<OptionalPassphraseFields> createState() =>
      _OptionalPassphraseFieldsState();
}

class _OptionalPassphraseFieldsState extends State<OptionalPassphraseFields> {
  bool _obscure = true;

  @override
  Widget build(BuildContext context) {
    final pass = widget.pass.text;
    final confirm = widget.confirm.text;
    final empty = pass.isEmpty && confirm.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('backup-pass'),
          controller: widget.pass,
          obscureText: _obscure,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (_) => widget.onChanged(),
          decoration: InputDecoration(
            labelText: 'Protect with a passphrase (optional)',
            helperText: pass.isEmpty
                ? 'Leave blank to skip'
                : _strengthLabel(passphraseStrength(pass)),
            suffixIcon: IconButton(
              icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
              onPressed: () => setState(() => _obscure = !_obscure),
            ),
          ),
        ),
        if (!empty) ...[
          const SizedBox(height: 8),
          TextField(
            key: const Key('backup-confirm'),
            controller: widget.confirm,
            obscureText: _obscure,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => widget.onChanged(),
            decoration: InputDecoration(
              labelText: 'Confirm passphrase',
              errorText: confirm.isNotEmpty && confirm != pass
                  ? "Passphrases don't match"
                  : null,
            ),
          ),
        ],
        const SizedBox(height: 12),
        Card(
          key: const Key('backup-warning'),
          margin: EdgeInsets.zero,
          color: (empty ? Colors.blueGrey : Colors.orange).withValues(
            alpha: 0.18,
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  empty ? Icons.lock_open : Icons.warning_amber_rounded,
                  color: empty ? Colors.white70 : Colors.orange,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    empty
                        ? 'Without a passphrase the file is still encrypted, '
                              'but anyone with Atlix can open it. Set a '
                              'passphrase to keep it private.'
                        : 'Remember this passphrase. If you forget it, the '
                              'file can never be opened. Nobody, including us, '
                              'can recover it.',
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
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

class BackupProgressLine extends StatelessWidget {
  final String label;
  final double? fraction;
  const BackupProgressLine(this.label, this.fraction, {super.key});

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

  bool get _valid => optionalPassphraseValid(_pass.text, _confirm.text);

  void _onProgress(String stage, double? fraction) {
    if (mounted) {
      setState(() {
        _stage = stage == 'key' && _pass.text.isEmpty
            ? 'Encrypting...'
            : backupStageLabel(stage, fraction);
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
      await shareAtlixFile(
        file,
        origin,
        subject: 'Atlix backup (Open in Atlix)',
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
              OptionalPassphraseFields(
                pass: _pass,
                confirm: _confirm,
                onChanged: () => setState(() {}),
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
              if (_busy) BackupProgressLine(_stage, _fraction),
            ],
          ),
        ),
      ),
    );
  }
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
  bool _isShare = false;
  bool _needsPass = false;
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
      final header = await readBackupHeader(f);
      if (!mounted) return;
      setState(() {
        _file = f;
        _headerChecked = true;
        _isShare = header.isShare;
        _needsPass = false;
        _error = null;
        _busy = true;
        _stage = backupStageLabel('open', null);
        _fraction = null;
      });
      try {
        final s = await _service.openWithDefaultKey(
          f,
          onProgress: (stage, fraction) =>
              _onProgress(stage == 'key' ? 'open' : stage, fraction),
        );
        if (!mounted) {
          await s?.dispose();
          return;
        }
        setState(() {
          _session = s;
          _needsPass = s == null;
        });
      } on BackupException catch (e) {
        if (mounted) {
          setState(() {
            _headerChecked = false;
            _error = e.message;
          });
        }
      } finally {
        if (mounted) setState(() => _busy = false);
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
    } on BackupWrongPassphraseException catch (e) {
      _pass.clear();
      if (mounted) {
        setState(
          () => _error = _isShare
              ? "That passphrase doesn't open this file. Check it and try again."
              : e.message,
        );
      }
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
      final r = s.isShare
          ? await _service.importShare(s, onProgress: _onProgress)
          : await _service.apply(s, mode, onProgress: _onProgress);
      final added = r.added.values.fold<int>(0, (a, b) => a + b);
      final skipped = r.skipped.values.fold<int>(0, (a, b) => a + b);
      if (!mounted) return;
      setState(() => _busy = false);
      if (s.isShare) {
        final focusTarget = PendingMapFocus.resolveFromShare(r.resolvedIds);
        final showOnMap = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            key: const Key('share-import-result'),
            title: Text(added == 0 ? 'Nothing new to add' : 'Import complete'),
            content: Text(
              [
                added == 0
                    ? 'Added 0 items.'
                    : 'Added $added item${added == 1 ? '' : 's'}: '
                          '${ShareDomains.summary(r.added)}.',
                if (r.photosRestored > 0)
                  '${r.photosRestored} photo${r.photosRestored == 1 ? '' : 's'} added.',
                'Skipped $skipped duplicate${skipped == 1 ? '' : 's'}.',
                'Your existing data was left as it was.',
              ].join('\n'),
            ),
            actions: [
              if (added == 0 && focusTarget != null) ...[
                TextButton(
                  key: const Key('share-import-done'),
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Done'),
                ),
                FilledButton.icon(
                  key: const Key('share-import-show-on-map'),
                  onPressed: () => Navigator.pop(ctx, true),
                  icon: const Icon(Icons.map_outlined, size: 18),
                  label: const Text('Show on map'),
                ),
              ] else
                FilledButton(
                  key: const Key('share-import-done'),
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Done'),
                ),
            ],
          ),
        );
        if (!mounted) return;
        if (added == 0) {
          if (showOnMap == true && focusTarget != null) {
            PendingMapFocus.request(focusTarget);
            Navigator.of(context).popUntil((route) => route.isFirst);
          } else {
            Navigator.of(context).maybePop();
          }
        } else {
          if (focusTarget != null) {
            PendingMapFocus.request(focusTarget);
          }
          AppRestarter.restart(context);
        }
        return;
      }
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
        appBar: AppBar(
          title: Text(_isShare ? 'Import shared items' : 'Import backup'),
        ),
        body: AbsorbPointer(
          absorbing: _busy,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (_file == null || !_headerChecked) ...[
                const Text(
                  'Choose an Atlix backup or shared items (.atlix) file.',
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _pick,
                  icon: const Icon(Icons.folder_open),
                  label: const Text('Choose file'),
                ),
              ] else if (s == null && !_needsPass) ...[
                const Text('Opening the file...'),
              ] else if (s == null) ...[
                Text(
                  _isShare
                      ? 'These shared items are protected. Enter the '
                            'passphrase the sender used.'
                      : 'Enter the passphrase used when this backup was made.',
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
              ] else if (s.isShare) ...[
                Text(
                  'Shared with you',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Text(
                  ShareDomains.summary(s.counts),
                  key: const Key('share-import-summary'),
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
                const SizedBox(height: 8),
                for (final d in ShareDomains.summaryOrder)
                  if ((s.counts[d] ?? 0) > 0)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(BackupDomains.labelFor(d)),
                      trailing: Text('${s.counts[d]}'),
                    ),
                if (s.photoCount > 0)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Photos'),
                    trailing: Text('${s.photoCount}'),
                  ),
                const SizedBox(height: 8),
                const Text(
                  'These items are added to your data. Nothing on this phone '
                  'is deleted or replaced, and items you already have are '
                  'skipped.',
                  style: TextStyle(color: Colors.white70),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  key: const Key('share-import'),
                  onPressed: () => _apply(BackupImportMode.merge),
                  child: const Text('Add to my data'),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: const Text('Cancel'),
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
              if (_busy) BackupProgressLine(_stage, _fraction),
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
