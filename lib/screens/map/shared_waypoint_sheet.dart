import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/waypoint_share_codec.dart';
import 'waypoint_editor_sheet.dart' show WaypointGlyph;
import 'waypoint_pin_renderer.dart' show kWaypointAccent;

/// What the user chose in the Shared Waypoint sheet.
enum SharedWaypointAction { save, directions, dismiss }

/// Preview of a waypoint opened from a share link. Nothing is saved unless
/// the user taps Save Waypoint.
class SharedWaypointSheet extends StatelessWidget {
  final SharedWaypoint waypoint;

  /// True when the user already has a pin at these coordinates.
  final bool alreadySaved;

  const SharedWaypointSheet({
    super.key,
    required this.waypoint,
    this.alreadySaved = false,
  });

  static Future<SharedWaypointAction> show(
    BuildContext context,
    SharedWaypoint waypoint, {
    bool alreadySaved = false,
  }) async {
    final result = await showModalBottomSheet<SharedWaypointAction>(
      context: context,
      backgroundColor: Colors.grey[900],
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) =>
          SharedWaypointSheet(waypoint: waypoint, alreadySaved: alreadySaved),
    );
    return result ?? SharedWaypointAction.dismiss;
  }

  @override
  Widget build(BuildContext context) {
    final coords =
        '${WaypointShareCodec.formatCoordinate(waypoint.latitude)}, '
        '${WaypointShareCodec.formatCoordinate(waypoint.longitude)}';
    final note = waypoint.note;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'SHARED WAYPOINT',
                style: TextStyle(
                  color: kWaypointAccent,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: kWaypointAccent,
                    ),
                    child: WaypointGlyph(type: waypoint.waypointType, size: 28),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          waypoint.displayName,
                          key: const Key('sharedWaypointName'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          waypoint.waypointType.label,
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: coords));
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    const SnackBar(content: Text('Coordinates copied')),
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.place, color: Colors.white54, size: 16),
                      const SizedBox(width: 6),
                      Text(
                        coords,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Icon(Icons.copy, color: Colors.white38, size: 14),
                    ],
                  ),
                ),
              ),
              if (note != null) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.grey[800],
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    note,
                    style: const TextStyle(color: Colors.white, fontSize: 15),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: FilledButton.icon(
                  key: const Key('sharedWaypointSave'),
                  style: FilledButton.styleFrom(
                    backgroundColor: kWaypointAccent,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: Colors.white12,
                    disabledForegroundColor: Colors.white54,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: Icon(
                    alreadySaved ? Icons.check : Icons.add_location_alt,
                  ),
                  label: Text(
                    alreadySaved
                        ? 'Already in Your Waypoints'
                        : 'Save Waypoint',
                  ),
                  onPressed: alreadySaved
                      ? null
                      : () => Navigator.pop(context, SharedWaypointAction.save),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.green,
                        side: BorderSide(
                          color: Colors.green.withValues(alpha: 0.4),
                        ),
                        minimumSize: const Size.fromHeight(46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(Icons.directions, size: 20),
                      label: const Text('Directions'),
                      onPressed: () => Navigator.pop(
                        context,
                        SharedWaypointAction.directions,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('sharedWaypointDismiss'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white70,
                        side: const BorderSide(color: Colors.white24),
                        minimumSize: const Size.fromHeight(46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () =>
                          Navigator.pop(context, SharedWaypointAction.dismiss),
                      child: const Text('Dismiss'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
