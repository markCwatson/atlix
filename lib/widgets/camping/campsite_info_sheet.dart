import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../screens/share_items_screen.dart';
import '../../services/backup/share_data.dart';
import '../../models/campsite.dart';
import '../../models/location_weather.dart';
import '../../services/location_weather_service.dart';
import '../../services/saved_photo_store.dart';
import '../../services/sun_moon_calc.dart';
import '../../services/units.dart';
import '../../screens/sky/star_finder_screen.dart';
import '../sky/tonights_sky_card.dart';

/// Info card bottom sheet for a campsite or private My Camp.
class CampsiteInfoSheet extends StatefulWidget {
  final Campsite site;
  final Units units;
  final double? distanceMeters;
  final Future<LocationWeather?> Function(double lat, double lon)? fetchWeather;
  final VoidCallback? onDirections;
  final VoidCallback? onAddToTrip;
  final VoidCallback? onEditMyCamp;
  final VoidCallback? onDeleteMyCamp;
  final DateTime? now;

  const CampsiteInfoSheet({
    super.key,
    required this.site,
    this.units = Units.imperial,
    this.distanceMeters,
    this.fetchWeather,
    this.onDirections,
    this.onAddToTrip,
    this.onEditMyCamp,
    this.onDeleteMyCamp,
    this.now,
  });

  @override
  State<CampsiteInfoSheet> createState() => _CampsiteInfoSheetState();
}

class _CampsiteInfoSheetState extends State<CampsiteInfoSheet> {
  double? _overnightLowF;
  File? _photoFile;

  @override
  void initState() {
    super.initState();
    _loadOvernightLow();
    _loadPhoto();
  }

  Future<void> _loadOvernightLow() async {
    try {
      final fetcher = widget.fetchWeather ?? LocationWeatherService.instance.fetch;
      final weather = await fetcher(widget.site.lat, widget.site.lon);
      if (!mounted || weather == null || weather.daily.isEmpty) return;
      setState(() => _overnightLowF = weather.daily.first.lowF);
    } catch (_) {}
  }

  Future<void> _loadPhoto() async {
    final path = widget.site.photoPath;
    if (path == null || path.isEmpty) return;
    try {
      final f = await SavedPhotoStore.waypoints.find(path);
      if (mounted && f != null) setState(() => _photoFile = f);
    } catch (_) {}
  }

