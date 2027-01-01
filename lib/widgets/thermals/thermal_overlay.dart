import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../services/low_power_prefs.dart';
import '../../services/thermals/thermal_dem_service.dart';
import '../../services/thermals/thermal_model.dart';

/// Animated particle-streak and static-arrows overlay for terrain thermals
/// and ground wind, locked to the Mapbox camera via [cameraListenable].
///
/// Wrapped in [IgnorePointer] so all map gestures pass straight through.
class ThermalOverlay extends StatefulWidget {
  final ThermalDisplayMode mode;
  final ThermalField? field;
  final ValueListenable<ThermalCamera> cameraListenable;

  /// True while the app is in the foreground (resumed). Pauses the animation
  /// ticker when false.
  final bool appResumed;

  /// True while thermals are drawn by terrain-draped Mapbox layers (pitched
  /// or 3D view). The flat Canvas overlay draws nothing then.
  final bool hidden;

  const ThermalOverlay({
    super.key,
    required this.mode,
    required this.field,
    required this.cameraListenable,
    this.appResumed = true,
    this.hidden = false,
  });

  @override
  State<ThermalOverlay> createState() => _ThermalOverlayState();
}

class _ThermalFrameNotifier extends ChangeNotifier {
  void fire() => notifyListeners();
}

class _ThermalParticle {
  double mx = 0;
  double my = 0;
  double age = 0;
  double maxAge = 2.0;

  /// True = ground-wind particle (white); false = thermal particle (blue/orange/purple).
  bool isWind = false;
}

