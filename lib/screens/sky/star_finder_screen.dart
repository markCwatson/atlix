import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../../services/sky/astronomy_engine.dart';
import '../../services/sky/iss_tle_service.dart';
import '../../services/sky/sgp4.dart';
import '../../services/sky/sky_label_layout.dart';
import '../../services/sky/star_catalog_service.dart';
import '../../services/sky/wmm2025.dart';

/// Projected sky object for hit-testing taps in the Star Finder.
class SkyHitTarget {
  final Offset screenPos;
  final String name;
  final String subtitle;
  final double? magnitude;
  final double azDeg;
  final double altDeg;
  final CelestialBody? body;
  final CatalogStar? star;
  final bool isIss;

  /// Screen rect of this object's drawn name label, if a label was drawn.
  final Rect? labelRect;

  const SkyHitTarget({
    required this.screenPos,
    required this.name,
    required this.subtitle,
    this.magnitude,
    required this.azDeg,
    required this.altDeg,
    this.body,
    this.star,
    this.isIss = false,
    this.labelRect,
  });

  bool get isLabelled => labelRect != null;

  /// Copy of this target with its drawn label rectangle set to [rect].
  SkyHitTarget withLabelRect(Rect? rect) => SkyHitTarget(
        screenPos: screenPos,
        name: name,
        subtitle: subtitle,
        magnitude: magnitude,
        azDeg: azDeg,
        altDeg: altDeg,
        body: body,
        star: star,
        isIss: isIss,
        labelRect: rect,
      );
}

/// Picks the sky object a tap at [tap] should select.
///
/// 1. A tap inside an object's drawn name label selects that object (the
///    smallest label wins if labels overlap).
/// 2. Otherwise the nearest object within [maxDistance] is chosen; when
///    several objects are within [closeDistance] of the nearest one, brighter
///    and labelled objects are preferred.
@visibleForTesting
SkyHitTarget? pickSkyHitTarget(
  Offset tap,
  List<SkyHitTarget> targets, {
  double maxDistance = 28.0,
  double closeDistance = 10.0,
  double labelPadding = 4.0,
}) {
  SkyHitTarget? labelHit;
  var labelArea = double.infinity;
  for (final t in targets) {
    final r = t.labelRect;
    if (r == null) continue;
    if (r.inflate(labelPadding).contains(tap)) {
      final area = r.width * r.height;
      if (area < labelArea) {
        labelArea = area;
        labelHit = t;
      }
    }
  }
  if (labelHit != null) return labelHit;

  SkyHitTarget? nearest;
  var nearestDist = maxDistance;
  for (final t in targets) {
    final d = (t.screenPos - tap).distance;
    if (d < nearestDist) {
      nearestDist = d;
      nearest = t;
    }
  }
  if (nearest == null) return null;

  SkyHitTarget best = nearest;
  var bestScore = _hitPreference(nearest);
  var bestDist = nearestDist;
  for (final t in targets) {
    if (identical(t, nearest)) continue;
    final d = (t.screenPos - tap).distance;
    if (d >= maxDistance || d > nearestDist + closeDistance) continue;
    final score = _hitPreference(t);
    if (score > bestScore || (score == bestScore && d < bestDist)) {
      best = t;
      bestScore = score;
      bestDist = d;
    }
  }
  return best;
}

/// Higher is preferred: brighter (lower magnitude) and labelled objects.
double _hitPreference(SkyHitTarget t) {
  final mag = t.magnitude ?? (t.isIss ? -2.0 : 3.5);
  return -mag + (t.isLabelled ? 1.0 : 0.0);
}

/// Full-screen point-at-the-sky Star Finder (Pro).
///
/// Supports sensor-driven attitude tracking with low-pass smoothing, manual
/// drag/pinch exploration (automatic fallback when sensors are unavailable),
/// optional live camera background, alt/az grid & horizon toggle, night (red)
/// mode, and tap-to-inspect object info with rise/transit/set times.
class StarFinderScreen extends StatefulWidget {
  final double lat;
  final double lon;
  final DateTime? initialUtc;

  const StarFinderScreen({
    super.key,
    required this.lat,
    required this.lon,
    this.initialUtc,
  });

  @override
  State<StarFinderScreen> createState() => _StarFinderScreenState();
}

class _StarFinderScreenState extends State<StarFinderScreen> {
  SkyCatalog? _catalog;
  Tle? _issTle;
  late DateTime _utc;
  Timer? _clockTimer;
  Timer? _sensorTimeout;

  // View center & FOV (degrees)
  double _viewAzDeg = 180.0; // default South so bright winter/summer sky is visible
  double _viewAltDeg = 35.0;
  double _fovDeg = 68.0;
  double _scaleStartFov = 68.0;
  Offset? _lastFocal;

