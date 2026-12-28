import 'package:flutter/material.dart';

import '../../services/gpx/route_edit_controller.dart';

/// Card shown over the map while a saved route is being edited: the current
/// step's instruction, a short explanation of how editing works, and
/// Undo / Cancel / Save.
class RouteEditBanner extends StatelessWidget {
  final RouteEditController controller;
  final VoidCallback onSave;
  final VoidCallback onCancel;

  const RouteEditBanner({
    super.key,
    required this.controller,
    required this.onSave,
    required this.onCancel,
  });

  static const accent = Colors.cyanAccent;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = controller;
        if (!c.active) return const SizedBox.shrink();
        final placing = c.step == RouteEditStep.placePoint;
        final moving = c.step == RouteEditStep.moveVertex;
        final stepTwo = placing || moving;
        return Material(
          key: const ValueKey('route-edit-banner'),
          color: Colors.black87,
          elevation: 4,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.edit_outlined, color: accent, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Edit route · ${c.draft?.name ?? ''}',
                        key: const ValueKey('route-edit-title'),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (c.changes > 0)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Text(
                          c.moves == 0
                              ? '${c.splits} added'
                              : c.splits == 0
                              ? '${c.moves} moved'
                              : '${c.changes} edits',
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 12,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 18,
                      height: 18,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(
                        color: accent,
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        stepTwo ? '2' : '1',
                        style: const TextStyle(
                          color: Colors.black,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        c.instruction,
                        key: const ValueKey('route-edit-instruction'),
                        style: const TextStyle(
                          color: accent,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  placing
                      ? 'Segment A-B is highlighted. The new point C splits '
                            'it into A-C and C-B.'
                      : moving
                      ? 'Drag the highlighted dot or tap the map. Connected '
                            'segments move with it.'
                      : RouteEditController.hint,
                  key: const ValueKey('route-edit-hint'),
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                Row(
                  children: [
                    if (stepTwo)
                      TextButton(
                        key: const ValueKey('route-edit-reselect'),
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white70,
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                        ),
                        onPressed: c.clearSelection,
                        child: Text(
                          moving ? 'Pick other' : 'Other segment',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    const Spacer(),
                    IconButton(
                      key: const ValueKey('route-edit-undo'),
                      tooltip: 'Undo last change',
                      visualDensity: VisualDensity.compact,
                      onPressed: c.canUndo ? c.undo : null,
                      icon: Icon(
                        Icons.undo,
                        size: 20,
                        color: c.canUndo ? Colors.white : Colors.white24,
                      ),
                    ),
                    TextButton(
                      key: const ValueKey('route-edit-cancel'),
                      onPressed: onCancel,
                      child: const Text(
                        'Cancel',
                        style: TextStyle(color: Colors.white54),
                      ),
                    ),
                    const SizedBox(width: 4),
                    FilledButton(
                      key: const ValueKey('route-edit-save'),
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.cyan.shade700,
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: onSave,
                      child: const Text('Save'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Small sheet offered when a segment of the shown route is tapped:
/// "Split segment" starts editing with that segment selected.
Future<bool?> showSplitSegmentSheet(BuildContext context, String routeName) {
  return showModalBottomSheet<bool>(
    context: context,
    backgroundColor: Colors.grey[900],
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) => SafeArea(
      child: Column(
        key: const ValueKey('route-split-sheet'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
            child: Text(
              routeName,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              'Segment selected. Splitting adds a new point on it.',
              style: TextStyle(color: Colors.white60, fontSize: 12),
            ),
          ),
          ListTile(
            key: const ValueKey('route-split-segment'),
            leading: const Icon(Icons.call_split, color: Colors.cyanAccent),
            title: const Text(
              'Split segment',
              style: TextStyle(color: Colors.white),
            ),
            subtitle: const Text(
              'Then tap the map where the new point goes',
              style: TextStyle(color: Colors.white54, fontSize: 12),
            ),
            onTap: () => Navigator.pop(ctx, true),
          ),
          ListTile(
            key: const ValueKey('route-split-edit'),
            leading: const Icon(Icons.edit_outlined, color: Colors.white70),
            title: const Text(
              'Edit route',
              style: TextStyle(color: Colors.white),
            ),
            onTap: () => Navigator.pop(ctx, false),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}
