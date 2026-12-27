import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../../services/sky/astronomy_engine.dart';
import '../../services/sky/wmm2025.dart';

/// Formats a heading in degrees into degrees and arcminutes, e.g. 274°18′.
String formatDegreesArcminutes(double headingDeg) {
  final norm = AstronomyEngine.normDeg(headingDeg);
  var deg = norm.floor();
  var arcmin = ((norm - deg) * 60.0).round();
  if (arcmin >= 60) {
    arcmin = 0;
    deg = (deg + 1) % 360;
  }
  return '${deg.toString().padLeft(3, '0')}°${arcmin.toString().padLeft(2, '0')}′';
}

/// Full-screen AR Compass mode with live camera feed, 360° horizon ring drawn
/// in perspective around the viewer (the user stands inside the circle), with
/// (N/NE/E/SE/S/SW/W/NW + 1°/5°/10° ticks), degrees + arcminutes reticle with
/// explicit sensor accuracy, True/Magnetic toggle (NOAA WMM2025 declination),
/// calibration hint, pitch readout, and optional active waypoint bearing marker.
class ArCompassScreen extends StatefulWidget {
  final double lat;
  final double lon;
  final double? targetBearingDeg;
  final String? targetName;

  const ArCompassScreen({
    super.key,
    required this.lat,
    required this.lon,
    this.targetBearingDeg,
    this.targetName,
  });

  @override
  State<ArCompassScreen> createState() => _ArCompassScreenState();
}

class _ArCompassScreenState extends State<ArCompassScreen> {
  CameraController? _cameraController;
  bool _cameraReady = false;
  String? _cameraNote;

  StreamSubscription<CompassEvent>? _compassSub;
  StreamSubscription<AccelerometerEvent>? _accelSub;

  /// True = True North (default), False = Magnetic North.
  bool _trueNorth = true;
  late final double _declinationDeg;

