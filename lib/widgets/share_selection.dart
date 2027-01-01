import 'package:flutter/material.dart';

import '../screens/share_items_screen.dart';
import '../services/backup/backup_service.dart';
import '../services/backup/share_data.dart';

/// Multi-select state for sharing items from a list.
class ShareSelectionController extends ChangeNotifier {
  final String domain;
  final BackupService? service;
  bool _active = false;
  final Set<String> _ids = {};

  ShareSelectionController(this.domain, {this.service});

  bool get active => _active;
  Set<String> get ids => Set.unmodifiable(_ids);
  bool contains(String id) => _ids.contains(id);

  void start([String? id]) {
    _active = true;
    if (id != null) _ids.add(id);
    notifyListeners();
  }

  void toggle(String id) {
    if (!_ids.remove(id)) _ids.add(id);
    notifyListeners();
  }

  void selectAll(Iterable<String> all) {
    _ids
      ..clear()
      ..addAll(all);
    notifyListeners();
  }

  void clear() {
    _ids.clear();
    notifyListeners();
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void stop() {
    if (_disposed) return;
    _active = false;
    _ids.clear();
    notifyListeners();
  }

  Future<void> share(BuildContext context, Iterable<String> available) async {
    final chosen = available.where(_ids.contains).toList();
    if (chosen.isEmpty) return;
    final done = await openShareItems(
      context,
      ShareSelection.of(domain, chosen),
      service: service,
    );
    if (done) stop();
  }
}

/// Gives a list screen's State a [selection] that rebuilds it.
mixin ShareSelectionState<T extends StatefulWidget> on State<T> {
  String get shareDomain;

  late final ShareSelectionController selection = ShareSelectionController(
    shareDomain,
  )..addListener(_selectionChanged);

  void _selectionChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    selection.dispose();
    super.dispose();
  }
}

/// App bar button that starts selecting.
class ShareSelectButton extends StatelessWidget {
  final ShareSelectionController controller;
  const ShareSelectButton(this.controller, {super.key});

  @override
  Widget build(BuildContext context) => IconButton(
    key: const Key('share-select'),
    tooltip: 'Select to share',
    icon: const Icon(Icons.checklist),
    onPressed: controller.start,
  );
}

/// The app bar shown while selecting.
class ShareSelectionAppBar extends StatelessWidget
    implements PreferredSizeWidget {
  final ShareSelectionController controller;
  final List<String> all;

  const ShareSelectionAppBar({
    super.key,
    required this.controller,
    required this.all,
  });

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final n = all.where(controller.contains).length;
    final everything = n == all.length && n > 0;
    return AppBar(
      backgroundColor: Colors.teal.shade900,
      foregroundColor: Colors.white,
      leading: IconButton(
        key: const Key('share-cancel'),
        tooltip: 'Cancel selection',
        icon: const Icon(Icons.close),
        onPressed: controller.stop,
      ),
      title: Text('$n selected', key: const Key('share-count')),
      actions: [
        IconButton(
          key: const Key('share-select-all'),
          tooltip: everything ? 'Deselect all' : 'Select all',
          icon: Icon(everything ? Icons.deselect : Icons.select_all),
          onPressed: everything
              ? controller.clear
              : () => controller.selectAll(all),
        ),
        IconButton(
          key: const Key('share-selected'),
          tooltip: 'Share',
          icon: const Icon(Icons.ios_share),
          onPressed: n == 0 ? null : () => controller.share(context, all),
        ),
      ],
    );
  }
}

/// Wraps a list row: long-press starts selecting, and while selecting a tap
/// toggles the row.
class ShareSelectable extends StatelessWidget {
  final ShareSelectionController controller;
  final String id;
  final Widget child;

  const ShareSelectable({
    super.key,
    required this.controller,
    required this.id,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (!controller.active) {
      return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onLongPress: () => controller.start(id),
        child: child,
      );
    }
    final on = controller.contains(id);
    return Material(
      color: on ? Colors.teal.withValues(alpha: 0.22) : Colors.transparent,
      child: InkWell(
        key: ValueKey('share-row-$id'),
        onTap: () => controller.toggle(id),
        child: Row(
          children: [
            Checkbox(
              key: ValueKey('share-check-$id'),
              value: on,
              onChanged: (_) => controller.toggle(id),
            ),
            Expanded(child: IgnorePointer(child: child)),
          ],
        ),
      ),
    );
  }
}

/// Share button for a single item's detail screen.
class ShareItemButton extends StatelessWidget {
  final String domain;
  final String id;
  final String tooltip;
  final Future<void> Function()? beforeShare;
  final ShareAlternative? alternative;

  /// Extra export options listed under [alternative] (e.g. KMZ).
  final List<ShareAlternative> moreAlternatives;
  final Key? buttonKey;
  final Color? color;

  const ShareItemButton({
    super.key,
    required this.domain,
    required this.id,
    this.tooltip = 'Share with a friend',
    this.beforeShare,
    this.alternative,
    this.moreAlternatives = const [],
    this.buttonKey,
    this.color,
  });

  @override
  Widget build(BuildContext context) => IconButton(
    key: buttonKey ?? Key('share-item-$domain'),
    tooltip: tooltip,
    icon: Icon(Icons.ios_share, color: color),
    onPressed: () async {
      await beforeShare?.call();
      if (!context.mounted) return;
      await openShareItems(
        context,
        ShareSelection.of(domain, [id]),
        alternative: alternative,
        moreAlternatives: moreAlternatives,
      );
    },
  );
}