  // Modes & toggles
  bool _sensorMode = true;
  bool _sensorsAvailable = false;
  bool _cameraEnabled = false;
  bool _nightMode = false;
  bool _showGrid = true;
  bool _showConstellations = true;
  String? _cameraStatusNote;

  // Camera
  CameraController? _cameraController;

  // Sensors
  StreamSubscription<CompassEvent>? _compassSub;
  StreamSubscription<AccelerometerEvent>? _accelSub;
  double? _smoothAz;
  double? _smoothAlt;
  late final double _declinationDeg;

  // Selection & hit targets
  final List<SkyHitTarget> _hitTargets = [];
  SkyHitTarget? _selected;
  RiseTransitSet? _selectedRts;

  @override
  void initState() {
    super.initState();
    _utc = (widget.initialUtc ?? DateTime.now()).toUtc();
    _declinationDeg = Wmm2025.declinationDeg(
      latDeg: widget.lat,
      lonDeg: widget.lon,
      dateTime: _utc,
    );
    _loadData();
    _startSensors();
    if (widget.initialUtc == null) {
      _clockTimer = Timer.periodic(const Duration(seconds: 15), (_) {
        if (mounted) setState(() => _utc = DateTime.now().toUtc());
      });
    }
  }

  Future<void> _loadData() async {
    try {
      final cat = await StarCatalogService.load();
      if (mounted) setState(() => _catalog = cat);
    } catch (_) {}
    try {
      final tle = await IssTleService.instance.getTle();
      if (mounted && tle != null) setState(() => _issTle = tle);
    } catch (_) {}
  }

  void _startSensors() {
    // If no sensor events arrive within 800ms (e.g. simulator), switch to manual mode.
    _sensorTimeout = Timer(const Duration(milliseconds: 800), () {
      if (mounted && !_sensorsAvailable) {
        setState(() => _sensorMode = false);
      }
    });

    try {
      _compassSub = FlutterCompass.events?.listen((e) {
        final raw = e.heading;
        if (raw == null || raw.isNaN) return;
        _sensorsAvailable = true;
        if (!_sensorMode) return;
        // Circular EMA low-pass filter (alpha = 0.18)
        final az = AstronomyEngine.normDeg(Platform.isAndroid ? raw + _declinationDeg : raw);
        if (_smoothAz == null) {
          _smoothAz = az;
        } else {
          final diff = AstronomyEngine.angleDiffDeg(az, _smoothAz!);
          _smoothAz = AstronomyEngine.normDeg(_smoothAz! + 0.18 * diff);
        }
        if (mounted) setState(() => _viewAzDeg = _smoothAz!);
      }, onError: (_) {});
    } catch (_) {}

    try {
      _accelSub = accelerometerEventStream().listen((e) {
        final g = math.sqrt(e.x * e.x + e.y * e.y + e.z * e.z);
        if (g < 1.0) return;
        _sensorsAvailable = true;
        if (!_sensorMode) return;
        // Device held upright in portrait: screen faces user, back camera points at sky.
        // Pitch above horizon ≈ asin(-z / g)
        final pitchDeg = math.asin((-e.z / g).clamp(-1.0, 1.0)) * AstronomyEngine.rad2deg;
        if (_smoothAlt == null) {
          _smoothAlt = pitchDeg;
        } else {
          _smoothAlt = _smoothAlt! + 0.18 * (pitchDeg - _smoothAlt!);
        }
        if (mounted) setState(() => _viewAltDeg = _smoothAlt!.clamp(-85.0, 89.0));
      }, onError: (_) {});
    } catch (_) {}
  }