  double _headingDeg = 0.0;
  bool _hasCompassSignal = false;
  double? _accuracyDeg;
  double _pitchDeg = 0.0;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    _declinationDeg = Wmm2025.declinationDeg(
      latDeg: widget.lat,
      lonDeg: widget.lon,
      dateTime: DateTime.now().toUtc(),
    );
    _initCamera();
    _startSensors();
  }

  Future<void> _initCamera() async {
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) {
        if (mounted) {
          setState(() => _cameraNote = 'Camera unavailable on this device');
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
        _cameraReady = true;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _cameraNote = 'Camera preview unavailable');
      }
    }
  }

  void _startSensors() {
    try {
      _compassSub = FlutterCompass.events?.listen((event) {
        final raw = event.heading;
        if (raw == null || raw.isNaN) return;
        // On iOS, flutter_compass returns CoreLocation trueHeading (when location
        // is authorized). On Android, it returns magnetic heading, so we apply
        // NOAA WMM2025 declination for True North.
        double adjusted;
        if (Platform.isIOS) {
          adjusted = _trueNorth ? raw : (raw - _declinationDeg);
        } else {
          adjusted = _trueNorth ? (raw + _declinationDeg) : raw;
        }
        adjusted = AstronomyEngine.normDeg(adjusted);

        // Circular EMA smoothing (alpha = 0.2) to prevent jitter
        if (!_hasCompassSignal) {
          _headingDeg = adjusted;
          _hasCompassSignal = true;
        } else {
          final diff = AstronomyEngine.angleDiffDeg(adjusted, _headingDeg);
          _headingDeg = AstronomyEngine.normDeg(_headingDeg + 0.2 * diff);
        }

        final acc = event.accuracy;
        if (mounted) {
          setState(() {
            _accuracyDeg = (acc != null && acc > 0) ? acc : null;
          });
        }
      }, onError: (_) {});
    } catch (_) {}

    try {
      _accelSub = accelerometerEventStream().listen((e) {
        final g = math.sqrt(e.x * e.x + e.y * e.y + e.z * e.z);
        if (g < 1.0) return;
        final pitch = math.asin((-e.z / g).clamp(-1.0, 1.0)) * AstronomyEngine.rad2deg;
        if (mounted) {
          setState(() => _pitchDeg = _pitchDeg + 0.2 * (pitch - _pitchDeg));
        }
      }, onError: (_) {});
    } catch (_) {}
  }

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    _compassSub?.cancel();
    _accelSub?.cancel();
    _cameraController?.dispose();
    super.dispose();
  }

  bool get _needsCalibration =>
      !_hasCompassSignal || _accuracyDeg == null || _accuracyDeg! > 15.0;

  @override
  Widget build(BuildContext context) {
    final declSign = _declinationDeg >= 0 ? 'E' : 'W';
    final declStr =
        '${_declinationDeg.abs().toStringAsFixed(1)}° $declSign (WMM2025)';
    final accuracyLabel = _accuracyDeg != null
        ? '±${_accuracyDeg!.round()}°'
        : '±?°';

    return Scaffold(
      key: const Key('ar-compass-screen'),
      backgroundColor: const Color(0xFF0A0D12),
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (_cameraReady && _cameraController != null)
            CameraPreview(_cameraController!)
          else
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFF101826), Color(0xFF090C10)],
                ),
              ),
              child: _cameraNote != null
                  ? Center(
                      child: Align(
                        alignment: const Alignment(0, 0.72),
                        child: Text(
                          _cameraNote!,
                          style: const TextStyle(color: Colors.white38, fontSize: 13),
                        ),
                      ),
                    )
                  : null,
            ),

          // Full-screen AR heading ring + center reticle overlay
          CustomPaint(
            painter: ArCompassRingPainter(
              headingDeg: _headingDeg,
              pitchDeg: _pitchDeg,
              targetBearingDeg: widget.targetBearingDeg,
              targetName: widget.targetName,
            ),
          ),

          // Top bar: back + True/Mag toggle + declination
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            left: 12,
            right: 12,
            child: Row(
              children: [
                Material(
                  color: Colors.black54,
                  shape: const CircleBorder(),
                  child: IconButton(
                    icon: const Icon(Icons.arrow_back, color: Colors.white),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
                const SizedBox(width: 8),
                const Text(
                  'AR Compass',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                SegmentedButton<bool>(
                  key: const Key('ar-compass-north-toggle'),
                  segments: const [
                    ButtonSegment(value: true, label: Text('True')),
                    ButtonSegment(value: false, label: Text('Mag')),
                  ],
                  selected: {_trueNorth},
                  onSelectionChanged: (s) {
                    final nextTrue = s.first;
                    if (nextTrue == _trueNorth) return;
                    setState(() {
                      _trueNorth = nextTrue;
                      if (_hasCompassSignal) {
                        _headingDeg = AstronomyEngine.normDeg(
                          _headingDeg + (nextTrue ? _declinationDeg : -_declinationDeg),
                        );
                      }
                    });
                  },
                  style: ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    backgroundColor: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.selected)
                          ? Colors.orangeAccent
                          : Colors.black54,
                    ),
                    foregroundColor: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.selected)
                          ? Colors.black
                          : Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Center numeric reticle readout (degrees + arcminutes + accuracy)
          Positioned(
            top: MediaQuery.of(context).padding.top + 76,
            left: 0,
            right: 0,
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.orangeAccent.withValues(alpha: 0.6)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        formatDegreesArcminutes(_headingDeg),
                        key: const Key('ar-compass-heading-readout'),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 32,
                          fontWeight: FontWeight.bold,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        AstronomyEngine.cardinal8(_headingDeg),
                        style: const TextStyle(
                          color: Colors.orangeAccent,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        accuracyLabel,
                        style: TextStyle(
                          color: _needsCalibration ? Colors.amberAccent : Colors.white70,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '${_trueNorth ? 'True North' : 'Magnetic North'}  •  Decl $declStr  •  Tilt ${_pitchDeg >= 0 ? '+' : ''}${_pitchDeg.toStringAsFixed(1)}°',
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    shadows: [Shadow(color: Colors.black, blurRadius: 4)],
                  ),
                ),
              ],
            ),
          ),

          // Calibration hint when accuracy is poor or compass unavailable
          if (_needsCalibration)
            Positioned(
              left: 20,
              right: 20,
              bottom: MediaQuery.of(context).padding.bottom + 24,
              child: Container(
                key: const Key('ar-compass-calibration-hint'),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.78),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.amberAccent.withValues(alpha: 0.5)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.screen_rotation, color: Colors.amberAccent, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _hasCompassSignal
                            ? 'Low compass accuracy ($accuracyLabel). Move phone in a figure 8 to calibrate.'
                            : 'Waiting for compass sensor — move phone in a figure 8 to calibrate.',
                        style: const TextStyle(color: Colors.white, fontSize: 12.5),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}


/// Geometry of the AR compass horizon ring: a perspective ellipse around the
/// viewer. The direction the user faces (front) is at the top of the ellipse,
/// bearings increase clockwise (to the right), and the far side of the ring is
/// foreshortened by perspective.
class ArCompassRingLayout {
  final Size size;
  final double headingDeg;

  /// Device pitch in degrees: 0 = held upright facing the horizon,
  /// negative = tilted down toward the ground.
  final double pitchDeg;

  late final Offset center;
  late final double radiusX;
  late final double radiusY;

  /// Perspective foreshortening of the far (front) half, 0..1.
  late final double perspective;

  ArCompassRingLayout({
    required this.size,
    required this.headingDeg,
    this.pitchDeg = 0,
  }) {
    // Positive when the phone is tilted down toward the ground.
    final tiltDown = (-pitchDeg).clamp(-30.0, 75.0);
    final open = ((tiltDown + 15.0) / 90.0).clamp(0.0, 1.0);
    radiusX = math.min(size.width * 0.41, size.height * 0.24);
    // Flat ellipse at eye level; opens up as the phone tilts down.
    radiusY = radiusX * (0.34 + 0.46 * open);
    perspective = 0.22 - 0.10 * open;
    // Tilting down raises the horizon on screen.
    final shift = (tiltDown / 75.0).clamp(-0.4, 1.0);
    center = Offset(size.width / 2, size.height * (0.60 - 0.08 * shift));
  }

  static const Map<int, String> cardinalLabels = <int, String>{
    0: 'N',
    45: 'NE',
    90: 'E',
    135: 'SE',
    180: 'S',
    225: 'SW',
    270: 'W',
    315: 'NW',
  };

  /// Signed clockwise angle from the current heading to [bearingDeg], -180..180.
  double relativeDeg(double bearingDeg) =>
      AstronomyEngine.angleDiffDeg(bearingDeg, headingDeg);

  /// Screen position of [bearingDeg] on the ring at radial [scale]
  /// (1.0 = on the ring line, <1 inside, >1 outside).
  Offset pointForBearing(double bearingDeg, {double scale = 1.0}) {
    final d = relativeDeg(bearingDeg) * math.pi / 180.0;
    final c = math.cos(d);
    // Perspective: compress the far half (front) toward the centre.
    final persp = c >= 0 ? 1.0 - perspective * c : 1.0 + perspective * 0.35 * (-c);
    return Offset(
      center.dx + radiusX * scale * math.sin(d) * (c >= 0 ? 1.0 - perspective * 0.5 * c : 1.0),
      center.dy - radiusY * scale * c * persp,
    );
  }

  /// Positions of the eight cardinal / intercardinal labels.
  List<({String text, int bearing, Offset position})> cardinalLabelPositions() => [
        for (final e in cardinalLabels.entries)
          (
            text: e.value,
            bearing: e.key,
            position: pointForBearing(e.key.toDouble(), scale: 0.80),
          ),
      ];

  /// The ring outline as a closed path.
  Path ringPath({double scale = 1.0}) {
    final path = Path();
    for (var d = 0; d <= 360; d += 2) {
      final p = pointForBearing(headingDeg + d, scale: scale);
      if (d == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    path.close();
    return path;
  }
}

class ArCompassRingPainter extends CustomPainter {
  final double headingDeg;
  final double pitchDeg;
  final double? targetBearingDeg;
  final String? targetName;

  ArCompassRingPainter({
    required this.headingDeg,
    this.pitchDeg = 0,
    this.targetBearingDeg,
    this.targetName,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final layout = ArCompassRingLayout(
      size: size,
      headingDeg: headingDeg,
      pitchDeg: pitchDeg,
    );
    final c = layout.center;

    // Ground disc inside the ring, so the viewer reads as standing inside it.
    final disc = layout.ringPath();
    canvas.drawPath(
      disc,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.orangeAccent.withValues(alpha: 0.05),
            Colors.white.withValues(alpha: 0.07),
          ],
        ).createShader(disc.getBounds()),
    );

    // Ring outline: far half slightly dimmer for depth.
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..color = Colors.white.withValues(alpha: 0.75);
    canvas.drawPath(disc, ringPaint);
    canvas.drawPath(
      layout.ringPath(scale: 0.93),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = Colors.white.withValues(alpha: 0.22),
    );

    // Ticks every 5°, longer every 10°, longest at the 8 compass points.
    for (var d = 0; d < 360; d += 5) {
      final isPoint = d % 45 == 0;
      final isTen = d % 10 == 0;
      final inner = isPoint ? 0.90 : (isTen ? 0.945 : 0.965);
      final outer = layout.pointForBearing(d.toDouble());
      final innerPt = layout.pointForBearing(d.toDouble(), scale: inner);
      canvas.drawLine(
        innerPt,
        outer,
        Paint()
          ..color = d == 0
              ? Colors.orangeAccent
              : (isPoint ? Colors.white : (isTen ? Colors.white70 : Colors.white38))
          ..strokeWidth = isPoint ? 2.2 : (isTen ? 1.3 : 0.8)
          ..strokeCap = StrokeCap.round,
      );

      // Degree labels every 30°, except where a compass-point label sits.
      if (d % 30 == 0 && d % 45 != 0) {
        final lp = layout.pointForBearing(d.toDouble(), scale: 1.09);
        _drawText(canvas, '$d°', lp, color: Colors.white70, fontSize: 11);
      }
    }

    // Eight compass-point labels inside the ring.
    for (final l in layout.cardinalLabelPositions()) {
      final isNorth = l.bearing == 0;
      _drawText(
        canvas,
        l.text,
        l.position,
        color: isNorth ? Colors.orangeAccent : Colors.white,
        fontSize: l.text.length == 1 ? 20 : 15,
        bold: true,
      );
    }

    // Viewer position at the centre, with a sight line to the front of the ring.
    final front = layout.pointForBearing(headingDeg);
    canvas.drawLine(
      c,
      front,
      Paint()
        ..color = Colors.orangeAccent.withValues(alpha: 0.55)
        ..strokeWidth = 1.4,
    );
    canvas.drawCircle(c, 9, Paint()..color = Colors.orangeAccent.withValues(alpha: 0.18));
    canvas.drawCircle(
      c,
      6,
      Paint()
        ..color = Colors.orangeAccent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );
    canvas.drawCircle(c, 2.2, Paint()..color = Colors.orangeAccent);

    // Front heading marker: a lubber line fixed at the front of the ring with
    // an index triangle pointing inward at the current heading. The heading in
    // degrees and arc-minutes is shown in the large readout above.
    final fx = c.dx;
    final lubberTop = front.dy - 34;
    canvas.drawLine(
      Offset(fx, lubberTop),
      Offset(fx, front.dy - 1),
      Paint()
        ..color = Colors.orangeAccent
        ..strokeWidth = 2.0,
    );
    final tri = Path()
      ..moveTo(fx, front.dy - 1)
      ..lineTo(fx - 8, front.dy - 15)
      ..lineTo(fx + 8, front.dy - 15)
      ..close();
    canvas.drawPath(tri, Paint()..color = Colors.orangeAccent);

    // Optional waypoint/target bearing marker on the ring.
    if (targetBearingDeg != null) {
      final onRing = layout.pointForBearing(targetBearingDeg!);
      final outside = layout.pointForBearing(targetBearingDeg!, scale: 1.06);
      final dir = outside - layout.center;
      final len = dir.distance == 0 ? 1.0 : dir.distance;
      final unit = dir / len;
      final tipT = onRing;
      final backT = onRing + unit * 14;
      final perp = Offset(-unit.dy, unit.dx);
      final marker = Path()
        ..moveTo(tipT.dx, tipT.dy)
        ..lineTo(backT.dx + perp.dx * 7, backT.dy + perp.dy * 7)
        ..lineTo(backT.dx - perp.dx * 7, backT.dy - perp.dy * 7)
        ..close();
      canvas.drawPath(marker, Paint()..color = Colors.lightGreenAccent);
      if (targetName != null && targetName!.isNotEmpty) {
        final lp = onRing + unit * 28;
        _drawText(
          canvas,
          targetName!,
          lp,
          color: Colors.lightGreenAccent,
          fontSize: 11,
          bold: true,
        );
      }
    }
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset center, {
    required Color color,
    double fontSize = 12,
    bool bold = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: bold ? FontWeight.bold : FontWeight.normal,
          shadows: const [Shadow(color: Colors.black, blurRadius: 3)],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant ArCompassRingPainter old) =>
      old.headingDeg != headingDeg ||
      old.pitchDeg != pitchDeg ||
      old.targetBearingDeg != targetBearingDeg ||
      old.targetName != targetName;
}
