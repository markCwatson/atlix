import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart' as geo;
import 'package:flutter/services.dart';

import '../blocs/units_cubit.dart';
import '../services/gnss_status_service.dart';
import '../services/gps_fix_store.dart';
import '../services/coordinate_format.dart';
import '../services/coordinate_format_prefs.dart';
import '../services/gps_hud_prefs.dart';
import '../services/low_power_prefs.dart';
import '../services/units.dart';
import 'app_notification.dart';
import 'weather/wind_pill.dart';
import 'gps_hud_format.dart';
import 'zoom_scale_bar.dart';

const Key kGpsHudKey = Key('gps-hud');
const Key kGpsHudHeaderKey = Key('gps-hud-header');
const Key kGpsHudCoordsKey = Key('gps-hud-coords');
const Key kGpsHudSatRowKey = Key('gps-hud-sat-row');
const Key kGpsHudSignalKey = Key('gps-hud-signal');

/// Panel width (pt). It sits to the right of the top-left compass; on a
/// narrow phone it shrinks so it never runs into the top-right weather pill.
const double kGpsHudWidth = 166;

/// Gap (pt) between the compass and the GPS panel beside it.
const double kGpsHudSideGap = 6;

/// Width (pt) kept free on the right for the top-right weather pill
/// (about 130 pt for a typical reading, more for long ones) plus its
/// 12 pt margin and a gap.
const double kGpsHudRightReserve = 150;

/// How often the panel asks for a fresh fix while it is visible and
/// expanded in the foreground. The map's position stream only reports
/// after 5 m of movement, so without this the readings go stale while
/// standing still.
const Duration kGpsHudRefreshInterval = Duration(seconds: 5);

/// How long the panel waits for one refresh before ignoring its result.
/// The next refresh still waits for the platform request to finish.
const Duration kGpsHudRefreshTimeout = Duration(seconds: 10);

/// Former gap (pt) between the compass and the GPS panel under it. Kept
/// for callers; the panel is now beside the compass.
const double kGpsHudTopGap = 6;

/// Gap (pt) kept under the GPS panel before the zoom scale bar.
const double kGpsHudBottomGap = 6;

/// Height (pt) the zoom scale bar occupies (label + bracket).
const double kGpsHudScaleBarBand = 24;

/// Top of the GPS panel: level with the top of the top-left compass.
double gpsHudTop(EdgeInsets padding) => padding.top + kMapCompassMargin;

/// Left edge of the GPS panel: just right of the top-left compass.
double gpsHudLeft(EdgeInsets padding) =>
    padding.left + kMapCompassMargin + kMapCompassSize + kGpsHudSideGap;

/// Width of the GPS panel on a screen of [size] with safe-area [padding]:
/// [kGpsHudWidth], shrunk on narrow screens so the top-right weather pill
/// still fits beside it. There is no minimum: a floor would push the panel
/// into the weather pill on screens narrower than about 344 pt.
double gpsHudWidth(Size size, EdgeInsets padding, {double reserveRight = 0}) {
  final available =
      size.width -
      padding.right -
      gpsHudLeft(padding) -
      kGpsHudRightReserve -
      reserveRight;
  if (available >= kGpsHudWidth) return kGpsHudWidth;
  return available < 0 ? 0 : available;
}

/// Extra space (pt) below the compass taken by a GPS panel of [height]
/// (0 when hidden), so the zoom scale bar and top banners sit below the
/// panel. The panel starts level with the compass, so only the part that
/// extends below the zoom scale bar's normal top counts.
double gpsHudBandBelowCompass(double height) {
  if (height <= 0) return 0;
  final extra = height + kGpsHudBottomGap - kMapCompassSize - kZoomScaleBarGap;
  return extra > 0 ? extra : 0;
}

const Color _accent = Color(0xFF5EEAD4); // teal instrument glow
const Color _label = Color(0xFF8FA3B5);
const Color _value = Color(0xFFE6F1F5);
const Color _good = Color(0xFF34D399);
const Color _fair = Color(0xFFFBBF24);
const Color _poor = Color(0xFFF87171);
const Color _idle = Color(0xFF64748B);

