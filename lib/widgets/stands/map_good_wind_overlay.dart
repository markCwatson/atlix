import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../map_hud_layout.dart';
import '../map_menu_layers.dart';

import '../../services/stand_wind_service.dart';

/// Translucent 8-sector compass overlay drawn directly over the live map
/// around a hunting stand marker so the hunter can pick good wind directions
/// (wind blowing FROM) while looking at the surrounding terrain.
class MapGoodWindOverlay extends StatelessWidget {
  final String standName;

  /// Screen position of the stand marker, or null to centre on the viewport.
  final Offset? standCenter;

  /// Map camera bearing in degrees clockwise from North. The compass rotates
  /// counter-clockwise by this amount so N always aligns with true map North.
  final double mapBearingDeg;

  /// Currently selected 8-point wind directions (wind FROM).
  final List<String> selected;

  /// Optional current wind direction in degrees (wind FROM), drawn as an
  /// amber marker on the outer rim.
  final double? currentWindDirectionDeg;

  /// Optional top offset for the instruction banner (e.g. to clear the map's
  /// top compass/GPS/weather bar). Defaults to `MediaQuery.padding.top + 12`.
  final double? topBannerOffset;

  /// Bottom inset of the summary bar. Defaults to above the map menu buttons.
  final double? bottomOffset;

  final ValueChanged<List<String>> onChanged;
  final VoidCallback onCancel;
  final VoidCallback onDone;

  /// Outer radius of the 8-sector ring in logical pixels.
  static const double ringRadius = 136.0;

  /// Inner clear hub radius (leaves the stand pin visible at the centre).
  static const double hubRadius = 30.0;

  const MapGoodWindOverlay({
    super.key,
    required this.standName,
    required this.selected,
    required this.onChanged,
    required this.onCancel,
    required this.onDone,
    this.standCenter,
    this.mapBearingDeg = 0,
    this.currentWindDirectionDeg,
    this.topBannerOffset,
    this.bottomOffset,
  });

  List<String> get _active => StandWindService.normalizeGoodWinds(selected);

  void _toggle(String dir) {
    final next = {..._active};
    if (!next.remove(dir)) next.add(dir);
    onChanged(StandWindService.normalizeGoodWinds(next));
  }

  /// Compass direction of the sector under [local] inside a [size] square
  /// centered on the stand, accounting for [mapBearingDeg]. Returns null for
  /// taps inside the centre hub or outside the ring.
  static String? directionAt(
    Offset local,
    Size size, {
    double mapBearingDeg = 0,
  }) {
    final center = Offset(size.width / 2, size.height / 2);
    final v = local - center;
    final r = v.distance;
    final outer = math.min(size.width, size.height) / 2;
    final inner = outer * (hubRadius / ringRadius);
    if (r < inner || r > outer) return null;
    final screenBearing = (math.atan2(v.dx, -v.dy) * 180 / math.pi + 360) % 360;
    final mapBearing = (screenBearing + mapBearingDeg % 360 + 360) % 360;
    return StandWindService.compassForDeg(mapBearing);
  }

