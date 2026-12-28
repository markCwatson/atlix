import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../models/wind_data.dart';
import '../services/low_power_prefs.dart';
import '../services/wind_particle.dart';
import '../services/wind_particle_system.dart';
import 'wind_trail_geometry.dart';

/// Animated wind-particle overlay rendered on top of the Mapbox map.
///
/// The particle field is seeded across the whole viewport on the very first
/// frame (stratified jittered grid, staggered ages) and flows as a toroidal
/// sheet, so density is uniform everywhere at all times — see
/// [WindParticleSystem]. The overlay accounts for the current [mapBearingDeg]
/// so streaks stay geographically aligned when the map rotates.
///
/// Wrapped in [IgnorePointer] so map gestures pass through.
class WindOverlay extends StatefulWidget {
  final WindField windField;

  /// Current map bearing in degrees (0 = north-up).
  final double mapBearingDeg;

  /// Current map zoom level (0–22).
  final double zoom;

  const WindOverlay({
    super.key,
    required this.windField,
    this.mapBearingDeg = 0,
    this.zoom = 14,
  });

  @override
  State<WindOverlay> createState() => _WindOverlayState();
}

class _FrameNotifier extends ChangeNotifier {
  void fire() => notifyListeners();
}

class _WindOverlayState extends State<WindOverlay>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final WindParticleSystem _system = WindParticleSystem();
  final _FrameNotifier _frame = _FrameNotifier();
  late final WindTrailGeometry _geometry = WindTrailGeometry(
    capacity: _system.maxParticles,
  );
  Duration _lastTick = Duration.zero;

  @override
  void initState() {
    super.initState();
    _applyMotion();
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void didUpdateWidget(WindOverlay old) {
    super.didUpdateWidget(old);
    _applyMotion();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  void _applyMotion() {
    final wind = widget.windField.getWind(0, 0);
    final m = WindMotion.from(
      speedKmh: wind.speedKmh,
      towardsDeg: wind.towardsDeg,
      mapBearingDeg: widget.mapBearingDeg,
      zoom: widget.zoom,
    );
    _system.setMotion(m.screenAngleRad, m.pxPerSec, m.trailLength);
  }

  void _onTick(Duration elapsed) {
    // Low Power Mode: advance and repaint at most ~15 times a second. The
    // particles move by real elapsed time, so the wind speed is unchanged.
    if (LowPowerPrefs.instance.enabled &&
        _lastTick != Duration.zero &&
        elapsed - _lastTick < LowPowerTuning.windFrameIntervalLowPower) {
      return;
    }
    final dt = _lastTick == Duration.zero
        ? 0.0
        : (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    _system.advance(dt);
    _frame.fire(); // repaint only — no widget rebuild
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Seed immediately so frame 1 already shows the full wind field.
            _system.resize(constraints.maxWidth, constraints.maxHeight);
            return CustomPaint(
              size: Size.infinite,
              painter: _WindPainter(
                system: _system,
                geometry: _geometry,
                repaint: _frame,
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Draws tapered streaks (dark outline first, then bright streak) with two
/// batched [Canvas.drawVertices] calls — no per-particle paints or objects.
class _WindPainter extends CustomPainter {
  final WindParticleSystem system;
  final WindTrailGeometry geometry;
  final Paint _paint = Paint()..isAntiAlias = true;

  _WindPainter({
    required this.system,
    required this.geometry,
    required Listenable repaint,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    if (!system.isSeeded) return;
    final n = geometry.build(system);
    if (n == 0) return;
    final vc = geometry.vertexCount;
    final ic = geometry.indexCount;
    final idx = Uint16List.sublistView(geometry.indices, 0, ic);

    final shadow = ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.sublistView(geometry.positions, 0, vc * 2),
      colors: Int32List.sublistView(geometry.shadowColors, 0, vc),
      indices: idx,
    );
    canvas.drawVertices(shadow, BlendMode.dst, _paint);
    shadow.dispose();

    final light = ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.sublistView(geometry.lightPositions, 0, vc * 2),
      colors: Int32List.sublistView(geometry.lightColors, 0, vc),
      indices: idx,
    );
    canvas.drawVertices(light, BlendMode.dst, _paint);
    light.dispose();
  }

  @override
  bool shouldRepaint(_WindPainter old) =>
      old.system != system || old.geometry != geometry;
}