Color _qualityColor(GpsSignalQuality q) => switch (q) {
  GpsSignalQuality.none => _idle,
  GpsSignalQuality.poor => _poor,
  GpsSignalQuality.fair => _fair,
  GpsSignalQuality.good => _good,
  GpsSignalQuality.excellent => _accent,
};

/// Compact "technical GPS" readout under the top-left map compass.
///
/// Reads the shared [GpsFixStore] (fed by the app's existing location
/// streams) and, on Android only, [GnssStatusService] for satellite counts.
/// Tapping the header collapses / expands the panel (persisted); tapping the
/// coordinates copies them.
class GpsHud extends StatefulWidget {
  const GpsHud({
    super.key,
    this.store,
    this.prefs,
    this.gnss,
    this.showSatellites,
    this.clock,
    this.maxHeight,
    this.width = kGpsHudWidth,
    this.fetchPosition,
  });

  final GpsFixStore? store;
  final GpsHudPrefs? prefs;
  final GnssStatusService? gnss;

  /// Whether to show the SAT row. Defaults to Android only.
  final bool? showSatellites;

  /// Injectable clock for tests.
  final DateTime Function()? clock;

  /// Panel width; see [gpsHudWidth].
  final double width;

  /// Caps the expanded panel height (small screens); content scrolls.
  final double? maxHeight;

  /// One-shot position request used by the refresh timer. Defaults to
  /// `Geolocator.getCurrentPosition` at high accuracy. Injectable for
  /// tests. This is not a second position stream.
  final Future<geo.Position> Function()? fetchPosition;

  @override
  State<GpsHud> createState() => _GpsHudState();
}

class _GpsHudState extends State<GpsHud> with WidgetsBindingObserver {
  late final GpsFixStore _store = widget.store ?? GpsFixStore.instance;
  late final GpsHudPrefs _prefs = widget.prefs ?? GpsHudPrefs.instance;
  final CoordinateFormatPrefs _coordPrefs = CoordinateFormatPrefs.instance;
  final LowPowerPrefs _lowPower = LowPowerPrefs.instance;
  late final GnssStatusService _gnss =
      widget.gnss ?? GnssStatusService.instance;
  Timer? _ageTimer;
  Timer? _refreshTimer;
  bool _refreshInFlight = false;
  bool _gnssAcquired = false;
  bool _foreground = true;
  late bool _wasCollapsed;

  bool get _showSats => widget.showSatellites ?? GnssStatusService.isSupported;

