import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/stand_wind_service.dart';

/// Interactive compass rose for choosing a stand/blind's good wind
/// directions (meteorological wind FROM).
///
/// The rose is split into 8 wedge slices (N, NE, E, SE, S, SW, W, NW).
/// Tapping a slice toggles it; any number can be selected, and selected
/// slices fill green. When [currentWindDirectionDeg] is given, a marker on
/// the rim shows where the current wind comes from.
class GoodWindPicker extends StatelessWidget {
  final List<String> selected;
  final ValueChanged<List<String>> onChanged;

  /// Current wind direction in degrees (wind FROM), or null if unknown.
  final double? currentWindDirectionDeg;

  /// Diameter of the compass rose in logical pixels.
  static const double roseSize = 264.0;

  /// Side of each slice's accessibility target, in logical pixels.
  static const double sliceTargetSize = 48.0;

  const GoodWindPicker({
    super.key,
    required this.selected,
    required this.onChanged,
    this.currentWindDirectionDeg,
  });

  List<String> get _active => StandWindService.normalizeGoodWinds(selected);

  void _toggle(String dir) {
    final set = {..._active};
    if (!set.remove(dir)) set.add(dir);
    onChanged(StandWindService.normalizeGoodWinds(set));
  }

  /// Compass direction of the slice under [local], or null for the centre
  /// hub or outside the rose.
  static String? directionAt(Offset local, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final v = local - center;
    final r = v.distance;
    final outer = math.min(size.width, size.height) / 2;
    if (r < outer * _GoodWindRosePainter.hubFraction || r > outer) return null;
    final bearing = (math.atan2(v.dx, -v.dy) * 180 / math.pi + 360) % 360;
    return StandWindService.compassForDeg(bearing);
  }

  void _handleTap(TapUpDetails d, Size size) {
    final dir = directionAt(d.localPosition, size);
    if (dir != null) _toggle(dir);
  }

  @override
  Widget build(BuildContext context) {
    final active = _active.toSet();
    final wind = currentWindDirectionDeg;
    const size = Size.square(roseSize);
    final radius = roseSize / 2;
    final labelRadius = radius * _GoodWindRosePainter.labelFraction;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.air, color: Colors.orangeAccent, size: 16),
            const SizedBox(width: 6),
            const Expanded(
              child: Text(
                'Good Wind Directions (wind FROM)',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (active.isNotEmpty)
              TextButton(
                onPressed: () => onChanged(const []),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  'Clear',
                  style: TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          'Tap the compass slices for winds safe to hunt this stand. '
          'Scent blows the opposite way.',
          style: TextStyle(color: Colors.white54, fontSize: 11.5),
        ),
        const SizedBox(height: 10),
        Center(
          child: SizedBox.fromSize(
            size: size,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTapUp: (d) => _handleTap(d, size),
                    child: CustomPaint(
                      painter: _GoodWindRosePainter(
                        selected: active,
                        currentWindDirectionDeg: wind,
                      ),
                    ),
                  ),
                ),
                for (
                  var i = 0;
                  i < StandWindService.compassDirections.length;
                  i++
                )
                  _sliceTarget(i, radius, labelRadius, active),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Center(
          child: Text(
            _summary(active, wind),
            key: const ValueKey('good-wind-summary'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ),
      ],
    );
  }

  static String _summary(Set<String> active, double? wind) {
    final picked = StandWindService.normalizeGoodWinds(active);
    final base = picked.isEmpty
        ? 'No good winds set'
        : 'Good winds: ${picked.join(', ')}';
    if (wind == null) return base;
    return '$base · Current wind ${StandWindService.compassForDeg(wind)}';
  }

  /// A 48 pt accessible target centred on slice [i]'s label. It toggles the
  /// same slice as tapping the wedge.
  Widget _sliceTarget(
    int i,
    double radius,
    double labelRadius,
    Set<String> active,
  ) {
    final dir = StandWindService.compassDirections[i];
    final angle = i * math.pi / 4;
    final cx = radius + labelRadius * math.sin(angle);
    final cy = radius - labelRadius * math.cos(angle);
    final isOn = active.contains(dir);
    const t = sliceTargetSize;
    return Positioned(
      left: cx - t / 2,
      top: cy - t / 2,
      width: t,
      height: t,
      child: Semantics(
        key: ValueKey('good-wind-$dir'),
        button: true,
        selected: isOn,
        label: '${_spokenNames[dir]} wind',
        hint: isOn
            ? 'Good wind. Double tap to remove'
            : 'Double tap to mark as a good wind',
        onTap: () => _toggle(dir),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          excludeFromSemantics: true,
          onTap: () => _toggle(dir),
        ),
      ),
    );
  }

