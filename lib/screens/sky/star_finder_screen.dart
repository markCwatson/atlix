import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart' as perm;
import 'package:flutter_compass/flutter_compass.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../../services/sky/astronomy_engine.dart';
import '../../services/sky/iss_tle_service.dart';
import '../../services/sky/sgp4.dart';
import '../../services/sky/camera_fov_service.dart';
import '../../services/sky/sky_label_layout.dart';
import '../../services/sky/sky_layers.dart';
import '../../services/sky/sky_projection.dart';
import '../../services/sky/sky_scene.dart';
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
/// Sensor-driven attitude tracking with time-based smoothing, manual
/// drag/pinch exploration (automatic fallback when sensors are unavailable),
/// live rear camera background by default (camera AR), a detail stepper
/// (Simple, More, Lots, Full), a layer filter sheet, alt/az grid, night (red)
/// mode, and tap-to-inspect object info with rise/transit/set times.
///
/// Performance: sky positions (RA/Dec to alt/az) are computed into a
/// [SkyScene] only when the time, location or visible layers change. Sensor
/// frames only re-project the cached scene through a [SkyProjector], and the
/// sky canvas repaints from a [ValueNotifier] without rebuilding the widget
/// tree. Hidden layers are not computed.
class StarFinderScreen extends StatefulWidget {
  final double lat;
  final double lon;
  final DateTime? initialUtc;

  /// Overrides preference loading (tests).
  final StarFinderPrefs? initialPrefs;

  const StarFinderScreen({
    super.key,
    required this.lat,
    required this.lon,
    this.initialUtc,
    this.initialPrefs,
  });

  /// Stats of the most recent scene build (tests / benchmarks).
  @visibleForTesting
  static SkyComputeStats? debugLastStats;

  /// Per-paint durations in microseconds (benchmarks). Only recorded while
  /// [debugRecordPaintTimes] is true, so normal use never allocates a
  /// stopwatch or grows this list per frame.
  @visibleForTesting
  static final List<int> debugPaintUs = [];

  /// Benchmark flag: record each paint duration in [debugPaintUs]. Off by
  /// default (always off in release unless a benchmark turns it on).
  @visibleForTesting
  static bool debugRecordPaintTimes = false;

  /// Number of sky scene rebuilds since launch (tests / benchmarks).
  @visibleForTesting
  static int debugSceneBuilds = 0;

  @override
  State<StarFinderScreen> createState() => _StarFinderScreenState();
}