  Future<void> _toggleCamera() async {
    if (_cameraEnabled) {
      await _cameraController?.dispose();
      _cameraController = null;
      if (mounted) {
        setState(() {
          _cameraEnabled = false;
          _cameraStatusNote = null;
        });
      }
      return;
    }

    try {
      final cams = await availableCameras();
      if (cams.isEmpty) {
        if (mounted) {
          setState(() => _cameraStatusNote = 'No camera available on this device');
        }
        return;
      }
      final back = cams.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cams.first,
      );
      final ctrl = CameraController(back, ResolutionPreset.medium, enableAudio: false);
      await ctrl.initialize();
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      setState(() {
        _cameraController = ctrl;
        _cameraEnabled = true;
        _cameraStatusNote = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _cameraStatusNote = 'Camera unavailable');
      }
    }
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _sensorTimeout?.cancel();
    _compassSub?.cancel();
    _accelSub?.cancel();
    _cameraController?.dispose();
    super.dispose();
  }

  void _handleTap(TapUpDetails details) {
    final tap = details.localPosition;
    final best = pickSkyHitTarget(tap, _hitTargets);
    if (best == null) {
      if (_selected != null) setState(() => _selected = null);
      return;
    }

    RiseTransitSet? rts;
    final dayStart = DateTime.utc(_utc.year, _utc.month, _utc.day);
    if (best.body != null) {
      rts = AstronomyEngine.riseTransitSet(
        body: best.body!,
        windowStartUtc: dayStart,
        latDeg: widget.lat,
        lonDeg: widget.lon,
      );
    } else if (best.star != null) {
      rts = AstronomyEngine.starRiseTransitSet(
        raJ2000Deg: best.star!.raDeg,
        decJ2000Deg: best.star!.decDeg,
        pmRaArcsecYr: best.star!.pmRa,
        pmDecArcsecYr: best.star!.pmDec,
        windowStartUtc: dayStart,
        latDeg: widget.lat,
        lonDeg: widget.lon,
      );
    }
    setState(() {
      _selected = best;
      _selectedRts = rts;
    });
  }

  String _fmtLocal(DateTime? utc) {
    if (utc == null) return '--';
    final l = utc.toLocal();
    final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
    final m = l.minute.toString().padLeft(2, '0');
    final ap = l.hour >= 12 ? 'PM' : 'AM';
    return '$h:$m $ap';
  }

  @override
  Widget build(BuildContext context) {
    final accent = _nightMode ? const Color(0xFFFF4444) : Colors.white;
    final bg = _nightMode ? const Color(0xFF0A0000) : const Color(0xFF040710);

    return Scaffold(
      key: const Key('star-finder-screen'),
      backgroundColor: bg,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Optional live camera preview underneath sky overlay
          if (_cameraEnabled &&
              _cameraController != null &&
              _cameraController!.value.isInitialized)
            Opacity(
              opacity: _nightMode ? 0.35 : 0.65,
              child: CameraPreview(_cameraController!),
            ),

          // Interactive sky dome canvas
          GestureDetector(
            onTapUp: _handleTap,
            onScaleStart: (d) {
              _scaleStartFov = _fovDeg;
              _lastFocal = d.focalPoint;
            },
            onScaleUpdate: (d) {
              setState(() {
                if (d.scale != 1.0) {
                  _fovDeg = (_scaleStartFov / d.scale).clamp(25.0, 105.0);
                }
                if (_lastFocal != null && (!_sensorMode || !_sensorsAvailable)) {
                  final delta = d.focalPoint - _lastFocal!;
                  final degPerPx = _fovDeg / MediaQuery.of(context).size.width;
                  _viewAzDeg = AstronomyEngine.normDeg(_viewAzDeg - delta.dx * degPerPx);
                  _viewAltDeg = (_viewAltDeg + delta.dy * degPerPx).clamp(-30.0, 89.0);
                }
                _lastFocal = d.focalPoint;
              });
            },
            child: CustomPaint(
              painter: _SkyDomePainter(
                catalog: _catalog,
                issTle: _issTle,
                utc: _utc,
                lat: widget.lat,
                lon: widget.lon,
                viewAzDeg: _viewAzDeg,
                viewAltDeg: _viewAltDeg,
                fovDeg: _fovDeg,
                nightMode: _nightMode,
                showGrid: _showGrid,
                showConstellations: _showConstellations,
                cameraBackground: _cameraEnabled,
                hitTargetsOut: _hitTargets,
                viewPadding: MediaQuery.of(context).padding,
                selectionCardVisible: _selected != null,
                cameraNoteVisible: _cameraStatusNote != null,
              ),
            ),
          ),

          // Top HUD bar
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            left: 12,
            right: 12,
            child: Row(
              children: [
                _hudIconBtn(
                  icon: Icons.arrow_back,
                  tooltip: 'Back',
                  color: accent,
                  onTap: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: accent.withValues(alpha: 0.25)),
                    ),
                    child: Text(
                      'Az ${_viewAzDeg.round()}° ${AstronomyEngine.cardinal8(_viewAzDeg)}  •  '
                      'Alt ${_viewAltDeg.round()}°  •  '
                      '${_sensorMode && _sensorsAvailable ? 'Sensors' : 'Manual'}',
                      style: TextStyle(color: accent, fontSize: 12, fontWeight: FontWeight.w500),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                _hudIconBtn(
                  key: const Key('star-finder-night-mode'),
                  icon: Icons.visibility,
                  tooltip: 'Night (red) mode',
                  color: _nightMode ? const Color(0xFFFF3333) : Colors.white70,
                  active: _nightMode,
                  onTap: () => setState(() => _nightMode = !_nightMode),
                ),
              ],
            ),
          ),

          // Camera status note if unavailable
          if (_cameraStatusNote != null)
            Positioned(
              top: MediaQuery.of(context).padding.top + 58,
              left: 16,
              right: 16,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.black87,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _cameraStatusNote!,
                    style: TextStyle(color: accent, fontSize: 12),
                  ),
                ),
              ),
            ),

          // Bottom controls + selected object card
          Positioned(
            left: 12,
            right: 12,
            bottom: MediaQuery.of(context).padding.bottom + 12,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_selected != null) _buildSelectedCard(_selected!, _selectedRts, accent),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: accent.withValues(alpha: 0.2)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _toggleChip(
                        icon: _sensorMode && _sensorsAvailable
                            ? Icons.screen_rotation
                            : Icons.pan_tool_alt,
                        label: _sensorMode && _sensorsAvailable ? 'Sensors' : 'Manual',
                        active: _sensorMode && _sensorsAvailable,
                        accent: accent,
                        onTap: () => setState(() => _sensorMode = !_sensorMode),
                      ),
                      _toggleChip(
                        icon: Icons.camera_alt_outlined,
                        label: 'Camera',
                        active: _cameraEnabled,
                        accent: accent,
                        onTap: _toggleCamera,
                      ),
                      _toggleChip(
                        icon: Icons.grid_on,
                        label: 'Grid',
                        active: _showGrid,
                        accent: accent,
                        onTap: () => setState(() => _showGrid = !_showGrid),
                      ),
                      _toggleChip(
                        icon: Icons.hub_outlined,
                        label: 'Lines',
                        active: _showConstellations,
                        accent: accent,
                        onTap: () => setState(() => _showConstellations = !_showConstellations),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _hudIconBtn({
    Key? key,
    required IconData icon,
    required String tooltip,
    required Color color,
    bool active = false,
    required VoidCallback onTap,
  }) {
    return Material(
      color: active ? color.withValues(alpha: 0.2) : Colors.black54,
      shape: const CircleBorder(),
      child: IconButton(
        key: key,
        tooltip: tooltip,
        icon: Icon(icon, color: color, size: 20),
        onPressed: onTap,
        constraints: const BoxConstraints.tightFor(width: 38, height: 38),
        padding: EdgeInsets.zero,
      ),
    );
  }

  Widget _toggleChip({
    required IconData icon,
    required String label,
    required bool active,
    required Color accent,
    required VoidCallback onTap,
  }) {
    final c = active ? accent : accent.withValues(alpha: 0.45);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: c, size: 18),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(color: c, fontSize: 11)),
          ],
        ),
      ),
    );
  }

  Widget _buildSelectedCard(
    SkyHitTarget sel,
    RiseTransitSet? rts,
    Color accent,
  ) {
    return Container(
      key: const Key('star-finder-object-card'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  sel.name,
                  style: TextStyle(
                    color: accent,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              IconButton(
                icon: Icon(Icons.close, color: accent, size: 18),
                onPressed: () => setState(() => _selected = null),
                constraints: const BoxConstraints.tightFor(width: 28, height: 28),
                padding: EdgeInsets.zero,
              ),
            ],
          ),
          Text(
            '${sel.subtitle}${sel.magnitude != null ? '  •  Mag ${sel.magnitude!.toStringAsFixed(1)}' : ''}',
            style: TextStyle(color: accent.withValues(alpha: 0.75), fontSize: 12),
          ),
          const SizedBox(height: 4),
          Text(
            'Alt ${sel.altDeg.toStringAsFixed(1)}°  •  Az ${sel.azDeg.toStringAsFixed(1)}° (${AstronomyEngine.cardinalDirection(sel.azDeg)})',
            style: TextStyle(color: accent, fontSize: 13),
          ),
          if (rts != null) ...[
            const SizedBox(height: 4),
            Text(
              rts.alwaysUp
                  ? 'Circumpolar (always above horizon)'
                  : rts.alwaysDown
                      ? 'Below horizon all day'
                      : 'Rise ${_fmtLocal(rts.rise)}  •  Transit ${_fmtLocal(rts.transit)}  •  Set ${_fmtLocal(rts.set)}',
              style: TextStyle(color: accent.withValues(alpha: 0.75), fontSize: 12),
            ),
          ],
          if (_declinationDeg.abs() > 0.1) ...[
            const SizedBox(height: 2),
            Text(
              'True North (WMM2025 decl ${_declinationDeg >= 0 ? '+' : ''}${_declinationDeg.toStringAsFixed(1)}°)',
              style: TextStyle(color: accent.withValues(alpha: 0.5), fontSize: 10),
            ),
          ],
        ],
      ),
    );
  }
}