  String _formatLocalTime(DateTime? utc) {
    if (utc == null) return '--';
    final local = utc.toLocal();
    final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final min = local.minute.toString().padLeft(2, '0');
    final ampm = local.hour >= 12 ? 'PM' : 'AM';
    return '$hour:$min $ampm';
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.site;
    final sun = SunMoonCalc.sunTimes(widget.now ?? DateTime.now(), s.lat, s.lon);

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.name,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 19,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${s.agency} • ${s.source.label}',
                        style: const TextStyle(color: Colors.white70, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                if (widget.distanceMeters != null)
                  Chip(
                    label: Text(widget.units.distance(widget.distanceMeters!)),
                    backgroundColor: Colors.white12,
                    labelStyle: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _badge(s.type.label, Colors.greenAccent),
                _badge(s.fee.label, s.fee == CampsiteFee.free ? Colors.lightGreenAccent : Colors.amberAccent),
                if (s.reservable != null)
                  _badge(s.reservable! ? 'Reservable' : 'First-come', Colors.lightBlueAccent),
                if (s.tent == true) _badge('Tent', Colors.tealAccent),
                if (s.rv == true) _badge('RV', Colors.orangeAccent),
                if (s.siteCount != null && s.siteCount! > 1)
                  _badge('${s.siteCount} sites', Colors.white70),
              ],
            ),
            if (s.rating != null && s.rating! > 0) ...[
              const SizedBox(height: 10),
              Row(
                children: List.generate(
                  5,
                  (i) => Icon(
                    i < s.rating! ? Icons.star : Icons.star_border,
                    color: Colors.amberAccent,
                    size: 18,
                  ),
                ),
              ),
            ],
            if (_photoFile != null) ...[
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.file(
                  _photoFile!,
                  height: 160,
                  width: double.infinity,
                  fit: BoxFit.cover,
                ),
              ),
            ],
            if (s.notes != null && s.notes!.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                s.notes!,
                style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.4),
              ),
            ],
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _metric(
                      Icons.wb_twilight,
                      'Sunrise',
                      _formatLocalTime(sun.sunrise),
                    ),
                  ),
                  Expanded(
                    child: _metric(
                      Icons.nights_stay_outlined,
                      'Sunset',
                      _formatLocalTime(sun.sunset),
                    ),
                  ),
                  if (_overnightLowF != null)
                    Expanded(
                      child: _metric(
                        Icons.thermostat,
                        'Overnight Low',
                        widget.units.temperatureFromF(_overnightLowF!),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            TonightsSkyCard(
              lat: s.lat,
              lon: s.lon,
              date: widget.now ?? DateTime.now(),
              fetchWeather: widget.fetchWeather,
              compact: true,
              onOpenStarFinder: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => StarFinderScreen(lat: s.lat, lon: s.lon),
                  ),
                );
              },
            ),
            const SizedBox(height: 10),
            Text(
              'Coordinates: ${s.lat.toStringAsFixed(5)}, ${s.lon.toStringAsFixed(5)}',
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (widget.onDirections != null)
                  FilledButton.icon(
                    onPressed: () {
                      Navigator.of(context).pop();
                      widget.onDirections!();
                    },
                    icon: const Icon(Icons.directions, size: 18),
                    label: const Text('Directions'),
                  ),
                if (widget.onAddToTrip != null)
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(context).pop();
                      widget.onAddToTrip!();
                    },
                    icon: const Icon(Icons.add_location_alt_outlined, size: 18),
                    label: const Text('Add to Trip'),
                  ),
                if (s.url != null)
                  OutlinedButton.icon(
                    key: const Key('campsite-open-link'),
                    onPressed: () async {
                      final uri = Uri.tryParse(s.url!);
                      if (uri != null) {
                        await launchUrl(uri, mode: LaunchMode.externalApplication);
                      }
                    },
                    icon: const Icon(Icons.open_in_new, size: 18),
                    label: const Text('Website'),
                  ),
                if (s.isMyCamp && widget.onEditMyCamp != null)
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(context).pop();
                      widget.onEditMyCamp!();
                    },
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Edit'),
                  ),
                if (s.isMyCamp)
                  OutlinedButton.icon(
                    key: const Key('share-item-my_camps'),
                    onPressed: () => openShareItems(
                      context,
                      ShareSelection.of('my_camps', [s.id]),
                    ),
                    icon: const Icon(Icons.share_outlined, size: 18),
                    label: const Text('Share'),
                  ),
                if (s.isMyCamp && widget.onDeleteMyCamp != null)
                  TextButton.icon(
                    onPressed: () {
                      Navigator.of(context).pop();
                      widget.onDeleteMyCamp!();
                    },
                    icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 18),
                    label: const Text('Delete', style: TextStyle(color: Colors.redAccent)),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              s.source.attribution,
              key: const Key('campsite-attribution'),
              style: const TextStyle(color: Colors.white54, fontSize: 11),
            ),
            const SizedBox(height: 6),
            const Text(
              kCampingDisclaimer,
              key: Key('campsite-disclaimer'),
              style: TextStyle(color: Colors.white38, fontSize: 11, height: 1.35),
            ),
          ],
        ),
      ),
    );
  }

  Widget _badge(String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: color.withValues(alpha: 0.45)),
    ),
    child: Text(
      text,
      style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w600),
    ),
  );

  Widget _metric(IconData icon, String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Icon(icon, size: 14, color: Colors.white54),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              style: const TextStyle(color: Colors.white54, fontSize: 11),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      const SizedBox(height: 4),
      Text(
        value,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
    ],
  );
}
