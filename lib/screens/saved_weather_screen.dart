import 'package:flutter/material.dart';

import '../blocs/units_cubit.dart';
import '../models/weather_profile.dart';
import '../services/location_weather_service.dart';
import '../services/region_lookup.dart';
import '../services/weather_profile_service.dart';
import '../widgets/app_notification.dart';
import '../widgets/weather/location_weather_sheet.dart';

/// Lists saved weather snapshots (v2: full forecast for a 10 km circle)
/// and legacy wind-only profiles. Tap to play back on the map; rename,
/// refresh (when online) or delete from each row's menu.
class SavedWeatherScreen extends StatefulWidget {
  /// Invoked when the user taps a profile to play it back on the map.
  final void Function(WeatherProfile profile)? onApply;

  /// Whether the user has Pro (saved weather snapshots are Pro).
  final bool isPro;
  final VoidCallback? onUpgrade;

  final WeatherProfileService? service;
  final LocationWeatherService? weatherService;

  const SavedWeatherScreen({
    super.key,
    this.onApply,
    this.isPro = true,
    this.onUpgrade,
    this.service,
    this.weatherService,
  });

  @override
  State<SavedWeatherScreen> createState() => _SavedWeatherScreenState();
}

class _SavedWeatherScreenState extends State<SavedWeatherScreen> {
  late final WeatherProfileService _service =
      widget.service ?? WeatherProfileService();
  late final LocationWeatherService _weather =
      widget.weatherService ?? LocationWeatherService.instance;
  List<WeatherProfile>? _profiles;
  final Set<String> _refreshing = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final profiles = await _service.loadAll();
    if (mounted) setState(() => _profiles = profiles);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[900],
      appBar: AppBar(
        title: const Text('Saved Weather'),
        backgroundColor: Colors.grey[850],
        foregroundColor: Colors.white,
        actions: [
          if (widget.isPro && _profiles != null && _profiles!.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep),
              tooltip: 'Delete All',
              onPressed: _deleteAll,
            ),
        ],
      ),
      body: !widget.isPro
          ? _locked()
          : _profiles == null
          ? const Center(
              child: CircularProgressIndicator(color: Colors.orangeAccent),
            )
          : _profiles!.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.bookmark_border,
                      color: Colors.white24,
                      size: 64,
                    ),
                    SizedBox(height: 12),
                    Text(
                      'No saved weather yet',
                      style: TextStyle(color: Colors.white54, fontSize: 16),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Open the weather sheet for a spot and tap '
                      '"Save for offline" to keep its forecast and 10 km area.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white38, fontSize: 13),
                    ),
                  ],
                ),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: _profiles!.length,
              itemBuilder: (context, index) {
                final p = _profiles![index];
                return _SavedWeatherTile(
                  profile: p,
                  refreshing: _refreshing.contains(p.id),
                  onTap: widget.onApply != null
                      ? () {
                          widget.onApply!(p);
                          Navigator.pop(context);
                        }
                      : null,
                  onRename: () => _rename(p),
                  onRefresh: () => _refresh(p),
                  onDelete: () => _delete(p),
                );
              },
            ),
    );
  }

  Widget _locked() => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.lock_outline, color: Colors.white24, size: 64),
          const SizedBox(height: 12),
          const Text(
            'Saved weather is a Pro feature',
            style: TextStyle(color: Colors.white70, fontSize: 16),
          ),
          const SizedBox(height: 4),
          const Text(
            'Save a spot\'s full forecast for a 10 km area and play it '
            'back offline on the map.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white38, fontSize: 13),
          ),
          const SizedBox(height: 16),
          if (widget.onUpgrade != null)
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.orangeAccent,
                foregroundColor: Colors.black,
              ),
              onPressed: () {
                Navigator.pop(context);
                widget.onUpgrade!();
              },
              child: const Text('Upgrade to Pro'),
            ),
        ],
      ),
    ),
  );

  Future<bool> _confirm(String title, String body, String action) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.grey[850],
        title: Text(title, style: const TextStyle(color: Colors.white)),
        content: Text(body, style: const TextStyle(color: Colors.white70)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(
              'Cancel',
              style: TextStyle(color: Colors.white54),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action, style: const TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _deleteAll() async {
    final count = _profiles?.length ?? 0;
    if (count == 0) return;
    if (await _confirm(
          'Delete All?',
          'This will permanently remove all $count saved weather profiles.',
          'Delete All',
        ) &&
        mounted) {
      for (final p in List<WeatherProfile>.from(_profiles!)) {
        await _service.delete(p.id);
      }
      _load();
    }
  }

  Future<void> _delete(WeatherProfile profile) async {
    if (await _confirm(
          'Delete Saved Weather?',
          'This will permanently remove "${profile.displayName}".',
          'Delete',
        ) &&
        mounted) {
      await _service.delete(profile.id);
      _load();
    }
  }

  Future<void> _rename(WeatherProfile profile) async {
    final controller = TextEditingController(text: profile.displayName);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.grey[850],
        title: const Text(
          'Rename Saved Weather',
          style: TextStyle(color: Colors.white),
        ),
        content: TextField(
          key: const ValueKey('rename-saved-weather-field'),
          controller: controller,
          autofocus: true,
          maxLength: 60,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'Name',
            hintStyle: TextStyle(color: Colors.white24),
            enabledBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: Colors.white24),
            ),
            focusedBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: Colors.orangeAccent),
            ),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text(
              'Cancel',
              style: TextStyle(color: Colors.white54),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text(
              'Save',
              style: TextStyle(color: Colors.orangeAccent),
            ),
          ),
        ],
      ),
    );
    final trimmed = name?.trim();
    if (trimmed == null || trimmed.isEmpty || !mounted) return;
    await _service.update(profile.copyWith(name: trimmed));
    _load();
  }

  Future<void> _refresh(WeatherProfile profile) async {
    if (_refreshing.contains(profile.id)) return;
    setState(() => _refreshing.add(profile.id));
    _weather.clearCache();
    final w = await _weather.fetch(profile.latitude, profile.longitude);
    if (!mounted) return;
    setState(() => _refreshing.remove(profile.id));
    if (w == null) {
      AppNotification.warning(
        context,
        'Couldn\'t refresh: no connection. The saved forecast is unchanged.',
      );
      return;
    }
    final now = DateTime.now().toUtc();
    final updated = profile.hasSnapshot
        ? profile.copyWith(weather: w, savedAtUtc: now)
        : WeatherProfile.snapshot(
            id: profile.id,
            name: profile.name ?? profile.label,
            latitude: profile.latitude,
            longitude: profile.longitude,
            weather: w,
            savedAt: now,
            radiusMeters: profile.radiusMeters,
          );
    await _service.update(updated);
    if (!mounted) return;
    AppNotification.success(context, 'Saved weather refreshed.');
    _load();
  }
}