/// A label waiting to be placed by [placeSkyLabels].
class _PendingSkyLabel {
  final String text;
  final Offset anchor;
  final SkyLabelKind kind;
  final double magnitude;
  final double markerRadius;
  final Color color;
  final double fontSize;
  final bool bold;

  /// Index in the painter's hit-target list, or -1 (constellation names).
  final int hitIndex;

  _PendingSkyLabel({
    required this.text,
    required this.anchor,
    required this.kind,
    this.magnitude = 0.0,
    required this.markerRadius,
    required this.color,
    required this.fontSize,
    this.bold = false,
    this.hitIndex = -1,
  });
}

class _SkyDomePainter extends CustomPainter {
  final SkyCatalog? catalog;
  final Tle? issTle;
  final DateTime utc;
  final double lat;
  final double lon;
  final double viewAzDeg;
  final double viewAltDeg;
  final double fovDeg;
  final bool nightMode;
  final bool showGrid;
  final bool showConstellations;
  final bool cameraBackground;
  final List<SkyHitTarget> hitTargetsOut;
  final EdgeInsets viewPadding;
  final bool selectionCardVisible;
  final bool cameraNoteVisible;

  _SkyDomePainter({
    required this.catalog,
    required this.issTle,
    required this.utc,
    required this.lat,
    required this.lon,
    required this.viewAzDeg,
    required this.viewAltDeg,
    required this.fovDeg,
    required this.nightMode,
    required this.showGrid,
    required this.showConstellations,
    required this.cameraBackground,
    required this.hitTargetsOut,
    this.viewPadding = EdgeInsets.zero,
    this.selectionCardVisible = false,
    this.cameraNoteVisible = false,
  });