class _StarFinderScreenState extends State<StarFinderScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  SkyCatalog? _catalog;
  List<List<({double raDeg, double decDeg})>>? _boundaries;
  Tle? _issTle;
  late DateTime _utc;
  Timer? _clockTimer;
  Timer? _sensorTimeout;
  Timer? _sceneTimer;

  StarFinderPrefs _prefs = const StarFinderPrefs();
  bool _prefsLoaded = false;

  // View (degrees)
  double _manualAzDeg = 180.0;
  double _manualAltDeg = 35.0;
  double _manualFovDeg = 68.0;
  double _scaleStartFov = 68.0;
  Offset? _lastFocal;

  // Modes
  bool _sensorMode = true;
  bool _sensorsAvailable = false;
  bool _nightMode = false;

  // Camera
  CameraController? _cameraController;
  bool _cameraEnabled = false;
  bool _cameraStarting = false;
  bool _cameraDenied = false;
  String? _cameraStatusNote;
  bool _cameraUserToggled = false;
  double? _cameraLandscapeFovDeg;

  // Sensors
  StreamSubscription<CompassEvent>? _compassSub;
  StreamSubscription<AccelerometerEvent>? _accelSub;
  double? _targetAz;
  double? _targetAlt;
  double _displayAz = 180.0;
  double _displayAlt = 35.0;
  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;
  late final double _declinationDeg;

  /// Pose used by the painter; updated without rebuilding the widget tree.
  final ValueNotifier<_SkyPose> _pose = ValueNotifier(const _SkyPose(180, 35, 68));

  /// Scene used by the painter.
  final ValueNotifier<SkyScene> _scene = ValueNotifier(SkyScene.empty);
  final SkyComputeStats _stats = SkyComputeStats();
  SkySceneBuilder? _builder;

  // Selection & hit targets
  final List<SkyHitTarget> _hitTargets = [];
  SkyHitTarget? _selected;
  RiseTransitSet? _selectedRts;

  final _SkyLabelCache _labelCache = _SkyLabelCache();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _utc = (widget.initialUtc ?? DateTime.now()).toUtc();
    _declinationDeg = Wmm2025.declinationDeg(
      latDeg: widget.lat,
      lonDeg: widget.lon,
      dateTime: _utc,
    );
    _ticker = createTicker(_onTick);
    _pose.value = _SkyPose(_manualAzDeg, _manualAltDeg, _manualFovDeg);
    if (widget.initialPrefs != null) {
      _applyPrefs(widget.initialPrefs!);
      _prefsLoaded = true;
    } else {
      StarFinderPrefsStore.load().then((p) {
        if (!mounted) return;
        setState(() {
          _applyPrefs(p);
          _prefsLoaded = true;
        });
        _rebuildScene();
        _maybeAutoStartCamera();
      });
    }
    _loadData();
    _startSensors();
    if (widget.initialUtc == null) {
      _clockTimer = Timer.periodic(const Duration(seconds: 10), (_) {
        if (!mounted) return;
        _utc = DateTime.now().toUtc();
        _rebuildScene();
      });
    }
    // Satellites move fast (ISS ~1 deg/s): refresh the scene more often, but
    // only while the satellite layer is on.
    _sceneTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!mounted || widget.initialUtc != null) return;
      if (_prefs.layers.satellites && _issTle != null) {
        _utc = DateTime.now().toUtc();
        _rebuildScene();
      }
    });
  }

  void _applyPrefs(StarFinderPrefs p) {
    _prefs = p;
    _nightMode = p.nightMode;
  }

  void _updatePrefs(StarFinderPrefs p) {
    setState(() => _prefs = p);
    StarFinderPrefsStore.save(p);
    _rebuildScene();
  }

  Future<void> _loadData() async {
    try {
      final cat = await StarCatalogService.load();
      if (mounted) _catalog = cat;
    } catch (_) {}
    try {
      final b = await ConstellationBoundaries.load();
      if (mounted) _boundaries = b;
    } catch (_) {}
    _rebuildScene();
    try {
      final tle = await IssTleService.instance.getTle();
      if (mounted && tle != null) {
        _issTle = tle;
        _rebuildScene();
      }
    } catch (_) {}
  }

  void _rebuildScene() {
    if (!mounted) return;
    _builder = SkySceneBuilder(
      catalog: _catalog,
      boundaries: _boundaries,
      issTle: _issTle,
      lat: widget.lat,
      lon: widget.lon,
      stats: _stats..reset(),
    );
    _scene.value = _builder!.build(utc: _utc, prefs: _prefs);
    StarFinderScreen.debugLastStats = _stats;
    StarFinderScreen.debugSceneBuilds++;
  }

  // ---------------------------------------------------------------- sensors

  void _startSensors() {
    _sensorTimeout = Timer(const Duration(milliseconds: 800), () {
      if (mounted && !_sensorsAvailable) {
        setState(() => _sensorMode = false);
        _syncPose();
      }
    });

    try {
      _compassSub = FlutterCompass.events?.listen((e) {
        final raw = e.heading;
        if (raw == null || raw.isNaN) return;
        _markSensorsAvailable();
        final az = AstronomyEngine.normDeg(Platform.isAndroid ? raw + _declinationDeg : raw);
        _targetAz = az;
        _ensureTicking();
      }, onError: (_) {});
    } catch (_) {}

    try {
      _accelSub = accelerometerEventStream(
        samplingPeriod: SensorInterval.gameInterval,
      ).listen((e) {
        final g = math.sqrt(e.x * e.x + e.y * e.y + e.z * e.z);
        if (g < 1.0) return;
        _markSensorsAvailable();
        // Device held upright in portrait: screen faces user, back camera
        // points at sky. Pitch above horizon ≈ asin(-z / g).
        _targetAlt = math.asin((-e.z / g).clamp(-1.0, 1.0)) * AstronomyEngine.rad2deg;
        _ensureTicking();
      }, onError: (_) {});
    } catch (_) {}
  }

  void _markSensorsAvailable() {
    if (_sensorsAvailable) return;
    _sensorsAvailable = true;
    if (mounted) setState(() {});
  }

  void _ensureTicking() {
    if (!_ticker.isActive && _sensorMode) {
      _lastTick = Duration.zero;
      _ticker.start();
    }
  }

  /// Time-based exponential smoothing toward the latest sensor target, run
  /// once per display frame. Stops when the view has settled.
  void _onTick(Duration elapsed) {
    final dt = _lastTick == Duration.zero
        ? 1 / 60
        : (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (!_sensorMode) {
      _ticker.stop();
      return;
    }
    // Time constant ~90 ms: smooth but responsive.
    final a = 1 - math.exp(-dt / 0.09);
    var settled = true;
    final tAz = _targetAz;
    if (tAz != null) {
      final diff = AstronomyEngine.angleDiffDeg(tAz, _displayAz);
      if (diff.abs() > 0.01) {
        _displayAz = AstronomyEngine.normDeg(_displayAz + a * diff);
        settled = false;
      } else {
        _displayAz = tAz;
      }
    }
    final tAlt = _targetAlt;
    if (tAlt != null) {
      final diff = tAlt - _displayAlt;
      if (diff.abs() > 0.01) {
        _displayAlt += a * diff;
        settled = false;
      } else {
        _displayAlt = tAlt;
      }
    }
    _syncPose();
    if (settled) _ticker.stop();
  }

  bool get _sensorActive => _sensorMode && _sensorsAvailable;

  double get _viewAz => _sensorActive ? _displayAz : _manualAzDeg;
  double get _viewAlt =>
      (_sensorActive ? _displayAlt : _manualAltDeg).clamp(-85.0, 89.0);

  double _effectiveFov(Size size) {
    if (_cameraEnabled && _cameraController?.value.previewSize != null) {
      return CameraFov.visibleHorizontalFovDeg(
        landscapeHorizontalFovDeg:
            _cameraLandscapeFovDeg ?? CameraFov.defaultLandscapeHorizontalFovDeg,
        previewSize: _cameraController!.value.previewSize!,
        screenSize: size,
      );
    }
    return _manualFovDeg;
  }

  Size _screenSize = const Size(430, 932);

  void _syncPose() {
    if (!mounted) return;
    _pose.value = _SkyPose(_viewAz, _viewAlt, _effectiveFov(_screenSize));
  }

  // ----------------------------------------------------------------- camera

  void _maybeAutoStartCamera() {
    if (!_prefsLoaded || _cameraUserToggled || _cameraEnabled || _cameraStarting) return;
    if (_prefs.cameraOn == false) return;
    _startCamera(auto: true);
  }

  Future<void> _startCamera({bool auto = false}) async {
    if (_cameraStarting || _cameraEnabled) return;
    _cameraStarting = true;
    CameraController? ctrl;
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) {
        if (mounted && !auto) {
          setState(() => _cameraStatusNote = 'No camera available on this device');
        }
        return;
      }
      final back = cams.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cams.first,
      );
      ctrl = CameraController(
        back,
        ResolutionPreset.high,
        enableAudio: false,
      );
      await ctrl.initialize();
      final fov = await CameraFovService.backCameraLandscapeHorizontalFovDeg();
      final life = _lifecycle;
      final backgrounded = life == AppLifecycleState.inactive ||
          life == AppLifecycleState.paused ||
          life == AppLifecycleState.hidden ||
          life == AppLifecycleState.detached;
      if (!mounted || backgrounded) {
        // Finished initializing after the screen closed or while the app was
        // in the background: release the camera instead of showing it.
        await ctrl.dispose();
        ctrl = null;
        return;
      }
      try {
        await ctrl.lockCaptureOrientation(DeviceOrientation.portraitUp);
      } catch (_) {}
      _cameraController = ctrl;
      ctrl = null; // ownership moved to _cameraController
      setState(() {
        _cameraEnabled = true;
        _cameraDenied = false;
        _cameraStatusNote = null;
        _cameraLandscapeFovDeg = fov;
      });
      _syncPose();
    } on CameraException catch (e) {
      await _disposeQuietly(ctrl);
      ctrl = null;
      final denied = e.code == 'CameraAccessDenied' ||
          e.code == 'CameraAccessDeniedWithoutPrompt' ||
          e.code == 'CameraAccessRestricted';
      if (mounted) {
        setState(() {
          _cameraDenied = denied;
          _cameraStatusNote = denied
              ? 'Camera access is off for Atlix Outdoors'
              : (auto ? null : 'Camera unavailable');
        });
      }
    } catch (_) {
      await _disposeQuietly(ctrl);
      ctrl = null;
      if (mounted && !auto) {
        setState(() => _cameraStatusNote = 'Camera unavailable');
      }
    } finally {
      _cameraStarting = false;
    }
  }

  static Future<void> _disposeQuietly(CameraController? c) async {
    try {
      await c?.dispose();
    } catch (_) {}
  }

  Future<void> _stopCamera() async {
    final c = _cameraController;
    _cameraController = null;
    if (mounted) {
      setState(() {
        _cameraEnabled = false;
        _cameraStatusNote = null;
        _cameraDenied = false;
      });
      _syncPose();
    }
    try {
      await c?.dispose();
    } catch (_) {}
  }

  Future<void> _toggleCamera() async {
    _cameraUserToggled = true;
    if (_cameraEnabled) {
      _updatePrefs(_prefs.copyWith(cameraOn: false));
      await _stopCamera();
    } else {
      _updatePrefs(_prefs.copyWith(cameraOn: true));
      await _startCamera();
    }
  }

  AppLifecycleState _lifecycle = AppLifecycleState.resumed;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (_cameraEnabled || _cameraController != null) {
        final c = _cameraController;
        _cameraController = null;
        _cameraEnabled = false;
        // Rebuild so the preview and the camera chip reflect the release.
        if (mounted) setState(() {});
        _syncPose();
        c?.dispose();
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_prefs.cameraOn != false && (_cameraUserToggled ? _prefs.cameraOn == true : true)) {
        _startCamera(auto: true);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clockTimer?.cancel();
    _sensorTimeout?.cancel();
    _sceneTimer?.cancel();
    _compassSub?.cancel();
    _accelSub?.cancel();
    _ticker.dispose();
    _cameraController?.dispose();
    _pose.dispose();
    _scene.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------- taps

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

  // ---------------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    final accent = _nightMode ? const Color(0xFFFF4444) : Colors.white;
    final bg = _nightMode ? const Color(0xFF0A0000) : const Color(0xFF040710);
    final mq = MediaQuery.of(context);
    _screenSize = mq.size;
    final pose = _SkyPose(_viewAz, _viewAlt, _effectiveFov(mq.size));
    if (_pose.value != pose) {
      // Keep painter pose in sync with non-sensor changes after this frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pose.value != pose) _pose.value = pose;
      });
    }
    final cam = _cameraController;
    final cameraLive = _cameraEnabled && cam != null && cam.value.isInitialized;

    return Scaffold(
      key: const Key('star-finder-screen'),
      backgroundColor: bg,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (cameraLive) _buildCameraPreview(cam, mq.size),

          GestureDetector(
            onTapUp: _handleTap,
            onScaleStart: (d) {
              _scaleStartFov = _manualFovDeg;
              _lastFocal = d.focalPoint;
            },
            onScaleUpdate: (d) {
              if (d.scale != 1.0 && !cameraLive) {
                _manualFovDeg = (_scaleStartFov / d.scale).clamp(25.0, 105.0);
              }
              if (_lastFocal != null && !_sensorActive) {
                final delta = d.focalPoint - _lastFocal!;
                final degPerPx = _manualFovDeg / mq.size.width;
                _manualAzDeg = AstronomyEngine.normDeg(_manualAzDeg - delta.dx * degPerPx);
                _manualAltDeg = (_manualAltDeg + delta.dy * degPerPx).clamp(-30.0, 89.0);
              }
              _lastFocal = d.focalPoint;
              _syncPose();
            },
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _SkyDomePainter(
                  scene: _scene,
                  pose: _pose,
                  layers: _prefs.layers,
                  nightMode: _nightMode,
                  cameraBackground: cameraLive,
                  hitTargetsOut: _hitTargets,
                  labelCache: _labelCache,
                  viewPadding: mq.padding,
                  selectionCardVisible: _selected != null,
                  cameraNoteVisible: _cameraStatusNote != null,
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),

          // Top HUD bar
          Positioned(
            top: mq.padding.top + 8,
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
                    child: ValueListenableBuilder<_SkyPose>(
                      valueListenable: _pose,
                      builder: (_, p, _) => Text(
                        'Az ${p.azDeg.round() % 360}° ${AstronomyEngine.cardinal8(p.azDeg)}  •  '
                        'Alt ${p.altDeg.round()}°  •  '
                        '${_sensorActive ? 'Sensors' : 'Manual'}',
                        style: TextStyle(color: accent, fontSize: 12, fontWeight: FontWeight.w500),
                        overflow: TextOverflow.ellipsis,
                      ),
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
                  onTap: () {
                    setState(() => _nightMode = !_nightMode);
                    final p = _prefs.copyWith(nightMode: _nightMode);
                    _prefs = p;
                    StarFinderPrefsStore.save(p);
                  },
                ),
              ],
            ),
          ),

          if (_cameraStatusNote != null)
            Positioned(
              top: mq.padding.top + 58,
              left: 16,
              right: 16,
              child: Center(
                child: Container(
                  key: const Key('star-finder-camera-note'),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.black87,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          _cameraStatusNote!,
                          style: TextStyle(color: accent, fontSize: 12),
                        ),
                      ),
                      if (_cameraDenied) ...[
                        const SizedBox(width: 8),
                        GestureDetector(
                          key: const Key('star-finder-camera-settings'),
                          onTap: () => perm.openAppSettings(),
                          child: Text(
                            'Open Settings',
                            style: TextStyle(
                              color: accent,
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              decoration: TextDecoration.underline,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: () => setState(() {
                          _cameraStatusNote = null;
                          _cameraDenied = false;
                        }),
                        child: Icon(Icons.close, size: 14, color: accent),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // Bottom controls + selected object card
          Positioned(
            left: 12,
            right: 12,
            bottom: mq.padding.bottom + 12,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_selected != null) _buildSelectedCard(_selected!, _selectedRts, accent),
                const SizedBox(height: 8),
                _buildDetailStepper(accent),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: accent.withValues(alpha: 0.2)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _toggleChip(
                        key: const Key('star-finder-sensors-toggle'),
                        icon: _sensorActive ? Icons.screen_rotation : Icons.pan_tool_alt,
                        label: _sensorActive ? 'Sensors' : 'Manual',
                        active: _sensorActive,
                        accent: accent,
                        onTap: () {
                          setState(() {
                            if (_sensorActive) {
                              _manualAzDeg = _displayAz;
                              _manualAltDeg = _displayAlt;
                              _sensorMode = false;
                            } else {
                              _sensorMode = true;
                            }
                          });
                          _syncPose();
                        },
                      ),
                      _toggleChip(
                        key: const Key('star-finder-camera-toggle'),
                        icon: cameraLive ? Icons.camera_alt : Icons.no_photography_outlined,
                        label: 'Camera',
                        active: cameraLive,
                        accent: accent,
                        onTap: _toggleCamera,
                      ),
                      _toggleChip(
                        key: const Key('star-finder-grid-toggle'),
                        icon: Icons.grid_on,
                        label: 'Grid',
                        active: _prefs.layers.grid,
                        accent: accent,
                        onTap: () => _updatePrefs(_prefs.copyWith(
                          layers: _prefs.layers.copyWith(grid: !_prefs.layers.grid),
                        )),
                      ),
                      _toggleChip(
                        key: const Key('star-finder-filters'),
                        icon: Icons.layers_outlined,
                        label: 'Layers',
                        active: true,
                        accent: accent,
                        showState: false,
                        onTap: _openFilters,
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

  Widget _buildCameraPreview(CameraController cam, Size screen) {
    final ps = cam.value.previewSize;
    final cover = ps == null
        ? screen
        : CameraFov.coverSize(previewSize: ps, screenSize: screen);
    return ClipRect(
      child: OverflowBox(
        minWidth: cover.width,
        maxWidth: cover.width,
        minHeight: cover.height,
        maxHeight: cover.height,
        child: SizedBox(
          width: cover.width,
          height: cover.height,
          child: CameraPreview(cam),
        ),
      ),
    );
  }

  /// Quick detail stepper: Simple, More, Lots, Full.
  Widget _buildDetailStepper(Color accent) {
    final level = _prefs.detail;
    final custom = _prefs.customMagnitudeLimit != null;
    return Container(
      key: const Key('star-finder-detail-stepper'),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accent.withValues(alpha: 0.2)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: const Key('star-finder-detail-less'),
            tooltip: 'Less detail',
            icon: Icon(Icons.remove, color: accent, size: 18),
            onPressed: level.index == 0 && !custom
                ? null
                : () => _setDetail(custom && level == SkyDetailLevel.simple
                    ? SkyDetailLevel.simple
                    : (level.index == 0 ? level : level.previous)),
            constraints: const BoxConstraints.tightFor(width: 34, height: 34),
            padding: EdgeInsets.zero,
          ),
          GestureDetector(
            onTap: () => _setDetail(level.next),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Detail: ',
                    style: TextStyle(color: accent.withValues(alpha: 0.7), fontSize: 12),
                  ),
                  Text(
                    custom ? '${level.label} (custom)' : level.label,
                    key: const Key('star-finder-detail-label'),
                    style: TextStyle(color: accent, fontSize: 13, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(width: 8),
                  for (final l in SkyDetailLevel.values)
                    Container(
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: l.index <= level.index
                            ? accent
                            : accent.withValues(alpha: 0.3),
                      ),
                    ),
                ],
              ),
            ),
          ),
          IconButton(
            key: const Key('star-finder-detail-more'),
            tooltip: 'More detail',
            icon: Icon(Icons.add, color: accent, size: 18),
            onPressed: level == SkyDetailLevel.full && !custom
                ? null
                : () => _setDetail(custom ? level : level.next),
            constraints: const BoxConstraints.tightFor(width: 34, height: 34),
            padding: EdgeInsets.zero,
          ),
        ],
      ),
    );
  }

  void _setDetail(SkyDetailLevel level) {
    _updatePrefs(_prefs.copyWith(detail: level, clearCustomMagnitude: true));
  }

  Future<void> _openFilters() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF11151F),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          void update(StarFinderPrefs p) {
            _updatePrefs(p);
            setSheet(() {});
          }

          final accent = _nightMode ? const Color(0xFFFF5555) : Colors.white;
          Widget toggle(String label, bool value, SkyLayerToggles Function(bool) f, String key,
              {String? subtitle}) {
            return SwitchListTile(
              key: Key(key),
              dense: true,
              title: Text(label, style: TextStyle(color: accent)),
              subtitle: subtitle == null
                  ? null
                  : Text(subtitle, style: TextStyle(color: accent.withValues(alpha: 0.6), fontSize: 11)),
              value: value,
              activeThumbColor: _nightMode ? const Color(0xFFFF5555) : Colors.lightBlueAccent,
              onChanged: (v) => update(_prefs.copyWith(layers: f(v))),
            );
          }

          final l = _prefs.layers;
          final mag = _prefs.effectiveMagnitudeLimit;
          return SafeArea(
            child: SingleChildScrollView(
              key: const Key('star-finder-filter-sheet'),
              padding: const EdgeInsets.fromLTRB(8, 12, 8, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text('Layers',
                            style: TextStyle(
                                color: accent, fontSize: 18, fontWeight: FontWeight.bold)),
                      ),
                      IconButton(
                        key: const Key('star-finder-filters-close'),
                        icon: Icon(Icons.close, color: accent),
                        onPressed: () => Navigator.of(ctx).pop(),
                      ),
                    ],
                  ),
                  toggle('Stars', l.stars, (v) => l.copyWith(stars: v), 'filter-stars'),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                    child: Row(
                      children: [
                        Text('Faint stars', style: TextStyle(color: accent, fontSize: 13)),
                        Expanded(
                          child: Slider(
                            key: const Key('filter-magnitude'),
                            min: StarFinderPrefs.minMagnitudeLimit,
                            max: StarFinderPrefs.maxMagnitudeLimit,
                            divisions: 22,
                            value: mag.clamp(StarFinderPrefs.minMagnitudeLimit,
                                StarFinderPrefs.maxMagnitudeLimit),
                            label: 'Mag ${mag.toStringAsFixed(2)}',
                            onChanged: l.stars
                                ? (v) => update(_prefs.copyWith(customMagnitudeLimit: v))
                                : null,
                          ),
                        ),
                        SizedBox(
                          width: 64,
                          child: Text(
                            _prefs.detail.curatedStars && _prefs.customMagnitudeLimit == null
                                ? 'Known'
                                : '≤ ${mag.toStringAsFixed(1)}',
                            style: TextStyle(color: accent, fontSize: 12),
                            textAlign: TextAlign.end,
                          ),
                        ),
                      ],
                    ),
                  ),
                  toggle('Constellation lines', l.constellationLines,
                      (v) => l.copyWith(constellationLines: v), 'filter-constellation-lines',
                      subtitle: 'Stick figures joining the stars of each constellation'),
                  toggle('Constellation names', l.constellationNames,
                      (v) => l.copyWith(constellationNames: v), 'filter-constellation-names'),
                  toggle('Constellation boundaries', l.constellationBoundaries,
                      (v) => l.copyWith(constellationBoundaries: v), 'filter-boundaries',
                      subtitle: 'Official IAU borders between constellations'),
                  toggle('Planets', l.planets, (v) => l.copyWith(planets: v), 'filter-planets'),
                  toggle('Sun and Moon', l.sunMoon, (v) => l.copyWith(sunMoon: v), 'filter-sun-moon'),
                  toggle('Satellites (ISS)', l.satellites, (v) => l.copyWith(satellites: v),
                      'filter-satellites'),
                  toggle('Labels', l.labels, (v) => l.copyWith(labels: v), 'filter-labels'),
                  toggle('Grid and horizon', l.grid, (v) => l.copyWith(grid: v), 'filter-grid'),
                  toggle('Below the horizon', l.belowHorizon,
                      (v) => l.copyWith(belowHorizon: v), 'filter-below-horizon',
                      subtitle: 'Show faded stars and lines below the horizon'),
                ],
              ),
            ),
          );
        },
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

  /// Bottom toggle. On: filled accent pill with an "ON" tag. Off: outlined
  /// pill with full-strength label and an "OFF" tag, so off never looks
  /// disabled.
  Widget _toggleChip({
    Key? key,
    required IconData icon,
    required String label,
    required bool active,
    required Color accent,
    required VoidCallback onTap,
    bool showState = true,
  }) {
    final on = showState && active;
    final fg = on ? Colors.black : accent;
    return Semantics(
      button: true,
      toggled: showState ? active : null,
      label: showState ? '$label ${active ? 'on' : 'off'}' : label,
      child: InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: on ? accent.withValues(alpha: 0.92) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: on ? accent : accent.withValues(alpha: 0.7),
              width: 1.2,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: fg, size: 18),
              const SizedBox(height: 2),
              Text(label,
                  style: TextStyle(color: fg, fontSize: 11, fontWeight: FontWeight.w600)),
              if (showState)
                Text(active ? 'ON' : 'OFF',
                    style: TextStyle(
                        color: fg.withValues(alpha: 0.85),
                        fontSize: 9,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.6)),
            ],
          ),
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
                  style: TextStyle(color: accent, fontSize: 16, fontWeight: FontWeight.bold),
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

