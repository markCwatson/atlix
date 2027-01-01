import 'package:flutter/material.dart';

import '../../services/thermals/thermal_dem_service.dart';
import '../../services/thermals/thermal_model.dart';
import 'thermal_overlay.dart';

/// Compact dark-mode floating control panel for the Animated Thermals layer.
///
/// Shows the crosshair thermal readout (rising/falling/switching, estimated
/// switch times, slope & aspect, ground wind), display mode toggles
/// (Flow / Arrows / Off), and a 24-hour forecast-time slider with quick
/// First Light, Midday and Last Light shortcuts.
class ThermalControlPanel extends StatelessWidget {
  final ThermalDisplayMode mode;
  final ThermalField? field;
  final double zoom;
  final double forecastOffsetHours;
  final DateTime selectedLocalTime;
  final List<ThermalTimeShortcut> shortcuts;
  final bool loading;
  final bool collapsed;
  final bool useMetricWind;
  final ValueChanged<ThermalDisplayMode> onModeChanged;
  final ValueChanged<double> onOffsetHoursChanged;
  final VoidCallback onToggleCollapsed;

  const ThermalControlPanel({
    super.key,
    required this.mode,
    required this.field,
    required this.zoom,
    required this.forecastOffsetHours,
    required this.selectedLocalTime,
    required this.shortcuts,
    required this.loading,
    required this.collapsed,
    required this.useMetricWind,
    required this.onModeChanged,
    required this.onOffsetHoursChanged,
    required this.onToggleCollapsed,
  });