  // Stereographic-like tangent projection around (viewAzDeg, viewAltDeg)
  Offset? _project(double azDeg, double altDeg, Size size) {
    final az0 = viewAzDeg * AstronomyEngine.deg2rad;
    final alt0 = viewAltDeg * AstronomyEngine.deg2rad;
    final az = azDeg * AstronomyEngine.deg2rad;
    final alt = altDeg * AstronomyEngine.deg2rad;

    final cosAlt = math.cos(alt);
    final sinAlt = math.sin(alt);
    final cosAlt0 = math.cos(alt0);
    final sinAlt0 = math.sin(alt0);
    final dAz = az - az0;

    final cosC = sinAlt0 * sinAlt + cosAlt0 * cosAlt * math.cos(dAz);
    if (cosC <= 0.05) return null; // behind viewer

    final k = 2.0 / (1.0 + cosC); // stereographic conformal projection
    final xNorm = k * cosAlt * math.sin(dAz);
    final yNorm = k * (cosAlt0 * sinAlt - sinAlt0 * cosAlt * math.cos(dAz));

    final scale = (size.width / 2.0) / math.tan((fovDeg / 2.0) * AstronomyEngine.deg2rad);
    final sx = size.width / 2.0 + xNorm * scale;
    final sy = size.height / 2.0 - yNorm * scale;
    if (sx < -60 || sx > size.width + 60 || sy < -60 || sy > size.height + 60) {
      return null;
    }
    return Offset(sx, sy);
  }

  Color _starColor(double? bv) {
    if (nightMode) return const Color(0xFFFF4444);
    if (bv == null) return Colors.white;
    if (bv < 0.0) return const Color(0xFFBBD8FF);
    if (bv < 0.4) return const Color(0xFFEAF2FF);
    if (bv < 0.8) return const Color(0xFFFFF7E4);
    if (bv < 1.3) return const Color(0xFFFFD8A8);
    return const Color(0xFFFFB07C);
  }

  @override
  void paint(Canvas canvas, Size size) {
    hitTargetsOut.clear();

    // Deep sky gradient when camera is off
    if (!cameraBackground) {
      final grad = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: nightMode
            ? [const Color(0xFF140000), const Color(0xFF050000)]
            : [const Color(0xFF060B18), const Color(0xFF0E172A)],
      );
      canvas.drawRect(
        Offset.zero & size,
        Paint()..shader = grad.createShader(Offset.zero & size),
      );
    }

    final lineTint = nightMode ? const Color(0xFFFF3B3B) : Colors.lightBlueAccent;

    // 1. Alt/Az grid & horizon line
    if (showGrid) {
      final gridPaint = Paint()
        ..color = lineTint.withValues(alpha: 0.16)
        ..strokeWidth = 0.8
        ..style = PaintingStyle.stroke;

      // Altitude circles at 0°, 30°, 60°
      for (final alt in [0.0, 30.0, 60.0]) {
        final p = Paint()
          ..color = alt == 0.0
              ? lineTint.withValues(alpha: 0.55)
              : lineTint.withValues(alpha: 0.16)
          ..strokeWidth = alt == 0.0 ? 1.4 : 0.8
          ..style = PaintingStyle.stroke;
        Offset? prev;
        for (var az = 0.0; az <= 360.0; az += 5.0) {
          final pt = _project(az, alt, size);
          if (pt != null && prev != null && (pt - prev).distance < size.width * 0.5) {
            canvas.drawLine(prev, pt, p);
          }
          prev = pt;
        }
      }
      // Azimuth spokes every 45°
      for (var az = 0.0; az < 360.0; az += 45.0) {
        Offset? prev;
        for (var alt = 0.0; alt <= 88.0; alt += 6.0) {
          final pt = _project(az, alt, size);
          if (pt != null && prev != null && (pt - prev).distance < size.width * 0.5) {
            canvas.drawLine(prev, pt, gridPaint);
          }
          prev = pt;
        }
      }
    }

