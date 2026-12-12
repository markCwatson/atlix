import 'package:flutter/material.dart';

import '../services/ai_placement_controller.dart';

/// Banner shown over the map while the user picks where an identification's
/// waypoint goes. Tapping the map sets (and moves) the preview pin; nothing
/// is saved until [onConfirm].
class AiPlacementBanner extends StatelessWidget {
  final AiPlacementController controller;

  /// Sets the pin at the user's current position (still needs a confirm).
  final VoidCallback onUseMyLocation;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  const AiPlacementBanner({
    super.key,
    required this.controller,
    required this.onUseMyLocation,
    required this.onConfirm,
    required this.onCancel,
  });

  /// Instruction text for the current placement state.
  static String messageFor(String label, {required bool hasSpot}) => hasSpot
      ? 'Tap the map to move "$label"'
      : 'Tap the map to place "$label"';

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final request = controller.request;
        if (request == null) return const SizedBox.shrink();
        final hasSpot = controller.hasSpot;
        return Material(
          key: const ValueKey('ai-place-banner'),
          color: Colors.black87,
          elevation: 4,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 4, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.add_location_alt,
                      color: Colors.tealAccent,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        messageFor(request.label, hasSpot: hasSpot),
                        key: const ValueKey('ai-place-message'),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('ai-place-cancel'),
                      tooltip: 'Cancel',
                      onPressed: onCancel,
                      icon: const Icon(Icons.close, color: Colors.white70),
                      iconSize: 18,
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      OutlinedButton.icon(
                        key: const ValueKey('ai-place-my-location'),
                        onPressed: onUseMyLocation,
                        icon: const Icon(Icons.my_location, size: 16),
                        label: const Text('My location'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        key: const ValueKey('ai-place-confirm'),
                        onPressed: hasSpot ? onConfirm : null,
                        icon: const Icon(Icons.check, size: 16),
                        label: const Text('Place here'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