class _ThermalOverlayState extends State<ThermalOverlay>
    with SingleTickerProviderStateMixin {
  static const int _normalParticles = 1800;
  static const int _lowPowerParticles = 850;

  late final Ticker _ticker;
  final _ThermalFrameNotifier _frame = _ThermalFrameNotifier();
  final math.Random _rng = math.Random(42);
  List<_ThermalParticle> _particles = const [];
  ThermalField? _seededField;
  Duration _lastTick = Duration.zero;
  Size _viewportSize = Size.zero;

  // Reusable vertex buffers (4 vertices, 6 indices per particle).
  Float32List _haloPos = Float32List(0);
  Int32List _haloCol = Int32List(0);
  Float32List _corePos = Float32List(0);
  Int32List _coreCol = Int32List(0);
  Uint16List _indices = Uint16List(0);

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    widget.cameraListenable.addListener(_onCameraChanged);
    LowPowerPrefs.instance.addListener(_onLowPowerChanged);
    _reconcileParticles();
    _syncTicker();
  }

  @override
  void didUpdateWidget(ThermalOverlay old) {
    super.didUpdateWidget(old);
    if (old.cameraListenable != widget.cameraListenable) {
      old.cameraListenable.removeListener(_onCameraChanged);
      widget.cameraListenable.addListener(_onCameraChanged);
    }
    if (old.field != widget.field || old.mode != widget.mode) {
      _reconcileParticles();
    }
    _syncTicker();
    _frame.fire();
  }

  @override
  void dispose() {
    widget.cameraListenable.removeListener(_onCameraChanged);
    LowPowerPrefs.instance.removeListener(_onLowPowerChanged);
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  void _onCameraChanged() {
    _syncTicker();
    _frame.fire();
  }

  void _onLowPowerChanged() {
    _reconcileParticles(forceResize: true);
    _syncTicker();
  }

  bool get _shouldAnimate {
    if (widget.hidden) return false;
    if (!widget.appResumed) return false;
    if (widget.mode != ThermalDisplayMode.animated) return false;
    if (widget.field == null) return false;
    return ThermalModel.zoomOpacity(widget.cameraListenable.value.zoom) > 0.01;
  }

  void _syncTicker() {
    final want = _shouldAnimate;
    if (want && !_ticker.isActive) {
      _lastTick = Duration.zero;
      _ticker.start();
    } else if (!want && _ticker.isActive) {
      _ticker.stop();
      _lastTick = Duration.zero;
    }
  }

  void _ensureBuffers(int count) {
    final vc = count * 4;
    final ic = count * 6;
    if (_haloPos.length == vc * 2) return;
    _haloPos = Float32List(vc * 2);
    _haloCol = Int32List(vc);
    _corePos = Float32List(vc * 2);
    _coreCol = Int32List(vc);
    _indices = Uint16List(ic);
    for (int i = 0; i < count; i++) {
      final v = i * 4;
      final idx = i * 6;
      _indices[idx] = v;
      _indices[idx + 1] = v + 1;
      _indices[idx + 2] = v + 2;
      _indices[idx + 3] = v + 1;
      _indices[idx + 4] = v + 3;
      _indices[idx + 5] = v + 2;
    }
  }

  void _reconcileParticles({bool forceResize = false}) {
    final field = widget.field;
    if (field == null || widget.mode != ThermalDisplayMode.animated) return;

    final target =
        LowPowerPrefs.instance.enabled ? _lowPowerParticles : _normalParticles;
    _ensureBuffers(target);

    final needReseed =
        forceResize || _particles.length != target || _seededField == null;

    if (needReseed) {
      _particles = List<_ThermalParticle>.generate(target, (i) {
        final p = _ThermalParticle();
        _respawn(p, field, randomAge: true, index: i, total: target);
        return p;
      }, growable: false);
    } else {
      // Field updated (e.g. time slider moved or gentle pan): keep existing
      // particles that are still inside the new field so motion stays smooth.
      final windShare = _windParticleShare(field);
      for (int i = 0; i < _particles.length; i++) {
        final p = _particles[i];
        p.isWind = (i / _particles.length) < windShare;
        if (!field.containsMercator(p.mx, p.my)) {
          _respawn(p, field, randomAge: true, index: i, total: _particles.length);
        }
      }
    }
    _seededField = field;
  }

  double _windParticleShare(ThermalField field) {
    if (!field.hasTerrain) return field.hasWind ? 1.0 : 0.0;
    if (!field.hasWind) return 0.0;
    final dom = field.centerSample?.windDominates ?? false;
    return dom ? 0.45 : 0.28;
  }

  void _respawn(
    _ThermalParticle p,
    ThermalField field, {
    required bool randomAge,
    int? index,
    int? total,
  }) {
    final spanX = field.maxMx - field.minMx;
    final spanY = field.maxMy - field.minMy;
    p.mx = field.minMx + _rng.nextDouble() * spanX;
    p.my = field.minMy + _rng.nextDouble() * spanY;
    p.maxAge = 1.6 + _rng.nextDouble() * 1.8;
    p.age = randomAge ? _rng.nextDouble() * p.maxAge : 0.0;
    if (index != null && total != null && total > 0) {
      p.isWind = (index / total) < _windParticleShare(field);
    }
  }

  void _onTick(Duration elapsed) {
    final field = widget.field;
    if (field == null || !_shouldAnimate) return;

    if (LowPowerPrefs.instance.enabled &&
        _lastTick != Duration.zero &&
        elapsed - _lastTick < LowPowerTuning.windFrameIntervalLowPower) {
      return;
    }

    final dt = _lastTick == Duration.zero
        ? 0.016
        : ((elapsed - _lastTick).inMicroseconds / 1e6).clamp(0.0, 0.08);
    _lastTick = elapsed;

    final cam = widget.cameraListenable.value;
    final worldPx = cam.worldPx;

    for (int i = 0; i < _particles.length; i++) {
      final p = _particles[i];
      p.age += dt;
      if (p.age >= p.maxAge || !field.containsMercator(p.mx, p.my)) {
        _respawn(p, field, randomAge: false);
        continue;
      }

      final flow = field.sampleMercator(p.mx, p.my);
      if (flow == null) {
        _respawn(p, field, randomAge: false);
        continue;
      }

      final vx = p.isWind ? flow.wx : flow.tx;
      final vy = p.isWind ? flow.wy : flow.ty;
      final speed = _hypot(vx, vy);
      if (speed < 0.04) {
        p.age += dt * 1.5;
        continue;
      }

      // Smooth visual drift speed in screen pixels/sec, converted into
      // Web Mercator units so particles stay anchored to the terrain.
      final pxPerSec = (p.isWind ? 24.0 + speed * 14.0 : 18.0 + speed * 28.0)
          .clamp(14.0, 96.0);
      final stepM = (pxPerSec * dt) / worldPx;
      final inv = 1.0 / speed;
      p.mx += (vx * inv) * stepM;
      p.my -= (vy * inv) * stepM; // North is decreasing Mercator Y
    }

    _frame.fire();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.hidden ||
        widget.mode == ThermalDisplayMode.off ||
        widget.field == null) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      child: RepaintBoundary(
        child: LayoutBuilder(
          builder: (context, constraints) {
            _viewportSize = Size(constraints.maxWidth, constraints.maxHeight);
            return CustomPaint(
              size: _viewportSize,
              painter: _ThermalPainter(
                mode: widget.mode,
                field: widget.field!,
                cameraListenable: widget.cameraListenable,
                particles: _particles,
                haloPos: _haloPos,
                haloCol: _haloCol,
                corePos: _corePos,
                coreCol: _coreCol,
                indices: _indices,
                repaint: _frame,
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Colour palette for thermals and ground wind.
class ThermalColors {
  ThermalColors._();

  /// Orange for sun-warmed rising air (upslope).
  static const Color rising = Color(0xFFFF9800);

  /// Sky blue for cool falling air (downslope / drainage).
  static const Color falling = Color(0xFF38BDF8);

  /// Purple for transitional switching air.
  static const Color switching = Color(0xFFC084FC);

  /// Crisp white for ground-level wind.
  static const Color wind = Color(0xFFF8FAFC);

  /// Soft blue glow where cool air pools in hollows / valleys.
  static const Color pooling = Color(0xFF38BDF8);

  static Color forKind(ThermalKind kind) {
    switch (kind) {
      case ThermalKind.rising:
        return rising;
      case ThermalKind.falling:
        return falling;
      case ThermalKind.switching:
        return switching;
    }
  }
}

class _ThermalPainter extends CustomPainter {
  final ThermalDisplayMode mode;
  final ThermalField field;
  final ValueListenable<ThermalCamera> cameraListenable;
  final List<_ThermalParticle> particles;
  final Float32List haloPos;
  final Int32List haloCol;
  final Float32List corePos;
  final Int32List coreCol;
  final Uint16List indices;

  final Paint _vertexPaint = Paint()..isAntiAlias = true;
  final Paint _poolPaint = Paint()..style = PaintingStyle.fill;

  _ThermalPainter({
    required this.mode,
    required this.field,
    required this.cameraListenable,
    required this.particles,
    required this.haloPos,
    required this.haloCol,
    required this.corePos,
    required this.coreCol,
    required this.indices,
    required Listenable repaint,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final cam = cameraListenable.value;
    final zoomAlpha = ThermalModel.zoomOpacity(cam.zoom);
    if (zoomAlpha <= 0.01 || size.isEmpty) return;

    _paintPoolingGlow(canvas, size, cam, zoomAlpha);

    if (mode == ThermalDisplayMode.animated) {
      _paintAnimatedStreaks(canvas, size, cam, zoomAlpha);
    } else if (mode == ThermalDisplayMode.arrows) {
      _paintStaticArrows(canvas, size, cam, zoomAlpha);
    }
  }

  void _paintPoolingGlow(
    Canvas canvas,
    Size size,
    ThermalCamera cam,
    double zoomAlpha,
  ) {
    if (!field.hasTerrain) return;
    final cellPx = (field.stepMx * cam.worldPx).clamp(14.0, 90.0);
    final radius = cellPx * 1.15;
    _poolPaint.maskFilter = MaskFilter.blur(BlurStyle.normal, radius * 0.55);

    for (int j = 0; j < field.ny; j += 2) {
      final my = field.minMy + j * field.stepMy;
      for (int i = 0; i < field.nx; i += 2) {
        final pVal = field.pool[j * field.nx + i];
        if (pVal < 0.14) continue;
        final mx = field.minMx + i * field.stepMx;
        final (sx, sy) = cam.mercatorToScreen(mx, my, size.width, size.height);
        if (sx < -radius ||
            sy < -radius ||
            sx > size.width + radius ||
            sy > size.height + radius) {
          continue;
        }
        final a = (pVal * 0.24 * zoomAlpha).clamp(0.0, 0.28);
        _poolPaint.color = ThermalColors.pooling.withValues(alpha: a);
        canvas.drawCircle(Offset(sx, sy), radius, _poolPaint);
      }
    }
  }

  void _paintAnimatedStreaks(
    Canvas canvas,
    Size size,
    ThermalCamera cam,
    double zoomAlpha,
  ) {
    final w = size.width;
    final h = size.height;
    final bearingRad = -cam.bearingDeg * math.pi / 180.0;
    final cosB = math.cos(bearingRad);
    final sinB = math.sin(bearingRad);

    int drawn = 0;
    final maxCount = math.min(particles.length, haloPos.length ~/ 8);

    for (int i = 0; i < maxCount; i++) {
      final p = particles[i];
      final flow = field.sampleMercator(p.mx, p.my);
      if (flow == null) continue;

      final vx = p.isWind ? flow.wx : flow.tx;
      final vy = p.isWind ? flow.wy : flow.ty;
      final speed = _hypot(vx, vy);
      if (speed < 0.05) continue;

      final (sx, sy) = cam.mercatorToScreen(p.mx, p.my, w, h);
      if (sx < -36 || sy < -36 || sx > w + 36 || sy > h + 36) continue;

      // Rotate world velocity (East = +x, North = -y in screen coords) by -bearing.
      final inv = 1.0 / speed;
      final worldDx = vx * inv;
      final worldDy = -vy * inv;
      final dirX = worldDx * cosB - worldDy * sinB;
      final dirY = worldDx * sinB + worldDy * cosB;

      // Smooth fade-in and fade-out over particle lifetime.
      final lifeFrac = (p.age / p.maxAge).clamp(0.0, 1.0);
      final env = math.sin(math.pi * lifeFrac);
      final strength = p.isWind
          ? (0.45 + speed * 0.08).clamp(0.45, 0.85)
          : (0.55 + speed * 0.25).clamp(0.55, 0.95);
      final alpha = (env * strength * zoomAlpha).clamp(0.0, 1.0);
      if (alpha < 0.03) continue;

      final len = p.isWind
          ? (14.0 + speed * 3.2).clamp(14.0, 34.0)
          : (12.0 + speed * 11.0).clamp(12.0, 32.0);
      final halfCore = p.isWind ? 1.05 : 1.35;
      final halfHalo = halfCore + 1.0;

      // Perpendicular vector.
      final px = -dirY;
      final py = dirX;

      // Head = (sx, sy), Tail = (sx - dirX * len, sy - dirY * len).
      final tx = sx - dirX * len;
      final ty = sy - dirY * len;

      final baseColor = p.isWind
          ? ThermalColors.wind
          : ThermalColors.forKind(flow.kind);

      final headCoreArgb = _argb(baseColor, alpha);
      final tailCoreArgb = _argb(baseColor, 0.0);
      final headHaloArgb = _argb(Colors.black, alpha * 0.42);
      final tailHaloArgb = _argb(Colors.black, 0.0);

      final v = drawn * 4;
      final pOff = v * 2;

      // Core quad (tapered: tail width 0.25x, head width 1.0x).
      final tailHalfCore = halfCore * 0.25;
      corePos[pOff] = tx + px * tailHalfCore;
      corePos[pOff + 1] = ty + py * tailHalfCore;
      corePos[pOff + 2] = tx - px * tailHalfCore;
      corePos[pOff + 3] = ty - py * tailHalfCore;
      corePos[pOff + 4] = sx + px * halfCore;
      corePos[pOff + 5] = sy + py * halfCore;
      corePos[pOff + 6] = sx - px * halfCore;
      corePos[pOff + 7] = sy - py * halfCore;

      coreCol[v] = tailCoreArgb;
      coreCol[v + 1] = tailCoreArgb;
      coreCol[v + 2] = headCoreArgb;
      coreCol[v + 3] = headCoreArgb;

      // Halo quad.
      final tailHalfHalo = halfHalo * 0.35;
      haloPos[pOff] = tx + px * tailHalfHalo;
      haloPos[pOff + 1] = ty + py * tailHalfHalo;
      haloPos[pOff + 2] = tx - px * tailHalfHalo;
      haloPos[pOff + 3] = ty - py * tailHalfHalo;
      haloPos[pOff + 4] = sx + px * halfHalo;
      haloPos[pOff + 5] = sy + py * halfHalo;
      haloPos[pOff + 6] = sx - px * halfHalo;
      haloPos[pOff + 7] = sy - py * halfHalo;

      haloCol[v] = tailHaloArgb;
      haloCol[v + 1] = tailHaloArgb;
      haloCol[v + 2] = headHaloArgb;
      haloCol[v + 3] = headHaloArgb;

      drawn++;
    }

    if (drawn == 0) return;
    final vc = drawn * 4;
    final ic = drawn * 6;
    final idxView = Uint16List.sublistView(indices, 0, ic);

    final haloVerts = ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.sublistView(haloPos, 0, vc * 2),
      colors: Int32List.sublistView(haloCol, 0, vc),
      indices: idxView,
    );
    canvas.drawVertices(haloVerts, BlendMode.dst, _vertexPaint);
    haloVerts.dispose();

    final coreVerts = ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.sublistView(corePos, 0, vc * 2),
      colors: Int32List.sublistView(coreCol, 0, vc),
      indices: idxView,
    );
    canvas.drawVertices(coreVerts, BlendMode.dst, _vertexPaint);
    coreVerts.dispose();
  }

  void _paintStaticArrows(
    Canvas canvas,
    Size size,
    ThermalCamera cam,
    double zoomAlpha,
  ) {
    final w = size.width;
    final h = size.height;
    final bearingRad = -cam.bearingDeg * math.pi / 180.0;
    final cosB = math.cos(bearingRad);
    final sinB = math.sin(bearingRad);

    // Choose grid stride so arrows are spaced roughly 44–56 px apart.
    final cellPx = field.stepMx * cam.worldPx;
    final stride = (48.0 / math.max(cellPx, 1.0)).round().clamp(1, 6);

    final haloPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.45 * zoomAlpha)
      ..strokeWidth = 3.8
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final arrowPaint = Paint()
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    for (int j = 1; j < field.ny - 1; j += stride) {
      final my = field.minMy + j * field.stepMy;
      for (int i = 1; i < field.nx - 1; i += stride) {
        final mx = field.minMx + i * field.stepMx;
        final (sx, sy) = cam.mercatorToScreen(mx, my, w, h);
        if (sx < -24 || sy < -24 || sx > w + 24 || sy > h + 24) continue;

        final q = j * field.nx + i;
        final tvx = field.tx[q];
        final tvy = field.ty[q];
        final tSpd = _hypot(tvx, tvy);

        final wvx = field.wx[q];
        final wvy = field.wy[q];
        final wSpd = _hypot(wvx, wvy);

        final bool drawThermal = field.hasTerrain && tSpd >= 0.08;
        final double vx = drawThermal ? tvx : wvx;
        final double vy = drawThermal ? tvy : wvy;
        final double spd = drawThermal ? tSpd : wSpd;
        if (spd < 0.08) continue;

        final inv = 1.0 / spd;
        final worldDx = vx * inv;
        final worldDy = -vy * inv;
        final dirX = worldDx * cosB - worldDy * sinB;
        final dirY = worldDx * sinB + worldDy * cosB;

        final len = (12.0 + spd * 7.5).clamp(12.0, 26.0);
        final p1 = Offset(sx - dirX * len * 0.5, sy - dirY * len * 0.5);
        final p2 = Offset(sx + dirX * len * 0.5, sy + dirY * len * 0.5);

        // Arrowhead wings.
        const wingLen = 5.5;
        final px = -dirY;
        final py = dirX;
        final leftWing = Offset(
          p2.dx - dirX * wingLen + px * wingLen * 0.65,
          p2.dy - dirY * wingLen + py * wingLen * 0.65,
        );
        final rightWing = Offset(
          p2.dx - dirX * wingLen - px * wingLen * 0.65,
          p2.dy - dirY * wingLen - py * wingLen * 0.65,
        );

        final path = Path()
          ..moveTo(p1.dx, p1.dy)
          ..lineTo(p2.dx, p2.dy)
          ..moveTo(leftWing.dx, leftWing.dy)
          ..lineTo(p2.dx, p2.dy)
          ..lineTo(rightWing.dx, rightWing.dy);

        Color c;
        if (!drawThermal) {
          c = ThermalColors.wind;
        } else {
          final kVal = field.kind[q];
          c = kVal == 1
              ? ThermalColors.rising
              : (kVal == 2 ? ThermalColors.switching : ThermalColors.falling);
        }
        arrowPaint.color = c.withValues(alpha: 0.9 * zoomAlpha);

        canvas.drawPath(path, haloPaint);
        canvas.drawPath(path, arrowPaint);
      }
    }
  }

  static int _argb(Color c, double alpha) {
    final a = (alpha * 255.0).round().clamp(0, 255);
    final r = (c.r * 255.0).round().clamp(0, 255);
    final g = (c.g * 255.0).round().clamp(0, 255);
    final b = (c.b * 255.0).round().clamp(0, 255);
    return (a << 24) | (r << 16) | (g << 8) | b;
  }

  @override
  bool shouldRepaint(_ThermalPainter old) =>
      old.mode != mode ||
      old.field != field ||
      old.particles != particles;
}

double _hypot(double x, double y) => math.sqrt(x * x + y * y);
