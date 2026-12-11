import 'package:flutter/material.dart';

/// Compact "From:" strip shown on the Target Solution and Pattern cards.
///
/// Tells the user whether the shot was computed from their current location
/// or from a custom shooter point, and offers one-tap actions to change that:
/// set the shooter, move the target, swap the two, or go back to GPS.
class ShooterOriginBar extends StatelessWidget {
  /// True when the shot was computed from a user-picked shooter point.
  final bool customOrigin;

  /// Pick a new shooter point on the map.
  final VoidCallback? onSetShooter;

  /// Pick a new target point on the map (keeps the shooter).
  final VoidCallback? onMoveTarget;

  /// Swap shooter and target (shoot back the other way).
  final VoidCallback? onSwap;

  /// Go back to the current GPS location. Only shown for a custom origin.
  final VoidCallback? onUseGps;

  const ShooterOriginBar({
    super.key,
    required this.customOrigin,
    this.onSetShooter,
    this.onMoveTarget,
    this.onSwap,
    this.onUseGps,
  });

  static const _accent = Colors.tealAccent;

  @override
  Widget build(BuildContext context) {
    final hasActions =
        onSetShooter != null ||
        onMoveTarget != null ||
        onSwap != null ||
        (customOrigin && onUseGps != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              customOrigin ? Icons.person_pin_circle : Icons.my_location,
              size: 16,
              color: customOrigin ? _accent : Colors.white54,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                customOrigin
                    ? 'From: custom shooter point'
                    : 'From: your current location',
                key: const Key('shooter-origin-label'),
                style: TextStyle(
                  color: customOrigin ? _accent : Colors.white54,
                  fontSize: 13,
                  fontWeight: customOrigin
                      ? FontWeight.w600
                      : FontWeight.normal,
                ),
              ),
            ),
          ],
        ),
        if (hasActions) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              if (onSetShooter != null)
                _action(
                  const Key('set-shooter-button'),
                  Icons.person_pin_circle_outlined,
                  'Set shooter',
                  onSetShooter!,
                ),
              if (onMoveTarget != null)
                _action(
                  const Key('move-target-button'),
                  Icons.gps_fixed,
                  'Move target',
                  onMoveTarget!,
                ),
              if (onSwap != null)
                _action(
                  const Key('swap-button'),
                  Icons.swap_horiz,
                  'Swap',
                  onSwap!,
                ),
              if (customOrigin && onUseGps != null)
                _action(
                  const Key('use-gps-button'),
                  Icons.my_location,
                  'Use GPS',
                  onUseGps!,
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _action(Key key, IconData icon, String label, VoidCallback onTap) {
    return OutlinedButton.icon(
      key: key,
      onPressed: onTap,
      icon: Icon(icon, size: 16),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        foregroundColor: _accent,
        side: const BorderSide(color: Colors.white24),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
        minimumSize: const Size(0, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: const TextStyle(fontSize: 12),
      ),
    );
  }
}