  static const Map<String, String> _spokenNames = {
    'N': 'North',
    'NE': 'Northeast',
    'E': 'East',
    'SE': 'Southeast',
    'S': 'South',
    'SW': 'Southwest',
    'W': 'West',
    'NW': 'Northwest',
  };
}

class _GoodWindRosePainter extends CustomPainter {
  final Set<String> selected;
  final double? currentWindDirectionDeg;

  static const double hubFraction = 0.2;
  static const double labelFraction = 0.64;

  _GoodWindRosePainter({
    required this.selected,
    required this.currentWindDirectionDeg,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outer = math.min(size.width, size.height) / 2 - 10;
    final hub = math.min(size.width, size.height) / 2 * hubFraction;
    final rect = Rect.fromCircle(center: center, radius: outer);
    const sweep = math.pi / 4;

    for (var i = 0; i < 8; i++) {
      final dir = StandWindService.compassDirections[i];
      final on = selected.contains(dir);
      // Canvas angles start at east, clockwise; compass bearings at north.
      final start = -math.pi / 2 + i * sweep - sweep / 2;
      final path = Path()
        ..moveTo(
          center.dx + hub * math.cos(start),
          center.dy + hub * math.sin(start),
        )
        ..arcTo(rect, start, sweep, false)
        ..lineTo(
          center.dx + hub * math.cos(start + sweep),
          center.dy + hub * math.sin(start + sweep),
        )
        ..arcTo(
          Rect.fromCircle(center: center, radius: hub),
          start + sweep,
          -sweep,
          false,
        )
        ..close();
      canvas.drawPath(
        path,
        Paint()..color = on ? const Color(0xFF2E7D32) : const Color(0xFF2C2C2E),
      );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = on ? 2.0 : 1.0
          ..color = on ? const Color(0xFF81C784) : Colors.white24,
      );

      final a = -math.pi / 2 + i * sweep;
      final lr = math.min(size.width, size.height) / 2 * labelFraction;
      final tp = TextPainter(
        text: TextSpan(
          text: dir,
          style: TextStyle(
            color: on ? Colors.white : Colors.white70,
            fontSize: dir.length == 1 ? 17 : 14,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset(
          center.dx + lr * math.cos(a) - tp.width / 2,
          center.dy + lr * math.sin(a) - tp.height / 2,
        ),
      );
    }

    // Centre hub.
    canvas.drawCircle(
      center,
      hub - 2,
      Paint()..color = const Color(0xFF1C1C1E),
    );
    canvas.drawCircle(
      center,
      hub - 2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white24,
    );
    final hubText = TextPainter(
      text: TextSpan(
        text: selected.isEmpty ? '' : '${selected.length}',
        style: const TextStyle(
          color: Color(0xFF81C784),
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    hubText.paint(
      canvas,
      center - Offset(hubText.width / 2, hubText.height / 2),
    );

    // Current wind marker: an amber arrow on the rim pointing inward.
    final wind = currentWindDirectionDeg;
    if (wind != null) {
      final a = -math.pi / 2 + wind * math.pi / 180;
      final rim = math.min(size.width, size.height) / 2;
      Offset at(double r, double side) => Offset(
        center.dx + r * math.cos(a) - side * math.sin(a),
        center.dy + r * math.sin(a) + side * math.cos(a),
      );
      final marker = Path()
        ..moveTo(at(outer - 9, 0).dx, at(outer - 9, 0).dy)
        ..lineTo(at(rim, -7).dx, at(rim, -7).dy)
        ..lineTo(at(rim, 7).dx, at(rim, 7).dy)
        ..close();
      canvas.drawPath(
        marker,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeJoin = StrokeJoin.round
          ..color = Colors.black,
      );
      canvas.drawPath(marker, Paint()..color = const Color(0xFFFFB300));
    }
  }

  @override
  bool shouldRepaint(covariant _GoodWindRosePainter old) =>
      old.currentWindDirectionDeg != currentWindDirectionDeg ||
      old.selected.length != selected.length ||
      !old.selected.containsAll(selected);
}
