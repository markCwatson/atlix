import 'package:flutter/material.dart';

import '../../blocs/units_cubit.dart';
import '../../models/gpx_route.dart';
import '../../services/gpx/route_math.dart';
import '../gpx/elevation_profile_chart.dart';

/// Opens a bottom sheet showing real distance, elevation gain/loss, min/max
/// elevation, and an interactive elevation profile chart for a stand's walk-in
/// route.
Future<void> showStandRouteDetailSheet(
  BuildContext context, {
  required GpxRoute route,
  required RouteProfile? profile,
  bool loadingElevation = false,
  VoidCallback? onFocusRoute,
  VoidCallback? onEditRoute,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFF16181D),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => StandRouteDetailSheet(
      route: route,
      profile: profile,
      loadingElevation: loadingElevation,
      onFocusRoute: onFocusRoute == null
          ? null
          : () {
              Navigator.of(ctx).pop();
              onFocusRoute();
            },
      onEditRoute: onEditRoute == null
          ? null
          : () {
              Navigator.of(ctx).pop();
              onEditRoute();
            },
    ),
  );
}

class StandRouteDetailSheet extends StatelessWidget {
  final GpxRoute route;
  final RouteProfile? profile;
  final bool loadingElevation;
  final VoidCallback? onFocusRoute;
  final VoidCallback? onEditRoute;

  const StandRouteDetailSheet({
    super.key,
    required this.route,
    required this.profile,
    this.loadingElevation = false,
    this.onFocusRoute,
    this.onEditRoute,
  });

  @override
  Widget build(BuildContext context) {
    final units = context.units;
    final effective = profile ?? RouteProfile.fromRoute(route);
    final hasElev = effective.hasElevation;

    return SafeArea(
      child: Padding(
        key: const ValueKey('stand-route-detail-sheet'),
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Row(
              children: [
                const Icon(Icons.route, color: Colors.amberAccent, size: 22),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    route.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close, color: Colors.white70, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                _StatTile(
                  key: const ValueKey('stand-route-stat-distance'),
                  icon: Icons.straighten,
                  label: 'Distance',
                  value: units.distance(effective.totalDistanceMeters),
                ),
                if (hasElev) ...[
                  _StatTile(
                    key: const ValueKey('stand-route-stat-gain'),
                    icon: Icons.trending_up,
                    iconColor: Colors.greenAccent,
                    label: 'Gain',
                    value: '+${units.elevation(effective.elevationGainMeters)}',
                  ),
                  _StatTile(
                    key: const ValueKey('stand-route-stat-loss'),
                    icon: Icons.trending_down,
                    iconColor: Colors.orangeAccent,
                    label: 'Loss',
                    value: '-${units.elevation(effective.elevationLossMeters)}',
                  ),
                  if (effective.minElevationMeters != null &&
                      effective.maxElevationMeters != null)
                    _StatTile(
                      key: const ValueKey('stand-route-stat-range'),
                      icon: Icons.terrain,
                      iconColor: Colors.lightBlueAccent,
                      label: 'Elevation',
                      value:
                          '${units.elevation(effective.minElevationMeters!)} – ${units.elevation(effective.maxElevationMeters!)}',
                    ),
                ],
              ],
            ),
            const SizedBox(height: 14),
            if (loadingElevation && !hasElev)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Row(
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.amberAccent,
                      ),
                    ),
                    SizedBox(width: 10),
                    Text(
                      'Loading elevation profile…',
                      style: TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                  ],
                ),
              )
            else if (hasElev)
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white12),
                ),
                child: ElevationProfileChart(
                  key: const ValueKey('stand-route-elevation-chart'),
                  profile: effective,
                  height: 110,
                ),
              )
            else
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Text(
                  'Elevation data unavailable offline for this route.',
                  key: ValueKey('stand-route-no-elevation'),
                  style: TextStyle(color: Colors.white54, fontSize: 12.5),
                ),
              ),
            if (onFocusRoute != null || onEditRoute != null) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  if (onFocusRoute != null)
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const ValueKey('stand-route-focus'),
                        onPressed: onFocusRoute,
                        icon: const Icon(Icons.center_focus_strong, size: 17),
                        label: const Text('Focus Route'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.amberAccent,
                          side: const BorderSide(color: Colors.white24),
                        ),
                      ),
                    ),
                  if (onFocusRoute != null && onEditRoute != null)
                    const SizedBox(width: 10),
                  if (onEditRoute != null)
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const ValueKey('stand-route-edit'),
                        onPressed: onEditRoute,
                        icon: const Icon(Icons.edit_outlined, size: 17),
                        label: const Text('Edit Route'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white24),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;

  const _StatTile({
    super.key,
    required this.icon,
    this.iconColor = Colors.white70,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: iconColor),
          const SizedBox(width: 6),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: const TextStyle(color: Colors.white54, fontSize: 10.5),
              ),
              Text(
                value,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
