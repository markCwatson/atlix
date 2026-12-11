import 'package:flutter/material.dart';

import 'toolbar_sheets.dart';

/// Bottom sheet behind the map's "Shooter" button: choose where ballistics
/// are computed from.
class ShooterOriginSheet extends StatelessWidget {
  /// True when a custom shooter point is currently set.
  final bool customOrigin;

  /// Start picking a shooter point on the map.
  final VoidCallback onPickOnMap;

  /// Go back to the current GPS location.
  final VoidCallback onUseGps;

  const ShooterOriginSheet({
    super.key,
    required this.customOrigin,
    required this.onPickOnMap,
    required this.onUseGps,
  });

  @override
  Widget build(BuildContext context) {
    return ToolbarSheetScaffold(
      title: 'Shooter position',
      children: [
        Text(
          customOrigin
              ? 'Shots are calculated from your custom shooter point.'
              : 'Shots are calculated from your current location.',
          key: const Key('shooter-sheet-status'),
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white54, fontSize: 13),
        ),
        const SizedBox(height: 12),
        ListTile(
          key: const Key('shooter-sheet-pick'),
          leading: const Icon(
            Icons.person_pin_circle,
            color: Colors.tealAccent,
          ),
          title: const Text(
            'Pick shooter on map',
            style: TextStyle(color: Colors.white),
          ),
          subtitle: const Text(
            'Then long-press a target to calculate from there',
            style: TextStyle(color: Colors.white38, fontSize: 12),
          ),
          onTap: onPickOnMap,
        ),
        ListTile(
          key: const Key('shooter-sheet-use-gps'),
          enabled: customOrigin,
          leading: Icon(
            Icons.my_location,
            color: customOrigin ? Colors.orangeAccent : Colors.white24,
          ),
          title: Text(
            'Use my GPS location',
            style: TextStyle(
              color: customOrigin ? Colors.white : Colors.white38,
            ),
          ),
          onTap: customOrigin ? onUseGps : null,
        ),
      ],
    );
  }
}