    // Horizon cardinal markers
    const cardinals = [
      (0.0, 'N'), (45.0, 'NE'), (90.0, 'E'), (135.0, 'SE'),
      (180.0, 'S'), (225.0, 'SW'), (270.0, 'W'), (315.0, 'NW'),
    ];
    for (final (az, lbl) in cardinals) {
      final pt = _project(az, 1.5, size);
      if (pt != null) {
        _drawLabel(
          canvas,
          lbl,
          pt,
          color: lbl == 'N'
              ? (nightMode ? const Color(0xFFFF4444) : Colors.orangeAccent)
              : (nightMode ? const Color(0xFFDD3333) : Colors.white70),
          fontSize: lbl.length == 1 ? 14 : 11,
          bold: lbl.length == 1,
        );
      }
    }

    // Precompute LST once for fast catalog projection
    final lst = AstronomyEngine.normDeg(AstronomyEngine.gastDeg(utc) + lon);
    final latRad = lat * AstronomyEngine.deg2rad;
    final sinLat = math.sin(latRad);
    final cosLat = math.cos(latRad);

    // Fast J2000->Date approximate precession delta for bulk rendering (exact precession used for bright stars/taps)
    final T = AstronomyEngine.julianCenturiesTT(utc);
    final mPrecDeg = (1.2812323 * T + 0.0003879 * T * T);
    final nPrecDeg = (0.5567530 * T - 0.0001185 * T * T);

    HorizontalCoords fastStarHor(double raJ2000, double decJ2000) {
      final raRad = raJ2000 * AstronomyEngine.deg2rad;
      final decRad = decJ2000 * AstronomyEngine.deg2rad;
      final ra = raJ2000 + mPrecDeg + nPrecDeg * math.sin(raRad) * math.tan(decRad).clamp(-10.0, 10.0);
      final dec = (decJ2000 + nPrecDeg * math.cos(raRad)).clamp(-89.99, 89.99);
      final ha = AstronomyEngine.angleDiffDeg(lst, ra) * AstronomyEngine.deg2rad;
      final dR = dec * AstronomyEngine.deg2rad;
      final sinA = sinLat * math.sin(dR) + cosLat * math.cos(dR) * math.cos(ha);
      final trueAlt = math.asin(sinA.clamp(-1.0, 1.0)) * AstronomyEngine.rad2deg;
      final az = AstronomyEngine.normDeg(
        math.atan2(
              -math.sin(ha) * math.cos(dR),
              math.sin(dR) * cosLat - math.cos(dR) * sinLat * math.cos(ha),
            ) *
            AstronomyEngine.rad2deg,
      );
      return HorizontalCoords(
        azimuthDeg: az,
        altitudeDeg: trueAlt + AstronomyEngine.atmosphericRefractionDeg(trueAlt),
        trueAltitudeDeg: trueAlt,
      );
    }

    // Labels are collected here and placed together (with collision
    // avoidance) after every object has been drawn.
    final pendingLabels = <_PendingSkyLabel>[];

    // 2. Constellation stick figures & names
    final cat = catalog;
    if (cat != null && showConstellations) {
      final cPaint = Paint()
        ..color = (nightMode ? const Color(0xFF991F1F) : const Color(0xFF4C7AA8))
            .withValues(alpha: 0.45)
        ..strokeWidth = 1.0;

      for (final c in cat.constellations) {
        for (final poly in c.lines) {
          Offset? prev;
          for (final pt in poly) {
            final hor = fastStarHor(pt.raDeg, pt.decDeg);
            final screen = _project(hor.azimuthDeg, hor.altitudeDeg, size);
            if (screen != null && prev != null && (screen - prev).distance < size.width * 0.6) {
              canvas.drawLine(prev, screen, cPaint);
            }
            prev = screen;
          }
        }
        final centerHor = fastStarHor(c.centerRaDeg, c.centerDecDeg);
        if (centerHor.altitudeDeg > -5) {
          final cpt = _project(centerHor.azimuthDeg, centerHor.altitudeDeg, size);
          if (cpt != null) {
            pendingLabels.add(_PendingSkyLabel(
              text: c.name.toUpperCase(),
              anchor: cpt,
              kind: SkyLabelKind.constellation,
              markerRadius: 0.0,
              color: (nightMode ? const Color(0xFFCC3333) : const Color(0xFF7CA7D9))
                  .withValues(alpha: 0.7),
              fontSize: 9.5,
            ));
          }
        }
      }
    }

