import '../wind_thermals_section.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../blocs/units_cubit.dart';
import '../../models/location_weather.dart';
import '../../models/weather_profile.dart';
import '../../services/location_weather_service.dart';
import '../../services/region_lookup.dart';
import '../../services/sun_moon_calc.dart';
import '../../services/hunt_forecast_service.dart';
import '../../services/hunt_forecast_prefs.dart';
import 'hunt_forecast_card.dart';
import 'solunar_section.dart';

/// Called when the user flips the animated wind overlay switch.
typedef WindOverlayChanged =
    void Function(bool enabled, LocationWeather? weather);

/// Location weather (onX-style): current conditions, sunrise/sunset,
/// hourly forecast by day, plus the wind tools. Today is free; future days
/// and the animated wind overlay are Pro. Works offline with sun times and
/// the manual / saved wind tools.
class LocationWeatherSheet extends StatefulWidget {
  final double latitude;
  final double longitude;

  /// Waypoint name etc. Defaults to state/province + coordinates.
  final String? title;
  final bool isPro;
  final LocationWeatherService? service;

  final bool windOverlayActive;
  final bool manualWindActive;
  final bool rainRadarActive;

  final VoidCallback onUpgrade;
  final WindOverlayChanged? onWindOverlayChanged;

  /// Thermals layer (same shared state as the Layers sheet), shown beside
  /// the wind overlay in the Wind & Thermals section.
  final bool thermalsActive;
  final bool Function()? readThermalsActive;
  final ValueChanged<bool>? onThermalsChanged;
  final ValueChanged<bool>? onRainRadarChanged;
  final VoidCallback? onManualWind;
  final VoidCallback? onClearManualWind;
  final VoidCallback? onSavedProfiles;
  final VoidCallback? onForecastTime;
  final VoidCallback? onPickOnMap;

  /// Saved snapshot to play back offline. When set, the sheet shows the
  /// snapshot instead of fetching live weather, shows a "Saved weather"
  /// banner, and lets the user pick an hour (drives the wind overlay).
  final WeatherProfile? savedProfile;

  /// Explicit "Save for offline" (Pro). Null hides the button (saved mode).
  final Future<void> Function(LocationWeather weather)? onSaveSnapshot;

  /// Saved mode: the user picked an hour in the forecast.
  final void Function(HourlyWeather hour)? onHourSelected;

  /// Saved mode: initially selected hour.
  final DateTime? initialHour;

  /// Override "now" for sun times (tests / previews).
  final DateTime? now;

  const LocationWeatherSheet({
    super.key,
    required this.latitude,
    required this.longitude,
    required this.isPro,
    required this.onUpgrade,
    this.title,
    this.service,
    this.windOverlayActive = false,
    this.manualWindActive = false,
    this.rainRadarActive = false,
    this.onWindOverlayChanged,
    this.thermalsActive = false,
    this.readThermalsActive,
    this.onThermalsChanged,
    this.onRainRadarChanged,
    this.onManualWind,
    this.onClearManualWind,
    this.onSavedProfiles,
    this.onForecastTime,
    this.onPickOnMap,
    this.savedProfile,
    this.onSaveSnapshot,
    this.onHourSelected,
    this.initialHour,
    this.now,
  });

  /// Shows [builder] in Atlix's dark modal sheet style.
  static Future<void> show(
    BuildContext context, {
    required WidgetBuilder builder,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.grey[900],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(ctx).size.height * 0.88,
        ),
        child: builder(ctx),
      ),
    );
  }

  /// "45.36°N, 63.28°W"
  static String formatCoords(double lat, double lon) =>
      '${lat.abs().toStringAsFixed(2)}°${lat >= 0 ? 'N' : 'S'}, '
      '${lon.abs().toStringAsFixed(2)}°${lon >= 0 ? 'E' : 'W'}';

  /// Tab label for the [index]th forecast day.
  static String dayLabel(String dateKey, int index) {
    if (index == 0) return 'Today';
    if (index == 1) return 'Tomorrow';
    final d = DateTime.tryParse(dateKey);
    if (d == null) return dateKey;
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return '${names[d.weekday - 1]} ${d.month}/${d.day}';
  }

  /// "2 PM" (or "14:00" in 24-hour mode).
  static String hourLabel(DateTime t, {required bool use24h}) {
    if (use24h) return '${t.hour.toString().padLeft(2, '0')}:00';
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$h ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  @override
  State<LocationWeatherSheet> createState() => _LocationWeatherSheetState();
}