/// Short "Saved …" age/date text.
String savedWeatherAge(DateTime savedUtc, {DateTime? now}) {
  final n = (now ?? DateTime.now()).toUtc();
  final d = n.difference(savedUtc.toUtc());
  if (d.inMinutes < 1) return 'Saved just now';
  if (d.inHours < 1) return 'Saved ${d.inMinutes}m ago';
  if (d.inDays < 1) return 'Saved ${d.inHours}h ago';
  if (d.inDays < 7) return 'Saved ${d.inDays}d ago';
  final l = savedUtc.toLocal();
  return 'Saved ${l.month}/${l.day}/${l.year}';
}

class _SavedWeatherTile extends StatelessWidget {
  final WeatherProfile profile;
  final bool refreshing;
  final VoidCallback? onTap;
  final VoidCallback onRename;
  final VoidCallback onRefresh;
  final VoidCallback onDelete;

  const _SavedWeatherTile({
    required this.profile,
    required this.refreshing,
    this.onTap,
    required this.onRename,
    required this.onRefresh,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final units = context.units;
    final p = profile;
    final w = p.weather;
    final region = RegionLookup.lookup(p.latitude, p.longitude);
    final coords = LocationWeatherSheet.formatCoords(p.latitude, p.longitude);
    final km = p.radiusMeters / 1000;
    final area =
        '${km == km.roundToDouble() ? km.toStringAsFixed(0) : km.toStringAsFixed(1)} km area';
    final place = region != null ? '$region · $coords' : coords;

    final String summary;
    final IconData icon;
    if (w != null) {
      final c = w.current;
      final precip = w.today?.precipitationIn ?? c.precipitationIn;
      summary = [
        c.condition.label,
        units.temperatureFromF(c.temperatureF),
        '${units.speedFromMph(c.windSpeedMph)} '
            '${WeatherProfile.compassLabel(c.windDirectionDeg)}',
        if (precip > 0) '${units.precipitationFromInches(precip)} precip',
      ].join(' · ');
      icon = c.condition.icon;
    } else {
      summary =
          'Wind ${units.speedFromMph(p.windSpeedMph)} '
          '${WeatherProfile.compassLabel(p.windDirectionDeg)}';
      icon = Icons.air;
    }

    return ListTile(
      key: ValueKey('saved-weather-${p.id}'),
      contentPadding: const EdgeInsets.only(left: 16, right: 4),
      leading: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: Colors.grey[800],
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, color: Colors.orangeAccent, size: 24),
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              p.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          if (!p.hasSnapshot) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: Colors.white12,
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Text(
                'Wind only',
                style: TextStyle(color: Colors.white54, fontSize: 10),
              ),
            ),
          ],
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            summary,
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
          Text(
            '$place · $area',
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
          Text(
            savedWeatherAge(p.savedTimeUtc),
            style: const TextStyle(color: Colors.white38, fontSize: 11),
          ),
        ],
      ),
      isThreeLine: true,
      trailing: refreshing
          ? const Padding(
              padding: EdgeInsets.all(12),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.orangeAccent,
                ),
              ),
            )
          : PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert, color: Colors.white54),
              color: Colors.grey[850],
              onSelected: (v) {
                switch (v) {
                  case 'rename':
                    onRename();
                  case 'refresh':
                    onRefresh();
                  case 'delete':
                    onDelete();
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'rename',
                  child: Text('Rename', style: TextStyle(color: Colors.white)),
                ),
                PopupMenuItem(
                  value: 'refresh',
                  child: Text(
                    p.hasSnapshot ? 'Refresh forecast' : 'Upgrade to forecast',
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
                const PopupMenuItem(
                  value: 'delete',
                  child: Text('Delete', style: TextStyle(color: Colors.red)),
                ),
              ],
            ),
      onTap: onTap,
    );
  }
}
