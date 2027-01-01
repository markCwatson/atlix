import 'dart:io';

import 'package:flutter/material.dart';

import '../services/backup/backup_container.dart';
import '../services/backup/backup_service.dart';
import '../services/backup/share_data.dart';
import 'backup_screen.dart';

/// Replace the backup service and share sheet of [openShareItems] in tests.
@visibleForTesting
BackupService? debugShareService;
@visibleForTesting
AtlixFileSharer? debugShareSharer;

/// A secondary way to share (plain text, GPX), offered below the .atlix file.
class ShareAlternative {
  final String key;
  final String label;
  final String description;
  final IconData icon;
  final Future<void> Function(BuildContext anchor) onShare;

  const ShareAlternative({
    required this.key,
    required this.label,
    required this.description,
    required this.icon,
    required this.onShare,
  });
}

/// Opens the share screen for [selection]. Returns true once shared.
Future<bool> openShareItems(
  BuildContext context,
  ShareSelection selection, {
  BackupService? service,
  AtlixFileSharer? sharer,
  ShareAlternative? alternative,
  List<ShareAlternative> moreAlternatives = const [],
}) async {
  final done = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => ShareItemsScreen(
        selection: selection,
        service: service ?? debugShareService,
        sharer: sharer ?? debugShareSharer,
        alternative: alternative,
        moreAlternatives: moreAlternatives,
      ),
    ),
  );
  return done ?? false;
}

/// Sends selected items to a friend as an encrypted .atlix share file.
class ShareItemsScreen extends StatefulWidget {
  final ShareSelection selection;
  final BackupService? service;
  final AtlixFileSharer? sharer;
  final ShareAlternative? alternative;

  /// Extra export options listed under [alternative] (e.g. KMZ).
  final List<ShareAlternative> moreAlternatives;

  const ShareItemsScreen({
    super.key,
    required this.selection,
    this.service,
    this.sharer,
    this.alternative,
    this.moreAlternatives = const [],
  });

  @override
  State<ShareItemsScreen> createState() => _ShareItemsScreenState();
}

class _ShareItemsScreenState extends State<ShareItemsScreen> {
  late final BackupService _service = widget.service ?? BackupService();
  final _pass = TextEditingController();
  final _confirm = TextEditingController();
  Map<String, int>? _counts;
  bool _includePhotos = true;
  bool _busy = false;
  String _stage = '';
  double? _fraction;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final c = await _service.shareCounts(widget.selection);
      if (mounted) setState(() => _counts = c);
    } catch (e) {
      debugPrint('[Share] counts failed: $e');
      if (mounted) {
        setState(() {
          _counts = const {};
          _error = "Couldn't read the selected items.";
        });
      }
    }
  }

  @override
  void dispose() {
    _pass.dispose();
    _confirm.dispose();
    super.dispose();
  }

  bool get _valid =>
      (_counts?.isNotEmpty ?? false) &&
      optionalPassphraseValid(_pass.text, _confirm.text);

  void _onProgress(String stage, double? fraction) {
    if (!mounted) return;
    setState(() {
      _stage = stage == 'key' && _pass.text.isEmpty
          ? 'Encrypting...'
          : backupStageLabel(stage, fraction);
      _fraction = fraction;
    });
  }

  Future<void> _share() async {
    if (!_valid || _busy) return;
    FocusScope.of(context).unfocus();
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
        share: widget.selection,
      );
      final sharer = widget.sharer;
      if (sharer != null) {
        await sharer(file, origin);
      } else {
        await shareAtlixFile(file, origin, subject: atlixShareSubject);
      }
      if (mounted) {
        setState(() => _busy = false);
        Navigator.of(context).pop(true);
      }
    } on BackupException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      debugPrint('[Share] export failed: $e');
      if (mounted) {
        setState(() => _error = "Couldn't create the share file. Try again.");
      }
    } finally {
      try {
        if (file != null && await file.exists()) await file.delete();
      } catch (_) {}
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _sendLabel {
    final domains = widget.selection.items.keys;
    if (domains.length == 1 && domains.single == 'camping_trips') {
      return 'Share trip file (opens in Atlix)';
    }
    if (domains.length == 1 && domains.single == 'hunting_spots') {
      return 'Share hunting spot file (opens in Atlix)';
    }
    return 'Share file (opens in Atlix)';
  }

  @override
  Widget build(BuildContext context) {
    final counts = _counts;
    final alternative = widget.alternative;
    final selected = widget.selection.items.values.fold<int>(
      0,
      (a, s) => a + s.length,
    );
    final total = counts?.values.fold<int>(0, (a, b) => a + b) ?? 0;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Share with a friend')),
        body: AbsorbPointer(
          absorbing: _busy,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                counts == null ? 'Preparing...' : ShareDomains.summary(counts),
                key: const Key('share-summary'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (total > selected)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text(
                    'Linked camps, routes, hikes and waypoints are included '
                    'so everything works on your friend\'s phone.',
                    key: Key('share-linked'),
                    style: TextStyle(color: Colors.white70),
                  ),
                ),
              const SizedBox(height: 8),
              const Text(
                'Your friend opens the .atlix file in Atlix and these items '
                'are added to theirs. None of their data is replaced.',
              ),
              const SizedBox(height: 16),
              OptionalPassphraseFields(
                pass: _pass,
                confirm: _confirm,
                onChanged: () => setState(() {}),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                key: const Key('share-photos'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Include photos'),
                value: _includePhotos,
                onChanged: (v) => setState(() => _includePhotos = v),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _error!,
                    key: const Key('share-error'),
                    style: const TextStyle(color: Colors.redAccent),
                  ),
                ),
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const Key('share-send'),
                onPressed: _valid && !_busy ? _share : null,
                icon: const Icon(Icons.ios_share),
                label: Text(_sendLabel),
              ),
              if (_busy) BackupProgressLine(_stage, _fraction),
              if (alternative != null ||
                  widget.moreAlternatives.isNotEmpty) ...[
                const SizedBox(height: 24),
                const Divider(),
                for (final alt in [?alternative, ...widget.moreAlternatives])
                  Builder(
                    builder: (anchor) => ListTile(
                      key: Key(alt.key),
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(alt.icon, color: Colors.white70),
                      title: Text(alt.label),
                      subtitle: Text(alt.description),
                      onTap: () => alt.onShare(anchor),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