    // 3. Stars (Yale BSC5 down to mag 5.5)
    if (cat != null) {
      for (final s in cat.stars) {
        final hor = s.mag <= 2.5
            ? AstronomyEngine.starPosition(
                raJ2000Deg: s.raDeg,
                decJ2000Deg: s.decDeg,
                pmRaArcsecYr: s.pmRa,
                pmDecArcsecYr: s.pmDec,
                utc: utc,
                latDeg: lat,
                lonDeg: lon,
              )
            : fastStarHor(s.raDeg, s.decDeg);
        if (hor.altitudeDeg < -5.0) continue;
        final pt = _project(hor.azimuthDeg, hor.altitudeDeg, size);
        if (pt == null) continue;

        final radius = (4.0 - s.mag * 0.55).clamp(0.9, 4.5);
        canvas.drawCircle(pt, radius, Paint()..color = _starColor(s.bv));

        var hitIndex = -1;
        if (s.mag <= 3.5 || s.name.isNotEmpty) {
          hitIndex = hitTargetsOut.length;
          hitTargetsOut.add(SkyHitTarget(
            screenPos: pt,
            name: s.displayName,
            subtitle: 'Star (HR ${s.hr}${s.designation.isNotEmpty ? ' • ${s.designation}' : ''})',
            magnitude: s.mag,
            azDeg: hor.azimuthDeg,
            altDeg: hor.altitudeDeg,
            star: s,
          ));
        }
        if (s.name.isNotEmpty && s.mag <= 2.2) {
          pendingLabels.add(_PendingSkyLabel(
            text: s.name,
            anchor: pt,
            kind: SkyLabelKind.star,
            magnitude: s.mag,
            markerRadius: radius,
            color: (nightMode ? const Color(0xFFFF6666) : Colors.white70),
            fontSize: 10.5,
            hitIndex: hitIndex,
          ));
        }
      }
    }

    // 4. Solar System bodies (Sun, Moon with phase, Planets)
    const planetColors = {
      CelestialBody.sun: Color(0xFFFFE066),
      CelestialBody.moon: Color(0xFFEAECEF),
      CelestialBody.mercury: Color(0xFFD0C8BE),
      CelestialBody.venus: Color(0xFFFFF4D6),
      CelestialBody.mars: Color(0xFFFF7B54),
      CelestialBody.jupiter: Color(0xFFE8C8A0),
      CelestialBody.saturn: Color(0xFFEBD99E),
    };

    for (final body in CelestialBody.values) {
      final pos = AstronomyEngine.bodyPosition(
        body: body,
        utc: utc,
        latDeg: lat,
        lonDeg: lon,
      );
      if (pos.horizontal.altitudeDeg < -8.0) continue;
      final pt = _project(pos.horizontal.azimuthDeg, pos.horizontal.altitudeDeg, size);
      if (pt == null) continue;

      final color = nightMode
          ? const Color(0xFFFF4444)
          : (planetColors[body] ?? Colors.amberAccent);

      final moonPhase = body == CelestialBody.moon ? AstronomyEngine.moonPhase(utc) : null;
      if (moonPhase != null) {
        _drawMoonDisc(canvas, pt, 10.0, moonPhase, color);
      } else if (body == CelestialBody.sun) {
        canvas.drawCircle(pt, 11.0, Paint()..color = color.withValues(alpha: 0.25));
        canvas.drawCircle(pt, 6.5, Paint()..color = color);
      } else {
        canvas.drawCircle(pt, 5.0, Paint()..color = color.withValues(alpha: 0.25));
        canvas.drawCircle(pt, 3.5, Paint()..color = color);
      }

      final hitIndex = hitTargetsOut.length;
      hitTargetsOut.add(SkyHitTarget(
        screenPos: pt,
        name: body.label,
        subtitle: body == CelestialBody.moon
            ? 'Moon • ${moonPhase!.phaseName} (${moonPhase.illuminationPercent}%)'
            : (body == CelestialBody.sun ? 'Star (Solar System)' : 'Planet'),
        magnitude: pos.magnitude,
        azDeg: pos.horizontal.azimuthDeg,
        altDeg: pos.horizontal.altitudeDeg,
        body: body,
      ));
      pendingLabels.add(_PendingSkyLabel(
        text: body.label,
        anchor: pt,
        kind: SkyLabelKind.body,
        magnitude: pos.magnitude,
        markerRadius: moonPhase != null ? 10.0 : (body == CelestialBody.sun ? 11.0 : 5.0),
        color: color,
        fontSize: 12,
        bold: true,
        hitIndex: hitIndex,
      ));
    }

