import 'package:flutter/material.dart';

import '../services/ai_waypoint_service.dart';
import 'app_notification.dart';

/// App-bar action that starts placing an AI identification on the map.
///
/// It never saves anything itself: it hands off to the map, which asks the
/// user to pick the spot, and closes the result screens so the map is
/// showing when placement starts.
class DropPinButton extends StatelessWidget {
  /// Starts placement mode (see [AiWaypointService.beginPlaceTrack]).
  final AiPlacementStart Function() onStart;

  const DropPinButton({super.key, required this.onStart});

  void _start(BuildContext context) {
    final result = onStart();
    if (result == AiPlacementStart.started) {
      Navigator.of(context).popUntil((route) => route.isFirst);
      return;
    }
    AppNotification.error(
      context,
      result == AiPlacementStart.nothingIdentified
          ? 'Nothing identified to pin'
          : 'Open the map and try again.',
    );
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: const ValueKey('drop-pin'),
      tooltip: 'Add waypoint (pick spot on map)',
      onPressed: () => _start(context),
      icon: const Icon(Icons.add_location_alt, color: Colors.white),
    );
  }
}
