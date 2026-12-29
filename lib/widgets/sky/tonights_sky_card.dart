import 'package:flutter/material.dart';

import '../../models/location_weather.dart';
import '../../services/location_weather_service.dart';
import '../../services/sky/astronomy_engine.dart';
import '../../services/sky/iss_tle_service.dart';
import '../../services/sky/sgp4.dart';
import '../../services/sky/tonights_sky_service.dart';

/// Reusable "Tonight's Sky" card embedded in CampsiteInfoSheet,
/// CampingTripDetailScreen, and NightSkyScreen.
class TonightsSkyCard extends StatefulWidget {
  final double lat;
  final double lon;
  final DateTime date;
  final LocationWeather? weather;
  final Future<LocationWeather?> Function(double lat, double lon)? fetchWeather;
  final Future<Tle?> Function()? fetchIssTle;
  final VoidCallback? onOpenStarFinder;
  final bool compact;

  /// Heading; defaults to "Tonight's Sky".
  final String? title;

  const TonightsSkyCard({
    super.key,
    required this.lat,
    required this.lon,
    required this.date,
    this.weather,
    this.fetchWeather,
    this.fetchIssTle,
    this.onOpenStarFinder,
    this.compact = false,
    this.title,
  });

  @override
  State<TonightsSkyCard> createState() => _TonightsSkyCardState();
}

class _TonightsSkyCardState extends State<TonightsSkyCard> {
  LocationWeather? _weather;
  Tle? _issTle;
  late TonightsSkySummary _summary;

  @override
  void initState() {
    super.initState();
    _weather = widget.weather;
    _summary = _recompute();
    _loadAsync();
  }