@immutable
class _SkyPose {
  final double azDeg;
  final double altDeg;
  final double fovDeg;
  const _SkyPose(this.azDeg, this.altDeg, this.fovDeg);

  @override
  bool operator ==(Object other) =>
      other is _SkyPose &&
      other.azDeg == azDeg &&
      other.altDeg == altDeg &&
      other.fovDeg == fovDeg;

  @override
  int get hashCode => Object.hash(azDeg, altDeg, fovDeg);
}

/// Reused TextPainters keyed by text and style.
class _SkyLabelCache {
  final Map<String, TextPainter> _cache = {};

  TextPainter get(String text, Color color, double fontSize, bool bold) {
    final key = '$text|${color.toARGB32()}|$fontSize|$bold';
    final hit = _cache[key];
    if (hit != null) return hit;
    if (_cache.length > 600) _cache.clear();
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
    _cache[key] = tp;
    return tp;
  }
}

class _PendingSkyLabel {
  final String text;
  final Offset anchor;
  final SkyLabelKind kind;
  final double magnitude;
  final double markerRadius;
  final Color color;
  final double fontSize;
  final bool bold;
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
  final ValueNotifier<SkyScene> scene;
  final ValueNotifier<_SkyPose> pose;
  final SkyLayerToggles layers;
  final bool nightMode;
  final bool cameraBackground;
  final List<SkyHitTarget> hitTargetsOut;
  final _SkyLabelCache labelCache;
  final EdgeInsets viewPadding;
  final bool selectionCardVisible;
  final bool cameraNoteVisible;

