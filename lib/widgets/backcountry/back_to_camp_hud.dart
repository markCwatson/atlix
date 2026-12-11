import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../blocs/units_cubit.dart';
import '../../models/camp_target.dart';
import '../../services/back_to_camp_math.dart';
import '../../services/pin_directions_math.dart';

/// Compact, dismissible banner guiding the user back to their Truck / Camp.
///
/// Values are pulled through getters and refreshed once a second, so the
/// banner stays live without the map screen rebuilding for it.
class BackToCampHud extends StatefulWidget {
  final CampTarget target;
  final LatLon? Function() position;

  /// Direction the phone (or the rotated map) faces, degrees; null = north up.
  final double? Function() facing;

  /// Recorded breadcrumbs of the active hike (oldest first), or empty.
  final List<LatLon> Function() breadcrumbs;
  final VoidCallback onClose;
  final VoidCallback? onTap;

  const BackToCampHud({
    super.key,
    required this.target,
    required this.position,
    required this.facing,
    required this.breadcrumbs,
    required this.onClose,
    this.onTap,
  });

  @override
  State<BackToCampHud> createState() => _BackToCampHudState();
}

class _BackToCampHudState extends State<BackToCampHud> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final units = context.units;
    final target = (lat: widget.target.latitude, lon: widget.target.longitude);
    final here = widget.position();
    String main;
    String? sub;
    double? arrow;
    if (here == null) {
      main = 'Waiting for GPS…';
    } else {
      final yards = BackToCampMath.distanceYards(here, target);
      final brg = BackToCampMath.bearing(here, target);
      main =
          '${PinDirectionsMath.formatDistance(yards, units)} · '
          '${PinDirectionsMath.formatBearing(brg)}';
      arrow = BackToCampMath.arrowRotationDegrees(brg, widget.facing());
      final g = BackToCampMath.reverseGuidance(
        crumbs: widget.breadcrumbs(),
        current: here,
        target: target,
      );
      if (yards < 15) {
        sub = "You're there";
      } else if (g != null) {
        sub = g.isOffTrack
            ? 'Off trail ${PinDirectionsMath.formatDistance(g.offTrackYards, units)}'
                  ' · rejoin ${PinDirectionsMath.cardinal(g.nextBearing)}'
            : 'Trail ${PinDirectionsMath.formatDistance(g.trailYards, units)}'
                  ' · next ${PinDirectionsMath.cardinal(g.nextBearing)}';
      }
    }

    return Material(
      color: Colors.black87,
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Transform.rotate(
                angle: (arrow ?? 0) * math.pi / 180,
                child: Icon(
                  Icons.navigation,
                  size: 22,
                  color: arrow == null
                      ? Colors.white24
                      : Colors.lightGreenAccent,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${widget.target.kind.label}  $main',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (sub != null)
                      Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 11,
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                icon: const Icon(Icons.close, size: 16, color: Colors.white54),
                tooltip: 'Hide',
                onPressed: widget.onClose,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
