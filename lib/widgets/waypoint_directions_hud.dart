import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../blocs/units_cubit.dart';
import '../blocs/waypoint_directions_cubit.dart';
import '../services/car/car_directions.dart';
import '../services/waypoint_directions_service.dart';

/// In-app turn-by-turn & off-road waypoint directions HUD displayed over the
/// map. Provides live maneuver countdown, trip ETA/distance, Drive/Walk mode
/// toggle, expandable step list, and a secondary button to open Apple or
/// Google Maps if desired.
class WaypointDirectionsHud extends StatefulWidget {
  final WaypointDirectionsState state;
  final ({double lat, double lon})? Function() position;
  final double? Function() facing;
  final ValueChanged<WaypointTravelMode> onSwitchMode;
  final VoidCallback onToggleSteps;
  final VoidCallback onOpenExternalMaps;
  final VoidCallback onClose;
  final void Function(double lat, double lon)? onPositionTick;

  const WaypointDirectionsHud({
    super.key,
    required this.state,
    required this.position,
    required this.facing,
    required this.onSwitchMode,
    required this.onToggleSteps,
    required this.onOpenExternalMaps,
    required this.onClose,
    this.onPositionTick,
  });

  @override
  State<WaypointDirectionsHud> createState() => _WaypointDirectionsHudState();
}