  _SkyDomePainter({
    required this.scene,
    required this.pose,
    required this.layers,
    required this.nightMode,
    required this.cameraBackground,
    required this.hitTargetsOut,
    required this.labelCache,
    this.viewPadding = EdgeInsets.zero,
    this.selectionCardVisible = false,
    this.cameraNoteVisible = false,
  }) : super(repaint: Listenable.merge([scene, pose]));

  static const double _belowAlpha = 0.30;

  Color _starColor(double? bv) {
    if (nightMode) return const Color(0xFFFF4444);
    if (bv == null) return Colors.white;
    if (bv < 0.0) return const Color(0xFFBBD8FF);
    if (bv < 0.4) return const Color(0xFFEAF2FF);
    if (bv < 0.8) return const Color(0xFFFFF7E4);
    if (bv < 1.3) return const Color(0xFFFFD8A8);
    return const Color(0xFFFFB07C);
  }

  /// Dot radius grows strongly with brightness so bright stars stand out.
  static double starRadius(double mag) =>
      (3.4 - mag * 0.62).clamp(0.7, 5.2).toDouble();

  Color _fade(Color c, bool below) =>
      below ? c.withValues(alpha: c.a * _belowAlpha) : c;

  bool _hiddenBelow(double alt) => alt < 0 && !layers.belowHorizon;

