import 'dart:async';

import 'package:flutter/widgets.dart';

import '../services/map_scale_bar_math.dart';
import '../services/units.dart';
import 'weather/wind_pill.dart';

/// Minimum zoom change that counts as "zooming".
const double kZoomScaleThreshold = 0.01;

/// How long the scale bar stays visible after the zoom stops changing.
const Duration kZoomScaleHold = Duration(seconds: 3);
const Duration kZoomScaleFadeIn = Duration(milliseconds: 150);
const Duration kZoomScaleFadeOut = Duration(milliseconds: 350);

/// Tracks whether the zoom-only scale bar should be visible.
///
/// Hidden until the zoom actually changes. The first camera callback (and
/// any camera movement before the map first goes idle, i.e. the startup
/// camera placement) only records the zoom, so the bar never flashes on
/// launch. Pans at constant zoom never show it. Startup ends at the first
/// idle or, because idle is not guaranteed on iOS, at the first user zoom
/// gesture.
class ZoomScaleVisibility extends ChangeNotifier {
  ZoomScaleVisibility({this.hold = kZoomScaleHold});

  final Duration hold;

  double? _lastZoom;
  bool _startupSettled = false;
  bool _visible = false;
  Timer? _hideTimer;
  bool _disposed = false;

  bool get visible => _visible;

  /// Call when the map goes idle; startup camera moves are over after the
  /// first idle.
  void onMapIdle() => _startupSettled = true;

  /// Call on a user zoom gesture (pinch, double-tap zoom, quick zoom).
  ///
  /// On iOS the map's idle event may never arrive (observed on the iOS 27
  /// simulator with mapbox_maps_flutter 2.20.0), which left startup
  /// "unsettled" forever and swallowed every zoom change, so the bar never
  /// appeared. A user zoom gesture unambiguously means startup is over.
  void onUserZoomGesture() => _startupSettled = true;

  /// Feed every camera change's zoom.
  void onCameraChanged(double zoom) {
    if (_disposed || zoom.isNaN) return;
    final last = _lastZoom;
    if (last == null) {
      _lastZoom = zoom;
      return;
    }
    if ((zoom - last).abs() < kZoomScaleThreshold) return; // pan only
    _lastZoom = zoom;
    if (!_startupSettled) return;
    _hideTimer?.cancel();
    _hideTimer = Timer(hold, () {
      _visible = false;
      notifyListeners();
    });
    if (!_visible) {
      _visible = true;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _hideTimer?.cancel();
    _hideTimer = null;
    super.dispose();
  }
}

/// Approximate height (pt) of the top-left weapon profile pill.
const double kProfilePillHeight = 34;

/// Gap (pt) between the profile pill and the zoom scale bar under it.
const double kZoomScaleBarGap = 6;

/// Top of the zoom-only scale bar: just under the top-left compass.
double zoomScaleBarTop(EdgeInsets padding) =>
    padding.top + kMapCompassMargin + kMapCompassSize + kZoomScaleBarGap;

/// Minimal onX-style scale bar: distance label over a thin bracket line
/// with upward end ticks. Never receives touches.
class ZoomScaleBar extends StatelessWidget {
  const ZoomScaleBar({
    super.key,
    required this.visibility,
    required this.zoom,
    required this.latitude,
    required this.units,
  });

  final ZoomScaleVisibility visibility;
  final double zoom;
  final double latitude;
  final Units units;

  static const _shadows = [
    Shadow(color: Color(0xCC000000), blurRadius: 3),
    Shadow(color: Color(0x99000000), blurRadius: 1, offset: Offset(0, 1)),
  ];

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: visibility,
        builder: (context, _) {
          final shown = visibility.visible;
          final choice = chooseScaleBar(
            zoom: zoom,
            latitude: latitude,
            units: units,
          );
          final w = choice.widthPx.clamp(20.0, 200.0).toDouble();
          return AnimatedOpacity(
            key: const ValueKey('zoomScaleBarOpacity'),
            opacity: shown ? 1.0 : 0.0,
            duration: shown ? kZoomScaleFadeIn : kZoomScaleFadeOut,
            curve: Curves.easeOut,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  choice.label,
                  key: const ValueKey('zoomScaleBarLabel'),
                  style: const TextStyle(
                    color: Color(0xFFFFFFFF),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    height: 1.1,
                    shadows: _shadows,
                    decoration: TextDecoration.none,
                  ),
                ),
                const SizedBox(height: 2),
                CustomPaint(size: Size(w, 6), painter: const _BracketPainter()),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _BracketPainter extends CustomPainter {
  const _BracketPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 1.75;
    final y = size.height - stroke / 2;
    final shadow = Paint()
      ..color = const Color(0x99000000)
      ..strokeWidth = stroke + 2
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final line = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final path = Path()
      ..moveTo(stroke / 2, 0)
      ..lineTo(stroke / 2, y)
      ..lineTo(size.width - stroke / 2, y)
      ..lineTo(size.width - stroke / 2, 0);
    canvas.drawPath(path, shadow);
    canvas.drawPath(path, line);
  }

  @override
  bool shouldRepaint(covariant _BracketPainter oldDelegate) => false;
}
