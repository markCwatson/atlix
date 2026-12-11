import 'package:flutter/material.dart';

import '../../blocs/units_cubit.dart';
import '../../services/overnight_weather_service.dart';
import '../../services/pin_directions_math.dart';
import '../../services/sun_moon_calc.dart';

/// Compact, collapsible "Sun, Moon & Tonight" card for a pin.
/// Sun and moon are computed offline; the overnight forecast is fetched
/// when online and degrades to a short note when it can't be loaded.
class SkyWeatherCard extends StatefulWidget {
  final double latitude;
  final double longitude;
  final OvernightWeatherService weatherService;

  /// Override "now" (tests / previews).
  final DateTime? now;

  /// Shows a "Full forecast" button that opens the Location Weather sheet.
  final VoidCallback? onFullForecast;

  const SkyWeatherCard({
    super.key,
    required this.latitude,
    required this.longitude,
    this.weatherService = const OvernightWeatherService(),
    this.now,
    this.onFullForecast,
  });

  @override
  State<SkyWeatherCard> createState() => _SkyWeatherCardState();
}

class _SkyWeatherCardState extends State<SkyWeatherCard> {
  late final DateTime _now = widget.now ?? DateTime.now();
  late final SunTimes _sun = SunMoonCalc.sunTimes(
    _now,
    widget.latitude,
    widget.longitude,
  );
  late final MoonInfo _moon = SunMoonCalc.moon(_now);
  Future<OvernightWeather?>? _weather;

  void _ensureWeather() {
    _weather ??= widget.weatherService.fetch(
      widget.latitude,
      widget.longitude,
      now: _now,
    );
  }

  String _t(BuildContext context, DateTime? utc) {
    if (utc == null) return '—';
    final loc = MaterialLocalizations.of(context);
    return loc.formatTimeOfDay(
      TimeOfDay.fromDateTime(utc.toLocal()),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
  }

  String _summary(BuildContext context) {
    final sun = switch (_sun.polar) {
      PolarCondition.polarDay => 'Sun up all day',
      PolarCondition.polarNight => 'Sun down all day',
      null => '↑ ${_t(context, _sun.sunrise)}  ↓ ${_t(context, _sun.sunset)}',
    };
    return '$sun  ·  ${_moon.phase.label} ${_moon.illuminationPercent}%';
  }

  @override
  Widget build(BuildContext context) {
    final units = context.units;
    // Material (not a decorated Container) so the tile's ink shows.
    return Material(
      color: Colors.grey[850],
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 12),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          iconColor: Colors.white54,
          collapsedIconColor: Colors.white54,
          leading: const Icon(Icons.wb_twilight, color: Colors.amber, size: 22),
          title: const Text(
            'Sun, Moon & Tonight',
            style: TextStyle(color: Colors.white, fontSize: 15),
          ),
          subtitle: Text(
            _summary(context),
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
          onExpansionChanged: (open) {
            if (open) setState(_ensureWeather);
          },
          children: [
            _row(
              'Sunrise / Sunset',
              '${_t(context, _sun.sunrise)} / ${_t(context, _sun.sunset)}',
            ),
            _row(
              'First / Last light',
              '${_t(context, _sun.civilDawn)} / ${_t(context, _sun.civilDusk)}',
            ),
            _row(
              'Golden hour',
              _sun.sunrise == null
                  ? '—'
                  : '${_t(context, _sun.sunrise)}–${_t(context, _sun.goldenHourMorningEnd)}'
                        '  ·  ${_t(context, _sun.goldenHourEveningStart)}–${_t(context, _sun.sunset)}',
            ),
            _row(
              'Moon',
              '${_moon.phase.label} · ${_moon.illuminationPercent}% lit',
            ),
            const SizedBox(height: 6),
            FutureBuilder<OvernightWeather?>(
              future: _weather,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return _row('Tonight', 'Loading forecast…');
                }
                final w = snap.data;
                if (w == null) {
                  return _row('Tonight', 'Forecast unavailable offline');
                }
                final gust = w.maxGustMph != null
                    ? ' (gusts ${units.speedValueFromMph(w.maxGustMph!).round()})'
                    : '';
                final prob = w.maxPrecipProbability != null
                    ? ' · ${w.maxPrecipProbability}%'
                    : '';
                return Column(
                  children: [
                    _row('Overnight low', units.temperatureFromF(w.lowF)),
                    _row(
                      'Wind',
                      '${units.speedFromMph(w.maxWindMph)} '
                          '${PinDirectionsMath.cardinal(w.windDirectionDeg)}$gust',
                    ),
                    _row(
                      'Precip',
                      '${units.precipitationFromInches(w.precipInches)}$prob',
                    ),
                  ],
                );
              },
            ),
            if (widget.onFullForecast != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: widget.onFullForecast,
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.orangeAccent,
                  ),
                  icon: const Icon(Icons.wb_cloudy_outlined, size: 18),
                  label: const Text('Full forecast'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _row(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 120,
          child: Text(
            label,
            style: const TextStyle(color: Colors.white54, fontSize: 13),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
        ),
      ],
    ),
  );
}