  @override
  void paint(Canvas canvas, Size size) {
    final sw = StarFinderScreen.debugRecordPaintTimes
        ? (Stopwatch()..start())
        : null;
    hitTargetsOut.clear();
    final s = scene.value;
    final p = pose.value;
    // The camera image is gnomonic; the drawn sky stays stereographic.
    final proj = SkyProjector(
      size: size,
      viewAzDeg: p.azDeg,
      viewAltDeg: p.altDeg,
      fovDeg: p.fovDeg,
      gnomonic: cameraBackground,
    );

    if (!cameraBackground) {
      final grad = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: nightMode
            ? [const Color(0xFF140000), const Color(0xFF050000)]
            : [const Color(0xFF060B18), const Color(0xFF0E172A)],
      );
      canvas.drawRect(Offset.zero & size, Paint()..shader = grad.createShader(Offset.zero & size));
    } else if (!nightMode) {
      // Slight dimming keeps thin lines and labels readable over bright scenes.
      canvas.drawRect(Offset.zero & size, Paint()..color = Colors.black.withValues(alpha: 0.18));
    }

    final ground = _groundPath(proj, size);
    if (ground != null) {
      canvas.drawPath(
        ground,
        Paint()
          ..color = (nightMode ? const Color(0xFF120000) : const Color(0xFF05080F))
              .withValues(alpha: cameraBackground ? 0.55 : 0.45),
      );
    }