  DateTime get _now => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _prefs.load();
    _prefs.addListener(_onPrefs);
    _coordPrefs.load();
    _coordPrefs.addListener(_onPrefs);
    _lowPower.addListener(_onLowPower);
    _lowPower.load();
    _wasCollapsed = _prefs.collapsed;
    _syncGnss();
    _syncTimer();
    _syncRefreshTimer();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _prefs.removeListener(_onPrefs);
    _coordPrefs.removeListener(_onPrefs);
    _lowPower.removeListener(_onLowPower);
    _ageTimer?.cancel();
    _refreshTimer?.cancel();
    _refreshTimer = null;
    if (_gnssAcquired) _gnss.release();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final fg = state == AppLifecycleState.resumed;
    if (fg == _foreground) return;
    _foreground = fg;
    _syncTimer();
    _syncGnss();
    _syncRefreshTimer();
    // Coming back to the foreground: refresh right away rather than
    // showing a fix that aged while the app was in the background.
    if (fg) unawaited(_refreshFix());
  }

  /// Low Power Mode changed: restart the standing-still refresh timer at
  /// the new interval (20 s instead of 5 s while on).
  void _onLowPower() {
    if (!mounted) return;
    _refreshTimer?.cancel();
    _refreshTimer = null;
    _syncRefreshTimer();
  }

  void _onPrefs() {
    if (!mounted) return;
    _syncGnss();
    _syncTimer();
    _syncRefreshTimer();
    // Expanding after the panel was collapsed: refresh right away rather
    // than showing a fix that aged while the details were hidden, until
    // the next 5 s tick. _refreshFix keeps the no-overlap guard and only
    // runs while the panel is visible, expanded and in the foreground.
    final expandedNow = _wasCollapsed && !_prefs.collapsed;
    _wasCollapsed = _prefs.collapsed;
    if (expandedNow) unawaited(_refreshFix());
    setState(() {});
  }

  /// The standing-still refresh only runs while the panel is visible and
  /// expanded and the app is in the foreground.
  void _syncRefreshTimer() {
    final want = _prefs.visible && !_prefs.collapsed && _foreground;
    if (want && _refreshTimer == null) {
      _refreshTimer = Timer.periodic(
        LowPowerTuning.gpsHudRefreshInterval(_lowPower.enabled),
        (_) {
          unawaited(_refreshFix());
        },
      );
    } else if (!want && _refreshTimer != null) {
      _refreshTimer!.cancel();
      _refreshTimer = null;
    }
  }

  // High accuracy, like the map's own stream: a medium-accuracy request can
  // return a coarse Wi-Fi / cell fix that would replace a good GPS fix.
  // No timeLimit here: geolocator's timeLimit only stops waiting on the Dart
  // side while the platform request keeps running, so the in-flight guard
  // below tracks the real platform request instead.
  Future<geo.Position> _defaultFetch() => geo.Geolocator.getCurrentPosition(
    locationSettings: const geo.LocationSettings(
      accuracy: geo.LocationAccuracy.high,
    ),
  );

  Future<void> _refreshFix() async {
    if (_refreshInFlight) return;
    if (!(_prefs.visible && !_prefs.collapsed && _foreground)) return;
    _refreshInFlight = true;
    final startedAt = DateTime.now();
    final Future<geo.Position> request;
    try {
      request = (widget.fetchPosition ?? _defaultFetch)();
    } catch (_) {
      _refreshInFlight = false;
      return;
    }
    // Cleared only when the platform request itself finishes, so a slow
    // request is never overlapped by the next tick.
    unawaited(
      request.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
        _refreshInFlight = false;
      }),
    );
    try {
      final pos = await request.timeout(kGpsHudRefreshTimeout);
      if (!mounted) return;
      // A stream fix that arrived while this request was running is newer.
      final latest = _store.latest;
      if (latest != null && latest.receivedAt.isAfter(startedAt)) return;
      // Don't let an older cached fix replace a newer one.
      if (latest != null &&
          pos.timestamp.millisecondsSinceEpoch > 0 &&
          latest.timestamp.millisecondsSinceEpoch > 0 &&
          pos.timestamp.isBefore(latest.timestamp)) {
        return;
      }
      _store.report(pos);
    } catch (_) {
      // Timeout, permission or services off: keep showing the last fix.
    }
  }

  /// The 1 s age ticker only runs while the panel is on screen and the app
  /// is in the foreground.
  void _syncTimer() {
    final want = _prefs.visible && _foreground;
    if (want && _ageTimer == null) {
      _ageTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else if (!want) {
      _ageTimer?.cancel();
      _ageTimer = null;
    }
  }

  void _syncGnss() {
    final want = _showSats && _prefs.visible && _foreground;
    if (want && !_gnssAcquired) {
      _gnss.acquire();
      _gnssAcquired = true;
    } else if (!want && _gnssAcquired) {
      _gnss.release();
      _gnssAcquired = false;
    }
  }

  Future<void> _cycleFormat() async {
    await _coordPrefs.cycle();
    if (!mounted) return;
    AppNotification.info(
      context,
      'Coordinates: ${_coordPrefs.format.description}',
    );
  }

  Future<void> _copy(GpsFix fix) async {
    final text = formatHudCopyText(
      fix.latitude,
      fix.longitude,
      format: _coordPrefs.format,
    );
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    AppNotification.success(context, 'Coordinates copied: $text');
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_prefs, _coordPrefs]),
      builder: (context, _) {
        if (!_prefs.visible) return const SizedBox.shrink();
        return ListenableBuilder(
          listenable: Listenable.merge([_store, _gnss.status]),
          builder: (context, _) => _panel(context),
        );
      },
    );
  }

  Widget _panel(BuildContext context) {
    final units = context.units;
    final fix = _store.latest;
    final now = _now;
    final state = fixStateFor(fix, now: now, denied: _store.denied);
    final gnss = _showSats ? _gnss.status.value : null;
    final live = state == GpsFixState.fix2d || state == GpsFixState.fix3d;
    var quality = live
        ? qualityFromAccuracy(fix?.accuracy)
        : GpsSignalQuality.none;
    if (live && gnss != null && gnss.avgCn0 != null) {
      quality = qualityFromCn0(gnss.avgCn0);
    }
    final collapsed = _prefs.collapsed;

    final header = _Header(
      state: state,
      quality: quality,
      collapsed: collapsed,
      fix: fix,
      format: _coordPrefs.format,
      onTap: () => _prefs.setCollapsed(!collapsed),
    );

    Widget body = const SizedBox.shrink();
    if (!collapsed) {
      body = _Body(
        fix: fix,
        units: units,
        now: now,
        gnss: gnss,
        showSats: _showSats,
        quality: quality,
        onCopy: fix == null ? null : () => _copy(fix),
        format: _coordPrefs.format,
        onCycleFormat: () => _cycleFormat(),
      );
    }

    Widget content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: body,
        ),
      ],
    );
    final maxH = widget.maxHeight;
    if (maxH != null) {
      content = ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: SingleChildScrollView(child: content),
      );
    }

    return Semantics(
      container: true,
      label: 'GPS status',
      child: Container(
        key: kGpsHudKey,
        width: widget.width,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xE60B141A), Color(0xD9090F14)],
          ),
          border: Border.all(color: _accent.withValues(alpha: 0.45), width: 1),
          boxShadow: const [
            BoxShadow(
              color: Color(0x66000000),
              blurRadius: 10,
              offset: Offset(0, 3),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(type: MaterialType.transparency, child: content),
      ),
    );
  }
}