  @override
  Widget build(BuildContext context) {
    final zoomedOut = zoom < ThermalModel.minFullZoom;
    final sample = field?.centerSample;
    final switches = field?.centerSwitchTimes;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Material(
        color: Colors.transparent,
        child: Container(
          key: const Key('thermal-control-panel'),
          decoration: BoxDecoration(
            color: const Color(0xEB12171D),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white12),
            boxShadow: const [
              BoxShadow(
                color: Colors.black54,
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ],
          ),
          padding: const EdgeInsets.fromLTRB(12, 8, 10, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Header row: status dot + summary + mode + collapse ──
              Row(
                children: [
                  _statusDot(sample, zoomedOut),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _headline(sample, zoomedOut),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _modeToggle(),
                  const SizedBox(width: 2),
                  InkWell(
                    key: const Key('thermal-panel-collapse'),
                    onTap: onToggleCollapsed,
                    borderRadius: BorderRadius.circular(16),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        collapsed
                            ? Icons.keyboard_arrow_up
                            : Icons.keyboard_arrow_down,
                        color: Colors.white70,
                        size: 20,
                      ),
                    ),
                  ),
                ],
              ),

              if (zoomedOut) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(
                      Icons.zoom_in,
                      size: 15,
                      color: Colors.amberAccent,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Zoom in closer to see thermals',
                      key: const Key('thermal-zoom-hint'),
                      style: TextStyle(
                        color: Colors.amberAccent.shade100,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ],

              if (!collapsed) ...[
                const SizedBox(height: 6),
                // ── Crosshair readout: switch times + slope & aspect ──
                _readoutBlock(sample, switches),
                const SizedBox(height: 6),
                // ── Legend row ──
                _legendRow(),
                const SizedBox(height: 8),
                // ── Forecast-time slider ──
                Row(
                  children: [
                    Text(
                      _timeLabel(selectedLocalTime, forecastOffsetHours),
                      key: const Key('thermal-time-label'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 7,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 14,
                          ),
                          activeTrackColor: ThermalColors.rising,
                          inactiveTrackColor: Colors.white24,
                          thumbColor: Colors.white,
                        ),
                        child: Slider(
                          key: const Key('thermal-time-slider'),
                          min: 0,
                          max: ThermalModel.maxForecastHours,
                          divisions: 48, // 30-min increments
                          value: forecastOffsetHours.clamp(
                            0.0,
                            ThermalModel.maxForecastHours,
                          ),
                          onChanged: onOffsetHoursChanged,
                        ),
                      ),
                    ),
                  ],
                ),
                // ── Quick time shortcuts: Now, First light, Midday, Last light ──
                if (shortcuts.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final s in shortcuts) _shortcutChip(s),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusDot(ThermalSample? sample, bool zoomedOut) {
    if (loading && sample == null) {
      return const SizedBox(
        width: 10,
        height: 10,
        child: CircularProgressIndicator(
          strokeWidth: 1.8,
          color: ThermalColors.falling,
        ),
      );
    }
    final color = zoomedOut || sample == null
        ? Colors.white38
        : ThermalColors.forKind(sample.kind);
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }

  String _headline(ThermalSample? sample, bool zoomedOut) {
    if (zoomedOut) return 'Thermals';
    if (sample == null) {
      return loading ? 'Loading terrain…' : 'Thermals (offline terrain)';
    }
    final base = switch (sample.kind) {
      ThermalKind.rising => 'Thermals rising',
      ThermalKind.falling => 'Thermals falling',
      ThermalKind.switching => 'Thermals switching',
    };
    if (sample.windDominates) return '$base · Wind stronger';
    return base;
  }

  Widget _modeToggle() {
    Widget chip(ThermalDisplayMode m) {
      final selected = mode == m;
      return GestureDetector(
        key: Key('thermal-mode-${m.name}'),
        onTap: () => onModeChanged(m),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: selected ? Colors.white24 : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            m.label,
            style: TextStyle(
              color: selected ? Colors.white : Colors.white60,
              fontSize: 11,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: Colors.white10,
        borderRadius: BorderRadius.circular(9),
      ),
      padding: const EdgeInsets.all(2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          chip(ThermalDisplayMode.animated),
          chip(ThermalDisplayMode.arrows),
          chip(ThermalDisplayMode.off),
        ],
      ),
    );
  }

  Widget _readoutBlock(ThermalSample? sample, ThermalSwitchTimes? switches) {
    if (sample == null) {
      return Text(
        loading
            ? 'Sampling elevation tiles around map centre…'
            : 'Terrain tiles need a signal once to cache for offline use.',
        style: const TextStyle(color: Colors.white60, fontSize: 11.5),
      );
    }

    final slopeStr = sample.slope.isNearlyFlat
        ? 'Nearly flat (${sample.slope.slopeDeg.toStringAsFixed(1)}°) · wind rules'
        : 'Slope ${sample.slope.slopeDeg.round()}° · Faces ${cardinal8(sample.slope.aspectDeg)} · ${sample.terrainFeature}';

    final windVal = useMetricWind
        ? '${sample.windSpeedKmh.round()} km/h'
        : '${(sample.windSpeedKmh / 1.60934).round()} mph';
    final windFrom = cardinal8(normalizeBearing(sample.windTowardsDeg + 180));
    final windStr = 'Wind $windVal $windFrom';

    String? switchStr;
    if (!sample.slope.isNearlyFlat && switches != null) {
      final rise = switches.risingFromLocal;
      final fall = switches.fallingFromLocal;
      if (rise != null && fall != null) {
        switchStr =
            'Thermals rising from about ${_fmtClock(rise)}, falling from ${_fmtClock(fall)}';
      } else if (rise != null) {
        switchStr = 'Thermals rising from about ${_fmtClock(rise)}';
      } else if (fall != null) {
        switchStr = 'Thermals falling from about ${_fmtClock(fall)}';
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (switchStr != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(
              switchStr,
              key: const Key('thermal-switch-readout'),
              style: const TextStyle(color: Colors.white70, fontSize: 11.5),
            ),
          ),
        Text(
          '$slopeStr · $windStr',
          key: const Key('thermal-slope-readout'),
          style: const TextStyle(color: Colors.white60, fontSize: 11.5),
        ),
      ],
    );
  }

  Widget _legendRow() {
    Widget item(Color c, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: c, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(color: Colors.white60, fontSize: 10.5),
        ),
      ],
    );

    return Wrap(
      spacing: 10,
      runSpacing: 4,
      children: [
        item(ThermalColors.rising, 'Rising'),
        item(ThermalColors.falling, 'Falling'),
        item(ThermalColors.switching, 'Switching'),
        item(ThermalColors.wind, 'Wind'),
      ],
    );
  }

  Widget _shortcutChip(ThermalTimeShortcut s) {
    final active = (forecastOffsetHours - s.offsetHours).abs() < 0.26;
    return GestureDetector(
      key: Key('thermal-shortcut-${s.id}'),
      onTap: () => onOffsetHoursChanged(s.offsetHours),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: active ? ThermalColors.rising.withValues(alpha: 0.25) : Colors.white10,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active ? ThermalColors.rising : Colors.white12,
          ),
        ),
        child: Text(
          s.label,
          style: TextStyle(
            color: active ? Colors.white : Colors.white70,
            fontSize: 11,
            fontWeight: active ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }

  static String _timeLabel(DateTime localTime, double offsetHours) {
    final clock = _fmtClock(localTime);
    if (offsetHours < 0.25) return 'Now ($clock)';
    final hrs = offsetHours % 1 == 0
        ? '+${offsetHours.round()}h'
        : '+${offsetHours.toStringAsFixed(1)}h';
    return '$hrs · $clock';
  }

  static String _fmtClock(DateTime dt) {
    final h24 = dt.hour;
    final h12 = h24 % 12 == 0 ? 12 : h24 % 12;
    final m = dt.minute.toString().padLeft(2, '0');
    final suffix = h24 >= 12 ? 'PM' : 'AM';
    return '$h12:$m $suffix';
  }
}