    final lineTint = nightMode ? const Color(0xFFFF3B3B) : Colors.lightBlueAccent;

    if (layers.grid) {
      final gridPaint = Paint()
        ..color = lineTint.withValues(alpha: cameraBackground ? 0.28 : 0.16)
        ..strokeWidth = 0.8
        ..style = PaintingStyle.stroke;
      for (final alt in [0.0, 30.0, 60.0]) {
        final paint = Paint()
          ..color = alt == 0.0
              ? lineTint.withValues(alpha: 0.75)
              : lineTint.withValues(alpha: cameraBackground ? 0.28 : 0.16)
          ..strokeWidth = alt == 0.0 ? 1.6 : 0.8
          ..style = PaintingStyle.stroke;
        _drawSkyCurve(canvas, size, paint, [
          for (var az = 0.0; az <= 360.0; az += 4.0) SkyVec.fromHorizontal(az, alt),
        ], proj, clipBelow: false);
      }
      for (var az = 0.0; az < 360.0; az += 45.0) {
        _drawSkyCurve(canvas, size, gridPaint, [
          for (var alt = 0.0; alt <= 88.0; alt += 6.0) SkyVec.fromHorizontal(az, alt),
        ], proj, clipBelow: false);
      }
    }

    final pendingLabels = <_PendingSkyLabel>[];

    // IAU constellation boundaries (off by default).
    if (layers.constellationBoundaries) {
      final bp = Paint()
        ..color = (nightMode ? const Color(0xFFAA3333) : const Color(0xFF8FB4E0))
            .withValues(alpha: 0.35)
        ..strokeWidth = 0.8
        ..style = PaintingStyle.stroke;
      for (final ring in s.boundaries) {
        _drawSkyCurve(canvas, size, bp, ring.points, proj, clipBelow: !layers.belowHorizon);
      }
    }

    // Constellation stick figures.
    if (layers.constellationLines) {
      final cPaint = Paint()
        ..color = (nightMode ? const Color(0xFFCC3333) : const Color(0xFF6FA3DC))
            .withValues(alpha: cameraBackground ? 0.85 : 0.55)
        ..strokeWidth = cameraBackground ? 1.3 : 1.0;
      final cPaintBelow = Paint()
        ..color = cPaint.color.withValues(alpha: cPaint.color.a * _belowAlpha)
        ..strokeWidth = cPaint.strokeWidth;
      for (final c in s.constellations) {
        for (final line in c.lines) {
          _drawSkyCurve(canvas, size, cPaint, line.points, proj,
              clipBelow: !layers.belowHorizon, belowPaint: layers.belowHorizon ? cPaintBelow : null);
        }
      }
    }