  @override
  Widget build(BuildContext context) {
    final active = _active;
    final activeSet = active.toSet();
    final media = MediaQuery.of(context);
    final topInset = media.padding.top;
    const diameter = ringRadius * 2;
    const ringSize = Size.square(diameter);
    final center =
        standCenter ??
        Offset(media.size.width / 2, media.size.height / 2 - 20);
    final labelRadius = (hubRadius + ringRadius) * 0.56;

    return Stack(
      children: [
        // Interactive 8-sector compass ring centered on the stand marker.
        Positioned(
          left: center.dx - ringRadius,
          top: center.dy - ringRadius,
          width: diameter,
          height: diameter,
          child: GestureDetector(
            key: const ValueKey('map-good-wind-ring'),
            behavior: HitTestBehavior.translucent,
            onTapUp: (d) {
              final dir = directionAt(
                d.localPosition,
                ringSize,
                mapBearingDeg: mapBearingDeg,
              );
              if (dir != null) _toggle(dir);
            },
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                CustomPaint(
                  size: ringSize,
                  painter: _MapWindSectorPainter(
                    selected: activeSet,
                    mapBearingDeg: mapBearingDeg,
                    currentWindDirectionDeg: currentWindDirectionDeg,
                  ),
                ),
                for (final dir in StandWindService.compassDirections)
                  _buildSectorTarget(
                    dir: dir,
                    isSelected: activeSet.contains(dir),
                    labelRadius: labelRadius,
                  ),
              ],
            ),
          ),
        ),

        // Top instruction banner.
        Positioned(
          top: topBannerOffset ?? (topInset + 12),
          left: 16,
          right: 16,
          child: Material(
            color: const Color(0xE6181A1F),
            borderRadius: BorderRadius.circular(14),
            elevation: 6,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  const Icon(Icons.air, color: Colors.greenAccent, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Good Winds · $standName',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          'Tap sectors where wind blows FROM (scent drifts opposite)',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),

        // Bottom summary + Clear / Cancel / Done bar.
        Positioned(
          left: 16,
          right: 16,
          bottom: bottomOffset ?? bottomCardAboveButtons(media.padding),
          child: MapMenuCard(child: Material(
            color: const Color(0xF0181A1F),
            borderRadius: BorderRadius.circular(16),
            elevation: 8,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          active.isEmpty
                              ? 'No good winds selected'
                              : 'Good winds: ${active.join(', ')}',
                          key: const ValueKey('map-good-wind-summary'),
                          style: TextStyle(
                            color: active.isEmpty
                                ? Colors.white60
                                : Colors.greenAccent,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (active.isNotEmpty)
                        TextButton(
                          key: const ValueKey('map-good-wind-clear'),
                          onPressed: () => onChanged(const []),
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white70,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(0, 32),
                          ),
                          child: const Text('Clear'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          key: const ValueKey('map-good-wind-cancel'),
                          onPressed: onCancel,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white30),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: const Text('Cancel'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: ElevatedButton.icon(
                          key: const ValueKey('map-good-wind-done'),
                          onPressed: onDone,
                          icon: const Icon(Icons.check, size: 18),
                          label: const Text('Done'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF4CAF50),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          )),
        ),
      ],
    );
  }

  Widget _buildSectorTarget({
    required String dir,
    required bool isSelected,
    required double labelRadius,
  }) {
    final deg = StandWindService.directionDegrees[dir]!;
    final rad = (deg - mapBearingDeg - 90) * math.pi / 180;
    const hitSize = 48.0;
    final x = ringRadius + math.cos(rad) * labelRadius - hitSize / 2;
    final y = ringRadius + math.sin(rad) * labelRadius - hitSize / 2;
    return Positioned(
      left: x,
      top: y,
      width: hitSize,
      height: hitSize,
      child: Semantics(
        key: ValueKey('map-good-wind-$dir'),
        button: true,
        selected: isSelected,
        label: '$dir wind${isSelected ? ', selected' : ''}',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _toggle(dir),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _MapWindSectorPainter extends CustomPainter {
  final Set<String> selected;
  final double mapBearingDeg;
  final double? currentWindDirectionDeg;

  _MapWindSectorPainter({
    required this.selected,
    required this.mapBearingDeg,
    this.currentWindDirectionDeg,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outer = math.min(size.width, size.height) / 2;
    final inner = outer * (MapGoodWindOverlay.hubRadius / MapGoodWindOverlay.ringRadius);
    final outerRect = Rect.fromCircle(center: center, radius: outer);
    final innerRect = Rect.fromCircle(center: center, radius: inner);
    const sweep = math.pi / 4; // 45 deg per sector

    for (final dir in StandWindService.compassDirections) {
      final deg = StandWindService.directionDegrees[dir]!;
      final startAngle = (deg - mapBearingDeg - 90 - 22.5) * math.pi / 180;
      final midAngle = (deg - mapBearingDeg - 90) * math.pi / 180;
      final isSel = selected.contains(dir);

      final wedge = Path()
        ..arcTo(outerRect, startAngle, sweep, false)
        ..arcTo(innerRect, startAngle + sweep, -sweep, false)
        ..close();

      final fill = Paint()
        ..style = PaintingStyle.fill
        ..color = isSel
            ? const Color(0xFF4CAF50).withValues(alpha: 0.42)
            : Colors.black.withValues(alpha: 0.24);
      canvas.drawPath(wedge, fill);

      final border = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = isSel ? 2.2 : 1.1
        ..color = isSel
            ? const Color(0xFF81C784)
            : Colors.white.withValues(alpha: 0.50);
      canvas.drawPath(wedge, border);

      // Draw subtle inward wind chevron on selected sectors to reinforce
      // "wind blowing FROM this direction toward the stand".
      if (isSel) {
        final tipR = inner + 16;
        final baseR = tipR + 10;
        final tip = Offset(
          center.dx + math.cos(midAngle) * tipR,
          center.dy + math.sin(midAngle) * tipR,
        );
        final left = Offset(
          center.dx + math.cos(midAngle - 0.08) * baseR,
          center.dy + math.sin(midAngle - 0.08) * baseR,
        );
        final right = Offset(
          center.dx + math.cos(midAngle + 0.08) * baseR,
          center.dy + math.sin(midAngle + 0.08) * baseR,
        );
        final chevron = Path()
          ..moveTo(left.dx, left.dy)
          ..lineTo(tip.dx, tip.dy)
          ..lineTo(right.dx, right.dy);
        canvas.drawPath(
          chevron,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..color = Colors.white.withValues(alpha: 0.9),
        );
      }

      // Compass direction label.
      final labelR = inner + (outer - inner) * 0.62;
      final lx = center.dx + math.cos(midAngle) * labelR;
      final ly = center.dy + math.sin(midAngle) * labelR;
      final tp = TextPainter(
        text: TextSpan(
          text: dir,
          style: TextStyle(
            color: Colors.white,
            fontSize: dir.length == 1 ? 15 : 13,
            fontWeight: isSel ? FontWeight.w800 : FontWeight.w600,
            shadows: const [
              Shadow(color: Colors.black87, blurRadius: 4),
            ],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(lx - tp.width / 2, ly - tp.height / 2));
    }

    // Crisp outer and inner rings.
    canvas.drawCircle(
      center,
      outer,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = Colors.white.withValues(alpha: 0.65),
    );
    canvas.drawCircle(
      center,
      inner,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = Colors.white.withValues(alpha: 0.75),
    );

    // Current wind marker on outer rim (amber inward triangle).
    final wind = currentWindDirectionDeg;
    if (wind != null) {
      final rad = (wind - mapBearingDeg - 90) * math.pi / 180;
      final tip = Offset(
        center.dx + math.cos(rad) * (outer - 10),
        center.dy + math.sin(rad) * (outer - 10),
      );
      final left = Offset(
        center.dx + math.cos(rad - 0.09) * (outer + 6),
        center.dy + math.sin(rad - 0.09) * (outer + 6),
      );
      final right = Offset(
        center.dx + math.cos(rad + 0.09) * (outer + 6),
        center.dy + math.sin(rad + 0.09) * (outer + 6),
      );
      final marker = Path()
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(left.dx, left.dy)
        ..lineTo(right.dx, right.dy)
        ..close();
      canvas.drawPath(marker, Paint()..color = Colors.amberAccent);
      canvas.drawPath(
        marker,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = Colors.black87,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MapWindSectorPainter old) =>
      old.mapBearingDeg != mapBearingDeg ||
      old.currentWindDirectionDeg != currentWindDirectionDeg ||
      old.selected.length != selected.length ||
      !old.selected.containsAll(selected);
}