    // 5. ISS if currently above horizon
    if (issTle != null) {
      final prop = Sgp4Propagator(issTle!);
      final la = prop.lookAngles(utc: utc, latDeg: lat, lonDeg: lon);
      if (la != null && la.elevationDeg > 0.0) {
        final pt = _project(la.azimuthDeg, la.elevationDeg, size);
        if (pt != null) {
          final c = nightMode ? const Color(0xFFFF5555) : Colors.cyanAccent;
          canvas.drawRect(
            Rect.fromCenter(center: pt, width: 8, height: 8),
            Paint()
              ..color = c
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.6,
          );
          final hitIndex = hitTargetsOut.length;
          hitTargetsOut.add(SkyHitTarget(
            screenPos: pt,
            name: 'ISS (ZARYA)',
            subtitle: 'Space Station • Range ${la.rangeKm.round()} km • ${la.sunlit ? 'Sunlit' : 'In shadow'}',
            azDeg: la.azimuthDeg,
            altDeg: la.elevationDeg,
            isIss: true,
          ));
          pendingLabels.add(_PendingSkyLabel(
            text: 'ISS',
            anchor: pt,
            kind: SkyLabelKind.body,
            magnitude: -3.0,
            markerRadius: 6.0,
            color: c,
            fontSize: 11,
            bold: true,
            hitIndex: hitIndex,
          ));
        }
      }
    }

    _placeAndDrawLabels(canvas, size, pendingLabels);
  }

  /// Measures, places (greedy collision avoidance) and draws the collected
  /// labels, then stores each drawn rectangle on its hit target so a tap on a
  /// label selects that object.
  void _placeAndDrawLabels(
    Canvas canvas,
    Size size,
    List<_PendingSkyLabel> pending,
  ) {
    final painters = <TextPainter>[];
    final requests = <SkyLabelRequest>[];
    for (var i = 0; i < pending.length; i++) {
      final l = pending[i];
      final tp = TextPainter(
        text: TextSpan(
          text: l.text,
          style: TextStyle(
            color: l.color,
            fontSize: l.fontSize,
            fontWeight: l.bold ? FontWeight.bold : FontWeight.normal,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painters.add(tp);
      requests.add(SkyLabelRequest(
        id: i,
        kind: l.kind,
        anchor: l.anchor,
        size: Size(tp.width, tp.height),
        markerRadius: l.markerRadius,
        magnitude: l.magnitude,
      ));
    }
    final placed = placeSkyLabels(
      labels: requests,
      screenSize: size,
      exclusionZones: starFinderExclusionZones(
        screenSize: size,
        topInset: viewPadding.top,
        bottomInset: viewPadding.bottom,
        selectionCardVisible: selectionCardVisible,
        cameraNoteVisible: cameraNoteVisible,
      ),
    );
    for (final p in placed) {
      final i = p.request.id as int;
      painters[i].paint(canvas, p.rect.topLeft);
      final hi = pending[i].hitIndex;
      if (hi >= 0) {
        hitTargetsOut[hi] = hitTargetsOut[hi].withLabelRect(p.rect);
      }
    }
  }

  void _drawMoonDisc(
    Canvas canvas,
    Offset center,
    double r,
    MoonPhaseInfo phase,
    Color litColor,
  ) {
    // Dark disc background
    canvas.drawCircle(center, r, Paint()..color = const Color(0xFF1E222D));
    // Illuminated portion approximation using limb & terminator ellipse
    final k = phase.illuminatedFraction;
    final waxing = phase.isWaxing;
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: center, radius: r)));
    // Draw lit half
    final litRect = waxing
        ? Rect.fromLTRB(center.dx, center.dy - r, center.dx + r, center.dy + r)
        : Rect.fromLTRB(center.dx - r, center.dy - r, center.dx, center.dy + r);
    canvas.drawRect(litRect, Paint()..color = litColor);
    // Terminator ellipse width = r * |2k - 1|
    final termW = r * (2.0 * k - 1.0).abs();
    final termColor = k >= 0.5 ? litColor : const Color(0xFF1E222D);
    canvas.drawOval(
      Rect.fromCenter(center: center, width: termW * 2, height: r * 2),
      Paint()..color = termColor,
    );
    canvas.restore();
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..color = litColor.withValues(alpha: 0.6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8,
    );
  }

  /// Draws a label and returns the screen rect it occupies.
  Rect _drawLabel(
    Canvas canvas,
    String text,
    Offset pos, {
    required Color color,
    double fontSize = 11,
    bool bold = false,
    bool center = true,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: bold ? FontWeight.bold : FontWeight.normal,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final offset = center
        ? Offset(pos.dx - tp.width / 2, pos.dy - tp.height / 2)
        : pos;
    tp.paint(canvas, offset);
    return offset & Size(tp.width, tp.height);
  }

  @override
  bool shouldRepaint(covariant _SkyDomePainter old) => true;
}
