import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../blocs/units_cubit.dart';
import '../../services/gpx/route_math.dart';

/// Compact elevation-over-distance chart. Drag or tap to inspect a point;
/// [onScrub] reports the distance under the finger (null when released) so
/// the map can highlight it.
class ElevationProfileChart extends StatefulWidget {
  final RouteProfile profile;

  /// The user's distance along the route, drawn as a marker when set.
  final double? progressMeters;
  final ValueChanged<double?>? onScrub;
  final double height;

  const ElevationProfileChart({
    super.key,
    required this.profile,
    this.progressMeters,
    this.onScrub,
    this.height = 88,
  });

  @override
  State<ElevationProfileChart> createState() => _ElevationProfileChartState();
}

class _ElevationProfileChartState extends State<ElevationProfileChart> {
  double? _scrubMeters;

  void _scrubTo(Offset local, double width) {
    final total = widget.profile.totalDistanceMeters;
    if (total <= 0 || width <= 0) return;
    final d = (local.dx / width).clamp(0.0, 1.0) * total;
    setState(() => _scrubMeters = d);
    widget.onScrub?.call(d);
  }

  void _endScrub() {
    setState(() => _scrubMeters = null);
    widget.onScrub?.call(null);
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    if (!profile.hasElevation || profile.totalDistanceMeters <= 0) {
      return SizedBox(
        height: 32,
        child: Center(
          child: Text(
            profile.hasElevation
                ? 'Route too short for a profile'
                : 'No elevation data in this route',
            style: const TextStyle(color: Colors.white38, fontSize: 12),
          ),
        ),
      );
    }
    final scrub = _scrubMeters;
    final scrubEle = scrub != null ? profile.elevationAt(scrub) : null;
    final units = context.units;
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _scrubTo(d.localPosition, w),
          onTapUp: (_) => _endScrub(),
          onHorizontalDragStart: (d) => _scrubTo(d.localPosition, w),
          onHorizontalDragUpdate: (d) => _scrubTo(d.localPosition, w),
          onHorizontalDragEnd: (_) => _endScrub(),
          onHorizontalDragCancel: _endScrub,
          child: SizedBox(
            height: widget.height,
            width: w,
            child: Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: ElevationProfilePainter(
                      profile: profile,
                      progressMeters: widget.progressMeters,
                      scrubMeters: scrub,
                    ),
                  ),
                ),
                if (scrub != null)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black87,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          '${formatRouteDistance(scrub, units)}'
                          '${scrubEle != null ? '  •  ${formatRouteElevation(scrubEle, units)}' : ''}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Paints the profile area, the user's position and the scrub line.
class ElevationProfilePainter extends CustomPainter {
  final RouteProfile profile;
  final double? progressMeters;
  final double? scrubMeters;

  /// Points drawn at most; dense tracks are sampled down.
  static const maxSamples = 400;

  ElevationProfilePainter({
    required this.profile,
    this.progressMeters,
    this.scrubMeters,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final total = profile.totalDistanceMeters;
    final minE = profile.minElevationMeters;
    final maxE = profile.maxElevationMeters;
    if (total <= 0 || minE == null || maxE == null) return;

    // Keep at least 10 m of vertical range so flat routes stay flat.
    final range = math.max(10.0, maxE - minE);
    final lo = (minE + maxE) / 2 - range / 2;
    const topPad = 16.0, bottomPad = 2.0;
    final h = size.height - topPad - bottomPad;
    double x(double d) => d / total * size.width;
    double y(double e) => topPad + h - (e - lo) / range * h;

    final path = Path();
    var started = false;
    final n = math.min(maxSamples, math.max(2, profile.points.length));
    for (var i = 0; i < n; i++) {
      final d = total * i / (n - 1);
      final e = profile.elevationAt(d);
      if (e == null) continue;
      if (!started) {
        path.moveTo(x(d), y(e));
        started = true;
      } else {
        path.lineTo(x(d), y(e));
      }
    }
    if (!started) return;

    final fill = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.deepOrangeAccent.withAlpha(140),
            Colors.deepOrangeAccent.withAlpha(20),
          ],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.deepOrangeAccent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    void marker(double d, Color color) {
      final e = profile.elevationAt(d);
      final px = x(d);
      canvas.drawLine(
        Offset(px, topPad),
        Offset(px, size.height),
        Paint()
          ..color = color.withAlpha(160)
          ..strokeWidth = 1,
      );
      if (e != null) {
        canvas.drawCircle(Offset(px, y(e)), 4, Paint()..color = color);
      }
    }

    if (progressMeters != null) marker(progressMeters!, Colors.tealAccent);
    if (scrubMeters != null) marker(scrubMeters!, Colors.white);
  }

  @override
  bool shouldRepaint(ElevationProfilePainter old) =>
      old.profile != profile ||
      old.progressMeters != progressMeters ||
      old.scrubMeters != scrubMeters;
}