    // Stars.
    final starPaint = Paint();
    final haloPaint = Paint();
    for (final st in s.stars) {
      final alt = st.vec.altDeg;
      if (_hiddenBelow(alt)) continue;
      final pt = proj.project(st.vec);
      if (pt == null) continue;
      final star = st.star;
      final radius = starRadius(star.mag);
      final below = alt < 0;
      final color = _fade(_starColor(star.bv), below);
      if (cameraBackground && !below) {
        haloPaint.color = Colors.black.withValues(alpha: 0.45);
        canvas.drawCircle(pt, radius + 1.2, haloPaint);
      }
      starPaint.color = color;
      canvas.drawCircle(pt, radius, starPaint);

      var hitIndex = -1;
      if (star.mag <= 3.5 || star.name.isNotEmpty) {
        hitIndex = hitTargetsOut.length;
        hitTargetsOut.add(SkyHitTarget(
          screenPos: pt,
          name: star.displayName,
          subtitle:
              'Star (HR ${star.hr}${star.designation.isNotEmpty ? ' • ${star.designation}' : ''})',
          magnitude: star.mag,
          azDeg: st.vec.azDeg,
          altDeg: alt,
          star: star,
        ));
      }
      if (layers.labels && star.name.isNotEmpty && star.mag <= 2.2) {
        pendingLabels.add(_PendingSkyLabel(
          text: star.name,
          anchor: pt,
          kind: SkyLabelKind.star,
          magnitude: star.mag,
          markerRadius: radius,
          color: _fade(nightMode ? const Color(0xFFFF6666) : Colors.white, below),
          fontSize: 10.5,
          hitIndex: hitIndex,
        ));
      }
    }

    // Constellation names.
    if (layers.constellationNames && layers.labels) {
      for (final c in s.constellations) {
        final alt = c.center.altDeg;
        if (_hiddenBelow(alt)) continue;
        final cpt = proj.project(c.center);
        if (cpt == null) continue;
        pendingLabels.add(_PendingSkyLabel(
          text: c.figure.name.toUpperCase(),
          anchor: cpt,
          kind: SkyLabelKind.constellation,
          markerRadius: 0.0,
          color: _fade(
              (nightMode ? const Color(0xFFCC3333) : const Color(0xFF9CC3EE))
                  .withValues(alpha: 0.85),
              alt < 0),
          fontSize: 9.5,
        ));
      }
      final pl = s.pleiades;
      if (pl != null && !_hiddenBelow(pl.altDeg)) {
        final pt = proj.project(pl);
        if (pt != null) {
          pendingLabels.add(_PendingSkyLabel(
            text: 'PLEIADES',
            anchor: pt,
            kind: SkyLabelKind.constellation,
            markerRadius: 0.0,
            color: _fade(
                (nightMode ? const Color(0xFFCC3333) : const Color(0xFF9CC3EE))
                    .withValues(alpha: 0.85),
                pl.altDeg < 0),
            fontSize: 9.5,
          ));
        }
      }
    }