class _LocationWeatherSheetState extends State<LocationWeatherSheet> {
  late final LocationWeatherService _service =
      widget.service ?? LocationWeatherService.instance;
  LocationWeather? _weather;
  bool _loading = true;
  String? _selectedDay;
  late bool _overlayOn = widget.windOverlayActive;
  late bool _radarOn = widget.rainRadarActive;
  DateTime? _selectedHour;
  bool _saving = false;
  HuntSpecies _huntSpecies = HuntForecastPrefs.loadSpecies();
  bool get _savedMode => widget.savedProfile != null;
  late final DateTime _now = _initialNow();
  late final SunTimes _sun = SunMoonCalc.sunTimes(
    _now,
    widget.latitude,
    widget.longitude,
  );

  DateTime _initialNow() {
    if (widget.now != null) return widget.now!;
    final saved = widget.savedProfile;
    if (saved != null) {
      // Sun/moon for the day the snapshot was saved, at the saved spot.
      return saved.savedTimeUtc;
    }
    return DateTime.now();
  }

  @override
  void initState() {
    super.initState();
    _selectedHour = widget.initialHour;
    final snapshot = widget.savedProfile?.weather;
    if (snapshot != null) {
      _weather = snapshot;
      _loading = false;
      return;
    }
    if (_savedMode) {
      _loading = false;
      return;
    }
    final cached = _service.peek(widget.latitude, widget.longitude);
    if (cached != null) {
      _weather = cached;
      _loading = false;
    } else {
      _service.fetch(widget.latitude, widget.longitude).then((w) {
        if (!mounted) return;
        setState(() {
          _weather = w;
          _loading = false;
        });
      });
    }
  }

  String get _title {
    final saved = widget.savedProfile;
    if (saved != null) return saved.displayName;
    if (widget.title != null && widget.title!.isNotEmpty) return widget.title!;
    final region = RegionLookup.lookup(widget.latitude, widget.longitude);
    final coords = LocationWeatherSheet.formatCoords(
      widget.latitude,
      widget.longitude,
    );
    return region != null ? '$region · $coords' : coords;
  }

  /// Leaves the sheet, then runs [action] on the map.
  void _leave(VoidCallback? action) {
    if (action == null) return;
    Navigator.of(context).maybePop();
    action();
  }