TextStyle _mono({
  required double size,
  Color color = _value,
  FontWeight weight = FontWeight.w600,
  double spacing = 0,
}) => TextStyle(
  fontFamily: gpsHudMonoFamily,
  fontFamilyFallback: gpsHudMonoFallback,
  fontFeatures: gpsHudTabular,
  fontSize: size,
  color: color,
  fontWeight: weight,
  letterSpacing: spacing,
  height: 1.15,
  decoration: TextDecoration.none,
);

class _Header extends StatelessWidget {
  const _Header({
    required this.state,
    required this.quality,
    required this.collapsed,
    required this.fix,
    required this.onTap,
    this.format = CoordinateFormat.decimal,
  });

  final CoordinateFormat format;
  final GpsFixState state;
  final GpsSignalQuality quality;
  final bool collapsed;
  final GpsFix? fix;
  final VoidCallback onTap;

  Color get _dotColor => switch (state) {
    GpsFixState.fix3d => _good,
    GpsFixState.fix2d => _fair,
    GpsFixState.stale => _fair,
    GpsFixState.searching => _idle,
    GpsFixState.noFix => _poor,
    GpsFixState.denied => _poor,
  };

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: kGpsHudHeaderKey,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 6, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _dotColor,
                    boxShadow: [
                      BoxShadow(
                        color: _dotColor.withValues(alpha: 0.7),
                        blurRadius: 5,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    fixStateLabel(state),
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    style: _mono(
                      size: 9.5,
                      color: _value,
                      weight: FontWeight.w700,
                      spacing: 0.8,
                    ),
                  ),
                ),
                GpsSignalMeter(key: kGpsHudSignalKey, quality: quality),
                const SizedBox(width: 3),
                Icon(
                  collapsed ? Icons.expand_more : Icons.expand_less,
                  size: 14,
                  color: _label,
                ),
              ],
            ),
            if (collapsed && fix != null) ...[
              const SizedBox(height: 3),
              // Scales down instead of clipping when the panel is narrowed
              // on a small phone.
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  formatHudLine(fix!.latitude, fix!.longitude, format),
                  maxLines: 1,
                  style: _mono(size: 9, color: _label),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Five-bar signal meter, lit bars coloured by [quality].
class GpsSignalMeter extends StatelessWidget {
  const GpsSignalMeter({super.key, required this.quality, this.bars = 5});

  final GpsSignalQuality quality;
  final int bars;

  @override
  Widget build(BuildContext context) {
    final lit = barsForQuality(quality);
    final color = _qualityColor(quality);
    return Semantics(
      label: 'GPS signal ${qualityLabel(quality)}',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < bars; i++)
            Container(
              width: 3,
              height: 4.0 + i * 2.0,
              margin: EdgeInsets.only(left: i == 0 ? 0 : 1.5),
              decoration: BoxDecoration(
                color: i < lit ? color : const Color(0x33FFFFFF),
                borderRadius: BorderRadius.circular(1),
              ),
            ),
        ],
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({
    required this.fix,
    required this.units,
    required this.now,
    required this.gnss,
    required this.showSats,
    required this.quality,
    required this.onCopy,
    this.format = CoordinateFormat.decimal,
    this.onCycleFormat,
  });

  final CoordinateFormat format;
  final VoidCallback? onCycleFormat;
  final GpsFix? fix;
  final Units units;
  final DateTime now;
  final GnssSnapshot? gnss;
  final bool showSats;
  final GpsSignalQuality quality;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final f = fix;
    final altAcc = f?.altitudeAccuracy;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(height: 1, color: _accent.withValues(alpha: 0.22)),
        InkWell(
          key: kGpsHudCoordsKey,
          onTap: onCopy,
          onLongPress: onCycleFormat,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 5, 6, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (format == CoordinateFormat.decimal) ...[
                  _row('LAT', f == null ? '--' : formatHudLatitude(f.latitude)),
                  const SizedBox(height: 2),
                ],
                Row(
                  children: [
                    Expanded(
                      child: format == CoordinateFormat.decimal
                          ? _row(
                              'LON',
                              f == null
                                  ? '--'
                                  : formatHudLongitude(f.longitude),
                            )
                          : _row(
                              format.shortLabel,
                              f == null
                                  ? '--'
                                  : CoordinateFormatter.format(
                                      f.latitude,
                                      f.longitude,
                                      format,
                                    ),
                            ),
                    ),
                    // Small gap so the copy icon doesn't crowd the E/W letter.
                    const SizedBox(width: 5),
                    Icon(
                      Icons.copy_rounded,
                      size: 10,
                      color: _label.withValues(alpha: 0.8),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 1, 8, 7),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _row(
                'ACC',
                formatHudAccuracy(f?.accuracy, units),
                valueColor: f?.accuracy == null
                    ? _value
                    : _qualityColor(qualityFromAccuracy(f!.accuracy)),
              ),
              _row(
                'ALT',
                formatHudAltitude(f?.altitude, units) +
                    (altAcc != null
                        ? ' ${formatHudAccuracy(altAcc, units)}'
                        : ''),
              ),
              _row('SPD', formatHudSpeed(f?.speed, units)),
              _row('HDG', formatHudHeading(f?.heading)),
              if (showSats)
                _row(
                  'SAT',
                  gnss == null
                      ? '--'
                      : '${gnss!.usedInFix.toString().padLeft(2, '0')}/${gnss!.inView.toString().padLeft(2, '0')}'
                            '${gnss!.avgCn0 != null ? '  ${gnss!.avgCn0!.round()}dB' : ''}',
                  key: kGpsHudSatRowKey,
                ),
              _row('SIG', qualityLabel(quality)),
              _row('AGE', f == null ? '--' : formatHudAge(f.ageAt(now))),
            ],
          ),
        ),
      ],
    );
  }

  Widget _row(String label, String value, {Color? valueColor, Key? key}) {
    return Padding(
      key: key,
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          SizedBox(
            width: 28,
            child: Text(
              label,
              style: _mono(
                size: 8.5,
                color: _label,
                weight: FontWeight.w600,
                spacing: 0.9,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.clip,
              textAlign: TextAlign.right,
              style: _mono(size: 11, color: valueColor ?? _value),
            ),
          ),
        ],
      ),
    );
  }
}

/// Reports its child's size after layout (and whenever it changes), so the
/// map can place the zoom scale bar and top banners below the GPS panel.
class GpsHudSizeReporter extends StatefulWidget {
  const GpsHudSizeReporter({
    super.key,
    required this.onHeight,
    required this.child,
  });

  final ValueChanged<double> onHeight;
  final Widget child;

  @override
  State<GpsHudSizeReporter> createState() => _GpsHudSizeReporterState();
}

class _GpsHudSizeReporterState extends State<GpsHudSizeReporter> {
  double? _last;

  void _report() {
    if (!mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final h = box.size.height;
    if (_last != null && (h - _last!).abs() < 0.5) return;
    _last = h;
    widget.onHeight(h);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _report());
    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _report());
        return false;
      },
      child: SizeChangedLayoutNotifier(child: widget.child),
    );
  }
}