    // Sun, Moon and planets.
    const planetColors = {
      CelestialBody.sun: Color(0xFFFFE066),
      CelestialBody.moon: Color(0xFFEAECEF),
      CelestialBody.mercury: Color(0xFFD0C8BE),
      CelestialBody.venus: Color(0xFFFFF4D6),
      CelestialBody.mars: Color(0xFFFF7B54),
      CelestialBody.jupiter: Color(0xFFE8C8A0),
      CelestialBody.saturn: Color(0xFFEBD99E),
    };
    for (final b in s.bodies) {
      final alt = b.vec.altDeg;
      if (_hiddenBelow(alt)) continue;
      final pt = proj.project(b.vec);
      if (pt == null) continue;
      final body = b.body;
      final below = alt < 0;
      final color = _fade(
          nightMode ? const Color(0xFFFF4444) : (planetColors[body] ?? Colors.amberAccent), below);
      final moonPhase = b.moonPhase;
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
        magnitude: b.magnitude,
        azDeg: b.vec.azDeg,
        altDeg: alt,
        body: body,
      ));
      if (layers.labels) {
        pendingLabels.add(_PendingSkyLabel(
          text: body.label,
          anchor: pt,
          kind: SkyLabelKind.body,
          magnitude: b.magnitude,
          markerRadius: moonPhase != null ? 10.0 : (body == CelestialBody.sun ? 11.0 : 5.0),
          color: color,
          fontSize: 12,
          bold: true,
          hitIndex: hitIndex,
        ));
      }
    }

    // ISS.
    final iss = s.iss;
    if (iss != null && iss.vec.altDeg > 0.0) {
      final pt = proj.project(iss.vec);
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
        final la = iss.look;
        hitTargetsOut.add(SkyHitTarget(
          screenPos: pt,
          name: 'ISS (ZARYA)',
          subtitle:
              'Space Station • Range ${la.rangeKm.round()} km • ${la.sunlit ? 'Sunlit' : 'In shadow'}',
          azDeg: la.azimuthDeg,
          altDeg: la.elevationDeg,
          isIss: true,
        ));
        if (layers.labels) {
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

    // Horizon cardinal markers (after ground shading so they stay readable).
    const cardinals = [
      (0.0, 'N'), (45.0, 'NE'), (90.0, 'E'), (135.0, 'SE'),
      (180.0, 'S'), (225.0, 'SW'), (270.0, 'W'), (315.0, 'NW'),
    ];
    for (final (az, lbl) in cardinals) {
      final pt = proj.projectHorizontal(az, 1.5);
      if (pt != null) {
        final tp = labelCache.get(
          lbl,
          lbl == 'N'
              ? (nightMode ? const Color(0xFFFF4444) : Colors.orangeAccent)
              : (nightMode ? const Color(0xFFDD3333) : Colors.white),
          lbl.length == 1 ? 14 : 11,
          lbl.length == 1,
        );
        tp.paint(canvas, pt - Offset(tp.width / 2, tp.height / 2));
      }
    }

    if (layers.labels) {
      _placeAndDrawLabels(canvas, size, pendingLabels);
    }
    if (sw != null) StarFinderScreen.debugPaintUs.add(sw.elapsedMicroseconds);
  }

  /// Draws a polyline on the sky. Segments crossing the horizon are split at
  /// the horizon; parts below it are dropped when [clipBelow] is true, or
  /// drawn with [belowPaint] otherwise.
  void _drawSkyCurve(
    Canvas canvas,
    Size size,
    Paint paint,
    List<SkyVec> pts,
    SkyProjector proj, {
    required bool clipBelow,
    Paint? belowPaint,
  }) {
    Offset? prev;
    SkyVec? prevV;
    for (final v in pts) {
      // Keep off-screen endpoints so long segments are clipped by the canvas
      // instead of dropped; project() only returns null behind the camera.
      final pt = proj.project(v, allowOffscreen: true);
      final behind = proj.cosFromCentre(v) <= 0.0 ||
          (prevV != null && proj.cosFromCentre(prevV) <= 0.0);
      if (prev != null && prevV != null && pt != null && !behind) {
        final aBelow = prevV.altDeg < 0;
        final bBelow = v.altDeg < 0;
        if (!aBelow && !bBelow) {
          canvas.drawLine(prev, pt, paint);
        } else if (aBelow && bBelow) {
          if (!clipBelow) canvas.drawLine(prev, pt, belowPaint ?? paint);
        } else {
          final denom = prevV.altDeg - v.altDeg;
          final t = denom.abs() < 1e-9 ? 0.5 : prevV.altDeg / denom;
          final mid = Offset.lerp(prev, pt, t.clamp(0.0, 1.0))!;
          if (aBelow) {
            if (!clipBelow) canvas.drawLine(prev, mid, belowPaint ?? paint);
            canvas.drawLine(mid, pt, paint);
          } else {
            canvas.drawLine(prev, mid, paint);
            if (!clipBelow) canvas.drawLine(mid, pt, belowPaint ?? paint);
          }
        }
      }
      prev = pt;
      prevV = v;
    }
  }

  /// Path covering the screen below the horizon, or null if none is visible.
  /// Without roll, lower altitude is always lower on screen, so the ground is
  /// the area under the horizon curve.
  Path? _groundPath(SkyProjector proj, Size size) {
    final pts = <Offset>[];
    for (var az = 0.0; az < 360.0; az += 3.0) {
      final v = SkyVec.fromHorizontal(az, 0);
      if (proj.cosFromCentre(v) <= 0.05) continue;
      final pt = proj.project(v, allowOffscreen: true);
      if (pt != null) pts.add(pt);
    }
    final centreBelow = proj.viewAltDeg < 0;
    if (pts.length < 2) {
      return centreBelow ? (Path()..addRect(Offset.zero & size)) : null;
    }
    pts.sort((a, b) => a.dx.compareTo(b.dx));
    // Horizon y at the screen centre.
    Offset? left;
    Offset? right;
    for (final p in pts) {
      if (p.dx <= size.width / 2) left = p;
      if (p.dx >= size.width / 2 && right == null) right = p;
    }
    final horizonY = left != null && right != null
        ? (left.dy + right.dy) / 2
        : (left ?? right)!.dy;
    final minY = pts.map((p) => p.dy).reduce(math.min);
    final maxY = pts.map((p) => p.dy).reduce(math.max);
    if (minY > size.height && centreBelow) return Path()..addRect(Offset.zero & size);
    if (maxY < 0 && !centreBelow) return null;
    // If the horizon at centre is below the bottom and we look up, nothing.
    if (horizonY > size.height && !centreBelow) return null;

    final path = Path()..moveTo(-10, _horizonYAt(pts, -10));
    for (final p in pts) {
      if (p.dx < -10 || p.dx > size.width + 10) continue;
      path.lineTo(p.dx, p.dy);
    }
    path.lineTo(size.width + 10, _horizonYAt(pts, size.width + 10));
    path.lineTo(size.width + 10, size.height + 10);
    path.lineTo(-10, size.height + 10);
    path.close();
    return path;
  }

  double _horizonYAt(List<Offset> sorted, double x) {
    if (x <= sorted.first.dx) return sorted.first.dy;
    if (x >= sorted.last.dx) return sorted.last.dy;
    for (var i = 1; i < sorted.length; i++) {
      if (sorted[i].dx >= x) {
        final a = sorted[i - 1];
        final b = sorted[i];
        final t = (b.dx - a.dx).abs() < 1e-6 ? 0.0 : (x - a.dx) / (b.dx - a.dx);
        return a.dy + (b.dy - a.dy) * t;
      }
    }
    return sorted.last.dy;
  }

  void _placeAndDrawLabels(Canvas canvas, Size size, List<_PendingSkyLabel> pending) {
    final painters = <TextPainter>[];
    final requests = <SkyLabelRequest>[];
    for (var i = 0; i < pending.length; i++) {
      final l = pending[i];
      final tp = labelCache.get(l.text, l.color, l.fontSize, l.bold);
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
        bottomInset: viewPadding.bottom + 44,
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

  void _drawMoonDisc(Canvas canvas, Offset center, double r, MoonPhaseInfo phase, Color litColor) {
    canvas.drawCircle(center, r, Paint()..color = const Color(0xFF1E222D));
    final k = phase.illuminatedFraction;
    final waxing = phase.isWaxing;
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: center, radius: r)));
    final litRect = waxing
        ? Rect.fromLTRB(center.dx, center.dy - r, center.dx + r, center.dy + r)
        : Rect.fromLTRB(center.dx - r, center.dy - r, center.dx, center.dy + r);
    canvas.drawRect(litRect, Paint()..color = litColor);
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

  @override
  bool shouldRepaint(covariant _SkyDomePainter old) =>
      old.scene != scene ||
      old.pose != pose ||
      old.layers != layers ||
      old.nightMode != nightMode ||
      old.cameraBackground != cameraBackground ||
      old.selectionCardVisible != selectionCardVisible ||
      old.cameraNoteVisible != cameraNoteVisible ||
      old.viewPadding != viewPadding;
}