class _WaypointDirectionsHudState extends State<WaypointDirectionsHud> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final pos = widget.position();
      if (pos != null) widget.onPositionTick?.call(pos.lat, pos.lon);
      setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  IconData _maneuverIcon(String symbol) {
    switch (symbol) {
      case 'left':
        return Icons.turn_left;
      case 'right':
        return Icons.turn_right;
      case 'slight_left':
        return Icons.turn_slight_left;
      case 'slight_right':
        return Icons.turn_slight_right;
      case 'sharp_left':
        return Icons.turn_sharp_left;
      case 'sharp_right':
        return Icons.turn_sharp_right;
      case 'uturn':
        return Icons.u_turn_left;
      case 'roundabout':
        return Icons.roundabout_right;
      case 'arrive':
        return Icons.sports_score;
      default:
        return Icons.straight;
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    if (!s.active) return const SizedBox.shrink();

    final units = context.units;
    final pos = widget.position();
    final facing = widget.facing();
    final route = s.route;
    final targetName = s.targetName ?? 'Waypoint';

    WaypointGuidanceSnapshot? guidance;
    if (route != null && pos != null) {
      guidance = computeWaypointGuidance(
        route: route,
        hereLat: pos.lat,
        hereLon: pos.lon,
        currentStepIndex: s.stepIndex,
        pastRoadEnd: s.pastRoadEnd,
        units: units,
      );
    }

    final isArrived = guidance?.phase == WaypointGuidancePhase.arrived;
    final isOffRoad = guidance?.phase == WaypointGuidancePhase.offRoad;
    final rerouting = s.rerouteStatus != WaypointRerouteStatus.none;
    final primaryText = s.loading
        ? 'Routing to $targetName…'
        : s.rerouteStatus == WaypointRerouteStatus.recalculating
        ? 'Recalculating…'
        : s.rerouteStatus == WaypointRerouteStatus.failed
        ? "Couldn't recalculate, retrying"
        : (guidance?.instruction ?? 'Directions to $targetName');

    final remDist = guidance?.remainingDistanceMeters ?? route?.distanceMeters;
    final remSec = guidance?.remainingSeconds ?? route?.durationSeconds;
    final stepDist = guidance?.stepDistanceMeters;

    final accent = isArrived
        ? Colors.greenAccent
        : isOffRoad
        ? Colors.amberAccent
        : Colors.lightBlueAccent;

    Widget leadingIcon;
    if (s.loading ||
        s.rerouteStatus == WaypointRerouteStatus.recalculating) {
      leadingIcon = const SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(
          strokeWidth: 2.5,
          color: Colors.lightBlueAccent,
        ),
      );
    } else if (s.rerouteStatus == WaypointRerouteStatus.failed) {
      leadingIcon = const Icon(
        Icons.sync_problem,
        color: Colors.amberAccent,
        size: 28,
      );
    } else if (guidance?.symbol == 'compass' && guidance?.bearingDeg != null) {
      final rel = facing != null
          ? (guidance!.bearingDeg! - facing + 360) % 360
          : guidance!.bearingDeg!;
      leadingIcon = Transform.rotate(
        angle: rel * math.pi / 180,
        child: Icon(Icons.navigation, color: accent, size: 28),
      );
    } else {
      leadingIcon = Icon(
        _maneuverIcon(guidance?.symbol ?? 'straight'),
        color: accent,
        size: 28,
      );
    }

    final maneuvers = route?.maneuvers ?? const <CarManeuver>[];
    final hasSteps = maneuvers.isNotEmpty && !isOffRoad && !isArrived;

    return Material(
      key: const ValueKey('waypoint-directions-hud'),
      color: const Color(0xEC161B22),
      elevation: 6,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white12),
        ),
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Primary maneuver banner row
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: accent.withAlpha(30),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  alignment: Alignment.center,
                  child: leadingIcon,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!s.loading &&
                          !rerouting &&
                          !isArrived &&
                          !isOffRoad &&
                          stepDist != null &&
                          stepDist > 0)
                        Text(
                          'In ${units.distance(stepDist)}',
                          style: TextStyle(
                            color: accent,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      Text(
                        primaryText,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          height: 1.2,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: const ValueKey('waypoint-directions-close'),
                  tooltip: 'End directions',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close, color: Colors.white70, size: 20),
                  onPressed: widget.onClose,
                ),
              ],
            ),

            // Summary row: destination, remaining distance, duration, ETA
            if (!s.loading && remDist != null) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    targetName,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (!isArrived) ...[
                    const Text('·', style: TextStyle(color: Colors.white38)),
                    Text(
                      units.distance(remDist),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (remSec != null && remSec > 0) ...[
                      const Text('·', style: TextStyle(color: Colors.white38)),
                      Text(
                        formatDirectionsDuration(remSec),
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                      const Text('·', style: TextStyle(color: Colors.white38)),
                      Text(
                        'ETA ${formatDirectionsEta(DateTime.now(), remSec)}',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                  if (route != null &&
                      route.hasOffRoadLeg &&
                      !isOffRoad &&
                      !isArrived)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.amber.withAlpha(35),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '+ ${units.distance(route.offRoadMeters)} off-road',
                        style: const TextStyle(
                          color: Colors.amberAccent,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  if (route?.fallbackReason != null)
                    Text(
                      route!.fallbackReason!,
                      style: const TextStyle(
                        color: Colors.amberAccent,
                        fontSize: 11,
                      ),
                    ),
                ],
              ),
            ],

            // Mode toggle + Steps + External Apple/Google Maps handoff
            const SizedBox(height: 8),
            Row(
              children: [
                _modeChip(
                  mode: WaypointTravelMode.driving,
                  icon: Icons.directions_car,
                  selected: s.mode == WaypointTravelMode.driving,
                ),
                const SizedBox(width: 6),
                _modeChip(
                  mode: WaypointTravelMode.walking,
                  icon: Icons.directions_walk,
                  selected: s.mode == WaypointTravelMode.walking,
                ),
                const Spacer(),
                if (hasSteps)
                  TextButton.icon(
                    key: const ValueKey('waypoint-directions-steps-btn'),
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white70,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: widget.onToggleSteps,
                    icon: Icon(
                      s.stepsExpanded ? Icons.expand_less : Icons.list,
                      size: 16,
                    ),
                    label: Text(
                      s.stepsExpanded ? 'Hide' : 'Steps (${maneuvers.length})',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                const SizedBox(width: 4),
                TextButton.icon(
                  key: const ValueKey('waypoint-directions-external-maps'),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white60,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: widget.onOpenExternalMaps,
                  icon: const Icon(Icons.open_in_new, size: 14),
                  label: const Text('Maps', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),

            // Expandable turn-by-turn steps list
            if (s.stepsExpanded && hasSteps) ...[
              const Divider(color: Colors.white12, height: 14),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 180),
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  itemCount: maneuvers.length,
                  separatorBuilder: (_, _) =>
                      const Divider(color: Colors.white10, height: 8),
                  itemBuilder: (_, i) {
                    final m = maneuvers[i];
                    final activeStep = i == (guidance?.stepIndex ?? s.stepIndex);
                    final label = m.instruction.isNotEmpty
                        ? m.instruction
                        : (m.road.isNotEmpty ? m.road : 'Continue');
                    return Row(
                      children: [
                        Icon(
                          _maneuverIcon(m.symbol),
                          size: 16,
                          color: activeStep
                              ? Colors.lightBlueAccent
                              : Colors.white54,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: activeStep ? Colors.white : Colors.white70,
                              fontSize: 12,
                              fontWeight: activeStep
                                  ? FontWeight.w700
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                        if (m.distanceMeters > 0) ...[
                          const SizedBox(width: 8),
                          Text(
                            units.distance(m.distanceMeters),
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _modeChip({
    required WaypointTravelMode mode,
    required IconData icon,
    required bool selected,
  }) {
    return GestureDetector(
      key: ValueKey('waypoint-directions-mode-${mode.name}'),
      onTap: () => widget.onSwitchMode(mode),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: selected
              ? Colors.lightBlueAccent.withAlpha(45)
              : Colors.white10,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? Colors.lightBlueAccent : Colors.transparent,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 14,
              color: selected ? Colors.lightBlueAccent : Colors.white60,
            ),
            const SizedBox(width: 4),
            Text(
              mode.label,
              style: TextStyle(
                color: selected ? Colors.white : Colors.white70,
                fontSize: 12,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
