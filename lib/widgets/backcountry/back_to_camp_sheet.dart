import 'package:flutter/material.dart';

import '../../models/camp_target.dart';

/// What the user picked in the hike sheet's Back to Truck / Camp menu.
enum BackToCampAction { toggleHud, useHikeStart, useCurrentSpot, clear }

/// Small chooser opened from the hike control sheet.
class BackToCampSheet extends StatelessWidget {
  final CampTarget? target;
  final bool hudVisible;
  final bool hasHikeStart;

  const BackToCampSheet({
    super.key,
    required this.target,
    required this.hudVisible,
    required this.hasHikeStart,
  });

  static Future<BackToCampAction?> show(
    BuildContext context, {
    required CampTarget? target,
    required bool hudVisible,
    required bool hasHikeStart,
  }) => showModalBottomSheet<BackToCampAction>(
    context: context,
    backgroundColor: Colors.grey[850],
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) => BackToCampSheet(
      target: target,
      hudVisible: hudVisible,
      hasHikeStart: hasHikeStart,
    ),
  );

  @override
  Widget build(BuildContext context) {
    Widget tile(
      IconData icon,
      String label,
      BackToCampAction a, {
      Color color = Colors.white,
    }) => ListTile(
      leading: Icon(icon, color: color),
      title: Text(label, style: TextStyle(color: color)),
      onTap: () => Navigator.pop(context, a),
    );
    final t = target;
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (t != null)
            tile(
              hudVisible ? Icons.visibility_off : Icons.u_turn_left,
              hudVisible ? 'Hide guidance' : 'Back to ${t.label}',
              BackToCampAction.toggleHud,
              color: Colors.lightGreenAccent,
            ),
          if (hasHikeStart)
            tile(
              Icons.flag,
              'Set hike start as Truck',
              BackToCampAction.useHikeStart,
            ),
          tile(
            Icons.my_location,
            'Set my spot as Camp',
            BackToCampAction.useCurrentSpot,
          ),
          if (t != null)
            tile(
              Icons.clear,
              'Clear Truck / Camp',
              BackToCampAction.clear,
              color: Colors.white38,
            ),
        ],
      ),
    );
  }
}