  String _time(DateTime? utc) {
    if (utc == null) return '—';
    final w = _weather;
    // Show the location's clock when we know its offset, else the device's.
    final t = w != null
        ? utc.toUtc().add(Duration(seconds: w.utcOffsetSeconds))
        : utc.toLocal();
    return MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay(hour: t.hour, minute: t.minute),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 8),
            _header(),
            if (_savedMode) ...[const SizedBox(height: 8), _savedBanner()],
            const SizedBox(height: 12),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(
                  child: CircularProgressIndicator(color: Colors.orangeAccent),
                ),
              )
            else if (_weather == null)
              _offlineNote()
            else ...[
              _hero(_weather!),
              const SizedBox(height: 14),
              _stats(_weather!),
            ],
            const SizedBox(height: 12),
            _sunRow(),
            const SizedBox(height: 18),
            _solunarSection(),
            if (_weather != null) ...[
              const SizedBox(height: 18),
              _hourlySection(_weather!),
              if (_weather!.daily.isNotEmpty) ...[
                const SizedBox(height: 18),
                _dailySection(_weather!),
              ],
              ..._huntForecastSection(_weather!),
            ],
            const SizedBox(height: 18),
            _windTools(),
          ],
        ),
      ),
    );
  }

  Widget _header() => Row(
    children: [
      const Icon(Icons.place, color: Colors.orangeAccent, size: 20),
      const SizedBox(width: 6),
      Expanded(
        child: Text(
          _title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      if (!_savedMode && widget.onSaveSnapshot != null)
        IconButton(
          key: const ValueKey('save-weather-snapshot'),
          tooltip: 'Save for offline',
          visualDensity: VisualDensity.compact,
          icon: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.orangeAccent,
                  ),
                )
              : Icon(
                  widget.isPro
                      ? Icons.bookmark_add_outlined
                      : Icons.lock_outline,
                  color: widget.isPro && _weather != null
                      ? Colors.orangeAccent
                      : Colors.white38,
                ),
          onPressed: _saving ? null : _saveSnapshot,
        ),
      if (widget.onPickOnMap != null && !_savedMode)
        IconButton(
          tooltip: 'Pick on map',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.pin_drop_outlined, color: Colors.orangeAccent),
          onPressed: () => _leave(widget.onPickOnMap),
        ),
      IconButton(
        tooltip: 'Close',
        visualDensity: VisualDensity.compact,
        icon: const Icon(Icons.close, color: Colors.white54),
        onPressed: () => Navigator.of(context).maybePop(),
      ),
    ],
  );

  Future<void> _saveSnapshot() async {
    if (!widget.isPro) {
      widget.onUpgrade();
      return;
    }
    final w = _weather;
    if (w == null) return;
    setState(() => _saving = true);
    try {
      await widget.onSaveSnapshot?.call(w);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _savedStamp(WeatherProfile p) {
    final offset = p.utcOffsetSeconds ?? p.weather?.utcOffsetSeconds;
    final t = offset != null
        ? p.savedTimeUtc.add(Duration(seconds: offset))
        : p.savedTimeUtc.toLocal();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final time = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay(hour: t.hour, minute: t.minute),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return '${months[t.month - 1]} ${t.day}, $time';
  }

  Widget _savedBanner() {
    final p = widget.savedProfile!;
    final km = p.radiusMeters / 1000;
    final radius = km == km.roundToDouble()
        ? km.toStringAsFixed(0)
        : km.toStringAsFixed(1);
    final coords = LocationWeatherSheet.formatCoords(p.latitude, p.longitude);
    return Container(
      key: const ValueKey('saved-weather-banner'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.orangeAccent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.orangeAccent.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          const Icon(Icons.bookmark, color: Colors.orangeAccent, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p.hasSnapshot
                      ? 'Saved weather · $radius km area'
                      : 'Saved wind only (legacy) · $radius km area',
                  style: const TextStyle(
                    color: Colors.orangeAccent,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                Text(
                  '$coords · saved ${_savedStamp(p)}',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _offlineNote() => Container(
    padding: const EdgeInsets.all(12),
    decoration: _card(),
    child: Row(
      children: [
        const Icon(Icons.cloud_off, color: Colors.white38, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            _savedMode
                ? 'This legacy profile only saved wind. Refresh it from Saved Weather to get the full forecast.'
                : 'Weather unavailable offline. Sun times and wind tools still work.',
            style: TextStyle(color: Colors.white54, fontSize: 13),
          ),
        ),
      ],
    ),
  );

  Widget _hero(LocationWeather w) {
    final c = w.current;
    final today = w.today;
    final units = context.units;
    return Row(
      children: [
        Icon(c.condition.icon, color: Colors.orangeAccent, size: 44),
        const SizedBox(width: 12),
        Text(
          units.temperatureFromF(c.temperatureF),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 40,
            fontWeight: FontWeight.w300,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                c.condition.label,
                style: const TextStyle(color: Colors.white, fontSize: 14),
              ),
              if (today != null)
                Text(
                  'H:${units.temperatureFromF(today.highF)} | '
                  'L:${units.temperatureFromF(today.lowF)}',
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              Text(
                'Feels like ${units.temperatureFromF(c.feelsLikeF)}',
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _stats(LocationWeather w) {
    final c = w.current;
    final units = context.units;
    final precip = w.today?.precipitationIn ?? c.precipitationIn;
    return Row(
      children: [
        Expanded(
          child: _stat(
            'Wind',
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                WindArrow(directionDeg: c.windDirectionDeg, size: 16),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    '${WeatherProfile.compassLabel(c.windDirectionDeg)} '
                    '${units.speedFromMph(c.windSpeedMph)}',
                    style: _statValue,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _stat(
            'Precip today',
            Text(units.precipitationFromInches(precip), style: _statValue),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _stat(
            'Pressure',
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    units.pressureFromInHg(c.pressureInHg),
                    style: _statValue,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  w.pressureTrend.icon,
                  color: Colors.orangeAccent,
                  size: 16,
                  semanticLabel: w.pressureTrend.label,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  static const _statValue = TextStyle(
    color: Colors.white,
    fontSize: 13,
    fontWeight: FontWeight.w600,
  );

  BoxDecoration _card() => BoxDecoration(
    color: Colors.grey[850],
    borderRadius: BorderRadius.circular(12),
  );

  Widget _stat(String label, Widget value) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
    decoration: _card(),
    child: Column(
      children: [
        Text(
          label,
          style: const TextStyle(color: Colors.white54, fontSize: 11),
        ),
        const SizedBox(height: 4),
        FittedBox(fit: BoxFit.scaleDown, child: value),
      ],
    ),
  );

  Widget _solunarSection() {
    final w = _weather;
    final saved = widget.savedProfile;
    final offsetSeconds = w?.utcOffsetSeconds ?? saved?.utcOffsetSeconds;
    return SolunarSection(
      latitude: widget.latitude,
      longitude: widget.longitude,
      nowUtc: _now.toUtc(),
      utcOffset: offsetSeconds == null
          ? null
          : Duration(seconds: offsetSeconds),
      // Saved snapshots are a Pro feature already, so their days are open.
      isPro: widget.isPro || _savedMode,
      onUpgrade: widget.onUpgrade,
    );
  }

  Widget _sunRow() {
    final polar = switch (_sun.polar) {
      PolarCondition.polarDay => 'Up all day',
      PolarCondition.polarNight => 'Down all day',
      null => null,
    };
    Widget cell(IconData icon, String label, String value) => Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: _card(),
        child: Row(
          children: [
            Icon(icon, color: Colors.amber, size: 20),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
                Text(value, style: _statValue),
              ],
            ),
          ],
        ),
      ),
    );
    return Row(
      children: [
        cell(Icons.wb_twilight, 'Sunrise', polar ?? _time(_sun.sunrise)),
        const SizedBox(width: 8),
        cell(Icons.nights_stay_outlined, 'Sunset', polar ?? _time(_sun.sunset)),
      ],
    );
  }

  List<Widget> _huntForecastSection(LocationWeather w) {
    final days = w.dayKeys;
    if (days.isEmpty) return const [];
    final selected = days.contains(_selectedDay) ? _selectedDay! : days.first;
    final forecast = HuntForecastService.forDay(
      weather: w,
      dateKey: selected,
      latitude: widget.latitude,
      longitude: widget.longitude,
      species: _huntSpecies,
    );
    if (forecast == null) return const [];
    final isToday = selected == days.first;
    return [
      const SizedBox(height: 14),
      HuntForecastCard(
        forecast: forecast,
        onSpeciesChanged: (sp) {
          HuntForecastPrefs.saveSpecies(sp);
          setState(() => _huntSpecies = sp);
        },
        initialPeriod: isToday
            ? HuntForecastService.activePeriodFor(widget.now ?? DateTime.now())
            : forecast.bestPeriod,
      ),
    ];
  }
  Widget _hourlySection(LocationWeather w) {
    final days = w.dayKeys;
    if (days.isEmpty) return const SizedBox.shrink();
    final selected = days.contains(_selectedDay) ? _selectedDay! : days.first;
    final hours = w.hoursFor(selected);
    final use24h = MediaQuery.alwaysUse24HourFormatOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Hourly Forecast',
          style: TextStyle(
            color: Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < days.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: _dayTab(days[i], i, selected == days[i]),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 140,
          child: ListView.separated(
            key: ValueKey('hourly-$selected'),
            scrollDirection: Axis.horizontal,
            itemCount: hours.length,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (_, i) {
              final h = hours[i];
              final card = _HourCard(
                hour: h,
                use24h: use24h,
                selected: _savedMode && _selectedHour == h.time,
              );
              if (!_savedMode) return card;
              return GestureDetector(
                key: ValueKey('saved-hour-$i'),
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  setState(() => _selectedHour = h.time);
                  widget.onHourSelected?.call(h);
                },
                child: card,
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _dayTab(String key, int index, bool selected) {
    final locked = index > 0 && !widget.isPro && !_savedMode;
    return GestureDetector(
      key: ValueKey('day-tab-$index'),
      onTap: () {
        if (locked) {
          widget.onUpgrade();
          return;
        }
        setState(() => _selectedDay = key);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? Colors.orangeAccent : Colors.grey[850],
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              LocationWeatherSheet.dayLabel(key, index),
              style: TextStyle(
                color: selected
                    ? Colors.black
                    : locked
                    ? Colors.white38
                    : Colors.white,
                fontSize: 13,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
            if (locked) ...[
              const SizedBox(width: 4),
              const Icon(Icons.lock, color: Colors.white24, size: 12),
            ],
          ],
        ),
      ),
    );
  }

  Widget _dailySection(LocationWeather w) {
    final days = w.daily;
    return Column(
      key: const ValueKey('daily-forecast-section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${days.length}-Day Forecast',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          decoration: _card(),
          child: Column(
            children: [
              for (var i = 0; i < days.length; i++) ...[
                if (i > 0)
                  const Divider(height: 1, color: Colors.white10),
                _dailyRow(days[i], i),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _dailyRow(DailyWeather d, int index) {
    final units = context.units;
    final condition = WeatherCondition.fromWmo(d.weatherCode);
    final locked = index > 0 && !widget.isPro && !_savedMode;
    final selected = _selectedDay == d.dateKey ||
        (_selectedDay == null && index == 0);
    return InkWell(
      key: ValueKey('daily-row-$index'),
      onTap: () {
        if (locked) {
          widget.onUpgrade();
          return;
        }
        setState(() => _selectedDay = d.dateKey);
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(
          children: [
            SizedBox(
              width: 82,
              child: Text(
                LocationWeatherSheet.dayLabel(d.dateKey, index),
                style: TextStyle(
                  color: locked
                      ? Colors.white38
                      : (selected ? Colors.orangeAccent : Colors.white),
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ),
            Icon(
              condition.icon,
              color: locked ? Colors.white24 : Colors.orangeAccent,
              size: 18,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                d.precipitationIn > 0.005
                    ? units.precipitationFromInches(d.precipitationIn)
                    : condition.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: locked ? Colors.white24 : Colors.white54,
                  fontSize: 12,
                ),
              ),
            ),
            if (locked)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.white10,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  'Pro',
                  style: TextStyle(color: Colors.white38, fontSize: 10),
                ),
              )
            else
              Text(
                '${units.temperatureFromF(d.lowF)} / ${units.temperatureFromF(d.highF)}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _setRadar(bool on) {
    if (!widget.isPro) {
      widget.onUpgrade();
      return;
    }
    setState(() => _radarOn = on);
    widget.onRainRadarChanged?.call(on);
  }

  Widget _windTools() {
    final isPro = widget.isPro;
    return Material(
      color: Colors.grey[850],
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              widget.onThermalsChanged != null
                  ? 'Wind & Thermals Tools'
                  : 'Wind Overlay & Tools',
              style: TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (widget.onThermalsChanged != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
              child: WindThermalsSection(
                key: const ValueKey('wind-overlay-tile'),
                isPro: isPro,
                windOn: _overlayOn,
                thermalsOn: widget.thermalsActive,
                readThermalsOn: widget.readThermalsActive,
                onWindChanged: _setOverlay,
                onThermalsChanged: widget.onThermalsChanged!,
                onUpgrade: widget.onUpgrade,
              ),
            )
          else
            ListTile(
              key: const ValueKey('wind-overlay-tile'),
              leading: Icon(
                Icons.air,
                color: isPro ? Colors.orangeAccent : Colors.white24,
              ),
              title: Text(
                'Animated Wind Overlay',
                style: TextStyle(color: isPro ? Colors.white : Colors.white38),
              ),
              subtitle: Text(
                'Live wind particles on the map from this spot',
                style: TextStyle(
                  color: isPro ? Colors.white54 : Colors.white24,
                  fontSize: 12,
                ),
              ),
              trailing: isPro
                  ? Switch(
                      value: _overlayOn,
                      activeTrackColor: Colors.orangeAccent,
                      onChanged: _setOverlay,
                    )
                  : const Icon(Icons.lock, color: Colors.white24, size: 16),
              onTap: isPro ? () => _setOverlay(!_overlayOn) : widget.onUpgrade,
            ),
          if (widget.onRainRadarChanged != null)
            ListTile(
              key: const ValueKey('rain-radar-tile'),
              leading: Icon(
                Icons.radar,
                color: isPro ? Colors.lightBlueAccent : Colors.white24,
              ),
              title: Text(
                'Animated Rain Radar',
                style: TextStyle(color: isPro ? Colors.white : Colors.white38),
              ),
              subtitle: Text(
                'Radar data: ECCC (Canada) and NOAA/NWS (continental US)',
                style: TextStyle(
                  color: isPro ? Colors.white54 : Colors.white24,
                  fontSize: 12,
                ),
              ),
              trailing: isPro
                  ? Switch(
                      value: _radarOn,
                      activeTrackColor: Colors.lightBlueAccent,
                      onChanged: _setRadar,
                    )
                  : const Icon(Icons.lock, color: Colors.white24, size: 16),
              onTap: isPro ? () => _setRadar(!_radarOn) : widget.onUpgrade,
            ),
          ListTile(
            leading: const Icon(Icons.edit, color: Colors.orangeAccent),
            title: const Text(
              'Manual Wind Entry',
              style: TextStyle(color: Colors.white),
            ),
            subtitle: const Text(
              'Type wind & conditions for ballistics',
              style: TextStyle(color: Colors.white54, fontSize: 12),
            ),
            trailing:
                widget.manualWindActive && widget.onClearManualWind != null
                ? TextButton(
                    onPressed: () => _leave(widget.onClearManualWind),
                    child: const Text(
                      'Clear',
                      style: TextStyle(color: Colors.orangeAccent),
                    ),
                  )
                : null,
            onTap: () => _leave(widget.onManualWind),
          ),
          ListTile(
            key: const ValueKey('saved-weather-profiles-tile'),
            leading: Icon(
              Icons.bookmark,
              color: isPro ? Colors.orangeAccent : Colors.white24,
            ),
            title: Text(
              'Saved Weather Profiles',
              style: TextStyle(color: isPro ? Colors.white : Colors.white38),
            ),
            subtitle: Text(
              'Forecast snapshots saved for a 10 km area',
              style: TextStyle(
                color: isPro ? Colors.white54 : Colors.white24,
                fontSize: 12,
              ),
            ),
            trailing: isPro
                ? const Icon(Icons.chevron_right, color: Colors.white38)
                : const Icon(Icons.lock, color: Colors.white24, size: 16),
            onTap: isPro
                ? () => _leave(widget.onSavedProfiles)
                : widget.onUpgrade,
          ),
          ListTile(
            leading: Icon(
              Icons.schedule,
              color: isPro ? Colors.orangeAccent : Colors.white24,
            ),
            title: Text(
              'Forecast Wind Time',
              style: TextStyle(color: isPro ? Colors.white : Colors.white38),
            ),
            subtitle: Text(
              'Wind at a future time & place',
              style: TextStyle(
                color: isPro ? Colors.white54 : Colors.white24,
                fontSize: 12,
              ),
            ),
            trailing: isPro
                ? null
                : const Icon(Icons.lock, color: Colors.white24, size: 16),
            onTap: isPro
                ? () => _leave(widget.onForecastTime)
                : widget.onUpgrade,
          ),
        ],
      ),
    );
  }

  void _setOverlay(bool on) {
    if (!widget.isPro) {
      widget.onUpgrade();
      return;
    }
    setState(() => _overlayOn = on);
    widget.onWindOverlayChanged?.call(on, _weather);
  }
}

/// Arrow pointing where the wind blows TO (it comes FROM [directionDeg]).
class WindArrow extends StatelessWidget {
  final double directionDeg;
  final double size;
  final Color color;

  const WindArrow({
    super.key,
    required this.directionDeg,
    this.size = 14,
    this.color = Colors.white70,
  });

  @override
  Widget build(BuildContext context) => Transform.rotate(
    angle: ((directionDeg + 180) % 360) * math.pi / 180,
    child: Icon(Icons.navigation, color: color, size: size),
  );
}

class _HourCard extends StatelessWidget {
  final HourlyWeather hour;
  final bool use24h;
  final bool selected;

  const _HourCard({
    required this.hour,
    required this.use24h,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    final units = context.units;
    final snow = hour.isSnow;
    final amount = snow ? hour.snowfallIn : hour.precipitationIn;
    // Bar: 0 → empty, ≥0.2 in → full.
    final fill = (amount / 0.2).clamp(0.0, 1.0);
    return Container(
      width: 62,
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      decoration: BoxDecoration(
        color: Colors.grey[850],
        borderRadius: BorderRadius.circular(10),
        // Outline drawn outside the box so selecting an hour doesn't
        // shrink the content (and overflow the wind row).
        border: selected
            ? Border.all(
                color: Colors.orangeAccent,
                width: 1.5,
                strokeAlign: BorderSide.strokeAlignOutside,
              )
            : null,
      ),
      child: Column(
        children: [
          Text(
            LocationWeatherSheet.hourLabel(hour.time, use24h: use24h),
            style: const TextStyle(color: Colors.white54, fontSize: 11),
          ),
          const SizedBox(height: 4),
          Icon(hour.condition.icon, color: Colors.orangeAccent, size: 20),
          const SizedBox(height: 4),
          Text(
            units.temperatureFromF(hour.temperatureF),
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              WindArrow(directionDeg: hour.windDirectionDeg, size: 11),
              const SizedBox(width: 2),
              Flexible(
                child: Text(
                  '${units.speedValueFromMph(hour.windSpeedMph).round()} '
                  '${WeatherProfile.compassLabel(hour.windDirectionDeg)}',
                  overflow: TextOverflow.clip,
                  softWrap: false,
                  style: const TextStyle(color: Colors.white70, fontSize: 10),
                ),
              ),
            ],
          ),
          const Spacer(),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                snow ? Icons.ac_unit : Icons.water_drop,
                size: 10,
                color: amount > 0 ? Colors.lightBlueAccent : Colors.white24,
              ),
              const SizedBox(width: 2),
              Text(
                units.precipitationNumberFromInches(amount),
                style: TextStyle(
                  color: amount > 0 ? Colors.white70 : Colors.white24,
                  fontSize: 10,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: fill,
              minHeight: 3,
              backgroundColor: Colors.white10,
              color: Colors.lightBlueAccent,
            ),
          ),
        ],
      ),
    );
  }
}
