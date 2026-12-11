import 'package:flutter/material.dart';

import '../../models/camp_target.dart';
import 'sky_weather_card.dart';

/// Backcountry extras tucked into the waypoint detail sheet: a collapsible
/// sun/moon/tonight card plus two compact actions.
class PinBackcountrySection extends StatelessWidget {
  final double latitude;
  final double longitude;

  /// Kind if this pin is the current Back-to point, else null.
  final CampTargetKind? activeKind;
  final ValueChanged<CampTargetKind> onSetTarget;
  final VoidCallback onShareTripPlan;

  /// Opens the full Location Weather sheet for this pin.
  final VoidCallback? onFullForecast;

  const PinBackcountrySection({
    super.key,
    required this.latitude,
    required this.longitude,
    required this.activeKind,
    required this.onSetTarget,
    required this.onShareTripPlan,
    this.onFullForecast,
  });

  Future<void> _chooseKind(BuildContext context) async {
    final kind = await showModalBottomSheet<CampTargetKind>(
      context: context,
      backgroundColor: Colors.grey[850],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final k in CampTargetKind.values)
              ListTile(
                leading: Icon(
                  k == CampTargetKind.truck
                      ? Icons.directions_car
                      : Icons.holiday_village,
                  color: Colors.lightGreenAccent,
                ),
                title: Text(
                  'Set as ${k.label}',
                  style: const TextStyle(color: Colors.white),
                ),
                onTap: () => Navigator.pop(c, k),
              ),
          ],
        ),
      ),
    );
    if (kind != null) onSetTarget(kind);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SkyWeatherCard(
          latitude: latitude,
          longitude: longitude,
          onFullForecast: onFullForecast,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _SmallAction(
                icon: Icons.u_turn_left,
                label: activeKind != null
                    ? 'Back to ${activeKind!.label}'
                    : 'Truck / Camp',
                color: Colors.lightGreenAccent,
                onTap: activeKind != null
                    ? () => onSetTarget(activeKind!)
                    : () => _chooseKind(context),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _SmallAction(
                icon: Icons.ios_share,
                label: 'Share Trip Plan',
                color: Colors.amber,
                onTap: onShareTripPlan,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SmallAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _SmallAction({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 44,
    child: ElevatedButton.icon(
      style: ElevatedButton.styleFrom(
        backgroundColor: color.withValues(alpha: 0.15),
        foregroundColor: color,
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: color.withValues(alpha: 0.3)),
        ),
      ),
      icon: Icon(icon, size: 18),
      label: FittedBox(child: Text(label)),
      onPressed: onTap,
    ),
  );
}