  @override
  void didUpdateWidget(covariant TonightsSkyCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.lat != widget.lat ||
        oldWidget.lon != widget.lon ||
        oldWidget.date != widget.date ||
        oldWidget.weather != widget.weather) {
      _weather = widget.weather ?? _weather;
      _summary = _recompute();
    }
  }

  TonightsSkySummary _recompute() => TonightsSkyService.compute(
    lat: widget.lat,
    lon: widget.lon,
    localDate: widget.date,
    weather: _weather,
    issTle: _issTle,
  );

  Future<void> _loadAsync() async {
    final futures = <Future<void>>[];
    if (_weather == null) {
      futures.add(() async {
        try {
          final fetcher =
              widget.fetchWeather ?? LocationWeatherService.instance.fetch;
          final w = await fetcher(widget.lat, widget.lon);
          if (mounted && w != null) {
            setState(() {
              _weather = w;
              _summary = _recompute();
            });
          }
        } catch (_) {}
      }());
    }
    futures.add(() async {
      try {
        final fetcher = widget.fetchIssTle ?? IssTleService.instance.getTle;
        final tle = await fetcher();
        if (mounted && tle != null) {
          setState(() {
            _issTle = tle;
            _summary = _recompute();
          });
        }
      } catch (_) {}
    }());
    await Future.wait(futures);
  }

  String _fmtTime(DateTime? utc) {
    if (utc == null) return '--';
    final l = utc.toLocal();
    final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
    final m = l.minute.toString().padLeft(2, '0');
    final ap = l.hour >= 12 ? 'PM' : 'AM';
    return '$h:$m $ap';
  }

  String _fmtDuration(Duration? d) {
    if (d == null) return 'None';
    final h = d.inHours;
    final m = d.inMinutes % 60;
    return '${h}h ${m}m';
  }

  @override
  Widget build(BuildContext context) {
    final s = _summary;
    final tw = s.twilights;
    final darkDur = tw.trueDarknessDuration;

    return Container(
      key: const Key('tonights-sky-card'),
      padding: EdgeInsets.all(widget.compact ? 12 : 14),
      decoration: BoxDecoration(
        color: const Color(0xFF141824),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.nights_stay, color: Colors.white, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.title ?? "Tonight's Sky",
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (widget.onOpenStarFinder != null)
                TextButton.icon(
                  key: const Key('open-star-finder-btn'),
                  onPressed: widget.onOpenStarFinder,
                  icon: const Icon(Icons.auto_awesome, size: 16),
                  label: const Text('Star Finder'),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.amberAccent,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),

          // Sun & Astronomical Darkness
          _infoRow(
            Icons.wb_twilight,
            'Sunset / Sunrise',
            '${_fmtTime(tw.sunset)}  •  ${_fmtTime(tw.sunrise)}',
          ),
          _infoRow(
            Icons.dark_mode_outlined,
            'True Darkness',
            tw.astroDusk != null && tw.astroDawn != null
                ? '${_fmtTime(tw.astroDusk)} – ${_fmtTime(tw.astroDawn)} (${_fmtDuration(darkDur)})'
                : widget.title == null
                      ? 'No full astronomical darkness tonight'
                      : 'No full astronomical darkness this night',
          ),

          // Moon phase, illumination, rise/set
          _infoRow(
            Icons.brightness_3,
            'Moon',
            '${s.moonPhase.phaseName} (${s.moonPhase.illuminationPercent}%)  •  '
                'Rise ${_fmtTime(s.moonRiseSet.rise)} / Set ${_fmtTime(s.moonRiseSet.set)}',
          ),

          // Overnight cloud cover (omitted if unavailable)
          if (s.overnightCloudCoverPercent != null)
            _infoRow(
              Icons.cloud_outlined,
              'Overnight Clouds',
              '${s.overnightCloudCoverPercent}% avg cloud cover',
            ),

          // Visible planets
          if (s.visiblePlanets.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              widget.title == null
                  ? 'VISIBLE PLANETS TONIGHT'
                  : 'VISIBLE PLANETS THIS NIGHT',
              style: const TextStyle(
                color: Colors.white54,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.6,
              ),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: s.visiblePlanets.map((p) {
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '${p.body.label}: ${_fmtTime(p.bestTimeUtc)} ${p.directionLabel} (${p.maxAltitudeDeg.round()}°)',
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                );
              }).toList(),
            ),
          ],

          // Meteor showers within ±7 days
          if (s.activeMeteorShowers.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Text(
              'METEOR SHOWER PEAKS (±7 DAYS • IMO)',
              style: TextStyle(
                color: Colors.white54,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.6,
              ),
            ),
            const SizedBox(height: 4),
            for (final m in s.activeMeteorShowers)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  '• ${m.shower.name} (ZHR ~${m.shower.zhr}) — ${_peakDeltaLabel(m.daysFromPeak)}',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ),
          ],

          // ISS visible passes
          if (s.issPasses.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Text(
              'ISS VISIBLE PASSES (NEXT 3 NIGHTS)',
              style: TextStyle(
                color: Colors.white54,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.6,
              ),
            ),
            const SizedBox(height: 4),
            for (final pass in s.issPasses.take(widget.compact ? 2 : 4))
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  '• ${_fmtDayTime(pass.riseUtc)} — max ${pass.maxElevationDeg.round()}° '
                  '(${AstronomyEngine.cardinal8(pass.riseAzDeg)}→${AstronomyEngine.cardinal8(pass.setAzDeg)}, '
                  '${pass.duration.inMinutes}m)',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ),
          ],
        ],
      ),
    );
  }

  String _peakDeltaLabel(int days) {
    if (widget.title != null) {
      if (days == 0) return 'peaks this night';
      final n = days.abs();
      final unit = n == 1 ? 'day' : 'days';
      return days > 0
          ? 'peaks $n $unit after this night'
          : 'peaked $n $unit before this night';
    }
    if (days == 0) return 'peaks tonight';
    if (days == 1) return 'peaks tomorrow';
    if (days == -1) return 'peaked yesterday';
    if (days > 0) return 'peaks in $days days';
    return 'peaked ${-days} days ago';
  }

  String _fmtDayTime(DateTime utc) {
    final l = utc.toLocal();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
                    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[l.month - 1]} ${l.day}, ${_fmtTime(utc)}';
  }

  Widget _infoRow(IconData icon, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: Colors.white54, size: 15),
          const SizedBox(width: 8),
          SizedBox(
            width: 112,
            child: Text(
              label,
              style: const TextStyle(color: Colors.white60, fontSize: 12),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
