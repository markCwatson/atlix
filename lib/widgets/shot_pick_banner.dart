import 'package:flutter/material.dart';

import '../blocs/shooter_origin_cubit.dart';

/// Banner shown over the map while the user is choosing a shooter or target
/// point. Tapping (or long-pressing) the map completes the pick.
class ShotPickBanner extends StatelessWidget {
  final ShotPickMode mode;
  final VoidCallback onCancel;

  const ShotPickBanner({super.key, required this.mode, required this.onCancel});

  /// Instruction text for [mode].
  static String messageFor(ShotPickMode mode) => switch (mode) {
    ShotPickMode.shooter => 'Tap the map to set the shooter point',
    ShotPickMode.target => 'Tap the map to move the target',
    ShotPickMode.none => '',
  };

  @override
  Widget build(BuildContext context) {
    if (mode == ShotPickMode.none) return const SizedBox.shrink();
    return Material(
      key: const Key('shot-pick-banner'),
      color: Colors.black87,
      elevation: 4,
      borderRadius: BorderRadius.circular(24),
      child: Padding(
        padding: const EdgeInsets.only(left: 16, right: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              mode == ShotPickMode.shooter
                  ? Icons.person_pin_circle
                  : Icons.gps_fixed,
              color: Colors.tealAccent,
              size: 18,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                messageFor(mode),
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
            ),
            TextButton(
              key: const Key('shot-pick-cancel'),
              onPressed: onCancel,
              child: const Text(
                'Cancel',
                style: TextStyle(color: Colors.orangeAccent),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
