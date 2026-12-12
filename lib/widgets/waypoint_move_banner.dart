import 'package:flutter/material.dart';

import '../screens/map/waypoint_pin_renderer.dart' show kWaypointAccent;
import '../services/poi_move_controller.dart';
import '../blocs/units_cubit.dart';

/// Card shown over the map while a waypoint is being moved: what to do, the
/// live coordinates / distance moved, and Cancel / Save. The pin itself is
/// moved on the map by dragging it or tapping a new spot.
class WaypointMoveBanner extends StatelessWidget {
  final PoiMoveController controller;
  final VoidCallback onSave;
  final VoidCallback onCancel;

  const WaypointMoveBanner({
    super.key,
    required this.controller,
    required this.onSave,
    required this.onCancel,
  });

  /// Instruction line under the title.
  static const String hint = 'Drag the pin or tap the map to place it';

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = controller;
        if (!c.active) return const SizedBox.shrink();
        final moved = c.hasMoved;
        return Material(
          key: const ValueKey('move-banner'),
          color: Colors.black87,
          elevation: 4,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.open_with,
                      color: kWaypointAccent,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Move "${c.name}"',
                        key: const ValueKey('move-title'),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                const Text(
                  hint,
                  style: TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 2),
                Text(
                  moved
                      ? '${c.latitude.toStringAsFixed(5)}, '
                            '${c.longitude.toStringAsFixed(5)} · moved '
                            '${context.units.distance(c.movedMeters)}'
                      : '${c.latitude.toStringAsFixed(5)}, '
                            '${c.longitude.toStringAsFixed(5)}',
                  key: const ValueKey('move-coords'),
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      key: const ValueKey('move-cancel'),
                      onPressed: onCancel,
                      child: const Text(
                        'Cancel',
                        style: TextStyle(color: Colors.white54),
                      ),
                    ),
                    const SizedBox(width: 4),
                    FilledButton(
                      key: const ValueKey('move-save'),
                      style: FilledButton.styleFrom(
                        backgroundColor: kWaypointAccent,
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: moved ? onSave : null,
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
