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

/// Full-screen AR Compass mode with live camera feed, 360° heading ring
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
                      child: Padding(
                        padding: const EdgeInsets.only(top: 180),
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
            painter: _ArCompassRingPainter(
              headingDeg: _headingDeg,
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

class _ArCompassRingPainter extends CustomPainter {
  final double headingDeg;
  final double? targetBearingDeg;
  final String? targetName;

  _ArCompassRingPainter({
    required this.headingDeg,
    this.targetBearingDeg,
    this.targetName,
  });

  static const _labels = <int, String>{
    0: 'N',
    45: 'NE',
    90: 'E',
    135: 'SE',
    180: 'S',
    225: 'SW',
    270: 'W',
    315: 'NW',
  };

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height * 0.46;
    const bandH = 68.0;
    const fovHorizDeg = 70.0; // degrees across full screen width
    final pxPerDeg = size.width / fovHorizDeg;

    // Translucent horizontal ring band
    canvas.drawRect(
      Rect.fromLTWH(0, cy - bandH / 2, size.width, bandH),
      Paint()..color = Colors.black.withValues(alpha: 0.45),
    );
    canvas.drawLine(
      Offset(0, cy - bandH / 2),
      Offset(size.width, cy - bandH / 2),
      Paint()..color = Colors.white24..strokeWidth = 1,
    );
    canvas.drawLine(
      Offset(0, cy + bandH / 2),
      Offset(size.width, cy + bandH / 2),
      Paint()..color = Colors.white24..strokeWidth = 1,
    );

    // Draw ticks every 1°, 5°, 10° across visible ±40° window
    final startDeg = (headingDeg - fovHorizDeg / 2 - 2).floor();
    final endDeg = (headingDeg + fovHorizDeg / 2 + 2).ceil();

    for (var d = startDeg; d <= endDeg; d++) {
      final norm = ((d % 360) + 360) % 360;
      final delta = d - headingDeg;
      final x = size.width / 2 + delta * pxPerDeg;
      if (x < -10 || x > size.width + 10) continue;

      final isCardinal = norm % 45 == 0;
      final isMajor = norm % 10 == 0;
      final isMid = norm % 5 == 0;

      final tickH = isCardinal ? 22.0 : (isMajor ? 16.0 : (isMid ? 11.0 : 6.0));
      final tickColor = norm == 0
          ? Colors.orangeAccent
          : (isMajor ? Colors.white : Colors.white54);

      canvas.drawLine(
        Offset(x, cy + bandH / 2 - tickH),
        Offset(x, cy + bandH / 2),
        Paint()
          ..color = tickColor
          ..strokeWidth = isCardinal ? 2.2 : (isMajor ? 1.5 : 0.9),
      );

      final cardinal = _labels[norm];
      if (cardinal != null) {
        _drawText(
          canvas,
          cardinal,
          Offset(x, cy - 12),
          color: norm == 0 ? Colors.orangeAccent : Colors.white,
          fontSize: cardinal.length == 1 ? 18 : 14,
          bold: true,
        );
      } else if (norm % 30 == 0) {
        _drawText(
          canvas,
          '$norm°',
          Offset(x, cy - 10),
          color: Colors.white70,
          fontSize: 11,
        );
      }
    }

    // Optional waypoint/target bearing marker
    if (targetBearingDeg != null) {
      final delta = AstronomyEngine.angleDiffDeg(targetBearingDeg!, headingDeg);
      final x = (size.width / 2 + delta * pxPerDeg).clamp(16.0, size.width - 16.0);
      final markerPaint = Paint()..color = Colors.lightGreenAccent;
      final tri = Path()
        ..moveTo(x, cy - bandH / 2 - 2)
        ..lineTo(x - 7, cy - bandH / 2 - 14)
        ..lineTo(x + 7, cy - bandH / 2 - 14)
        ..close();
      canvas.drawPath(tri, markerPaint);
      if (targetName != null && targetName!.isNotEmpty) {
        _drawText(
          canvas,
          targetName!,
          Offset(x, cy - bandH / 2 - 24),
          color: Colors.lightGreenAccent,
          fontSize: 11,
          bold: true,
        );
      }
    }

    // Center vertical reticle line + crosshair
    final cx = size.width / 2;
    canvas.drawLine(
      Offset(cx, cy - bandH / 2 - 12),
      Offset(cx, cy + bandH / 2 + 12),
      Paint()..color = Colors.orangeAccent..strokeWidth = 2.0,
    );
    canvas.drawCircle(
      Offset(cx, cy),
      5,
      Paint()
        ..color = Colors.orangeAccent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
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
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant _ArCompassRingPainter old) =>
      old.headingDeg != headingDeg ||
      old.targetBearingDeg != targetBearingDeg ||
      old.targetName != targetName;
}
