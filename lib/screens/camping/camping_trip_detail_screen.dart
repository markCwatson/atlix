import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../models/camping_trip.dart';
import '../../models/campsite.dart';
import '../../models/location_weather.dart';
import '../../models/trip.dart';
import '../../services/camping/camping_storage_service.dart';
import '../../services/location_weather_service.dart';
import '../../services/units.dart';
import '../../services/waypoint_directions_service.dart';
import '../../widgets/sky/tonights_sky_card.dart';
import '../sky/star_finder_screen.dart';

/// Multi-night camping trip detail screen with nightly camps, drive legs,
/// per-night weather forecasts, and an editable packing checklist.
class CampingTripDetailScreen extends StatefulWidget {
  final CampingTrip trip;
  final List<Campsite> availableSites;
  final Units units;
  final CampingStorageService? storage;
  final ValueChanged<Campsite>? onDirections;
  final Future<LocationWeather?> Function(double lat, double lon)? fetchWeather;
  final Future<WaypointDirectionsRoute> Function({
    required double fromLat,
    required double fromLon,
    required double toLat,
    required double toLon,
    required String targetName,
  })?
  fetchLeg;

  const CampingTripDetailScreen({
    super.key,
    required this.trip,
    required this.availableSites,
    this.units = Units.imperial,
    this.storage,
    this.onDirections,
    this.fetchWeather,
    this.fetchLeg,
  });

  @override
  State<CampingTripDetailScreen> createState() =>
      _CampingTripDetailScreenState();
}

class _CampingTripDetailScreenState extends State<CampingTripDetailScreen> {
  CampingStorageService get _storage =>
      widget.storage ?? CampingStorageService.instance;
  late CampingTrip _trip;
  final Map<String, DailyWeather> _nightWeather = {};
  final Map<String, ({double meters, double seconds, bool isStraightLine})>
  _legs = {};

  @override
  void initState() {
    super.initState();
    _trip = widget.trip;
    _refreshEnrichments();
  }

  Future<void> _save(CampingTrip updated) async {
    setState(() => _trip = updated);
    await _storage.saveTrip(updated);
  }

  Future<void> _refreshEnrichments() async {
    final nights = _trip.nights;
    final weatherFetcher =
        widget.fetchWeather ?? LocationWeatherService.instance.fetch;
    for (var i = 0; i < nights.length; i++) {
      final n = nights[i];
      try {
        final w = await weatherFetcher(n.lat, n.lon);
        if (mounted && w != null && w.daily.isNotEmpty) {
          final dayIdx = i < w.daily.length ? i : w.daily.length - 1;
          setState(() => _nightWeather[n.id] = w.daily[dayIdx]);
        }
      } catch (_) {}
    }

    if (nights.length < 2) return;
    final dirs = WaypointDirectionsService();
    for (var i = 0; i < nights.length - 1; i++) {
      final from = nights[i];
      final to = nights[i + 1];
      final key = '${from.id}->${to.id}';
      try {
        final route = widget.fetchLeg != null
            ? await widget.fetchLeg!(
                fromLat: from.lat,
                fromLon: from.lon,
                toLat: to.lat,
                toLon: to.lon,
                targetName: to.campName,
              )
            : await dirs.fetchRoute(
                fromLat: from.lat,
                fromLon: from.lon,
                toLat: to.lat,
                toLon: to.lon,
                targetName: to.campName,
              );
        if (!mounted) return;
        setState(() {
          _legs[key] = (
            meters: route.distanceMeters,
            seconds: route.durationSeconds,
            isStraightLine: route.isStraightLineFallback,
          );
        });
      } catch (_) {
        final dist = haversineDistanceMeters(
          from.lat,
          from.lon,
          to.lat,
          to.lon,
        );
        if (!mounted) return;
        setState(() {
          _legs[key] = (
            meters: dist,
            seconds: dist / 20.0,
            isStraightLine: true,
          );
        });
      }
    }
  }

  String _formatDuration(double seconds) {
    final mins = (seconds / 60).round();
    if (mins < 60) return '$mins min';
    final h = mins ~/ 60;
    final m = mins % 60;
    return m == 0 ? '${h}h' : '${h}h ${m}m';
  }

  Future<void> _addNight() async {
    final candidates = widget.availableSites
        .where((s) => s.type != CampsiteType.individualSite)
        .toList();
    final picked = await showModalBottomSheet<Campsite>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.grey[900],
      builder: (ctx) => _PickCampForNightSheet(sites: candidates),
    );
    if (picked == null) return;
    final nextNum = _trip.nights.length + 1;
    final night = CampingTripNight(
      id: const Uuid().v4(),
      nightNumber: nextNum,
      campName: picked.name,
      lat: picked.lat,
      lon: picked.lon,
      campsiteId: picked.id,
      sourceLabel: picked.agency,
    );
    await _save(_trip.copyWith(nights: [..._trip.nights, night]));
    await _refreshEnrichments();
  }

  Future<void> _removeNight(String nightId) async {
    final remaining = _trip.nights.where((n) => n.id != nightId).toList();
    final renumbered = [
      for (var i = 0; i < remaining.length; i++)
        remaining[i].copyWith(nightNumber: i + 1),
    ];
    await _save(_trip.copyWith(nights: renumbered));
    await _refreshEnrichments();
  }

  Future<void> _addPackingItem() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Packing Item'),
        content: TextField(
          key: const Key('add-packing-item-field'),
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'e.g. Bear spray'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('add-packing-item-confirm'),
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    final item = PackingItem(
      id: const Uuid().v4(),
      name: name,
      category: 'Custom',
    );
    await _save(_trip.copyWith(packingList: [..._trip.packingList, item]));
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(_trip.name),
          bottom: TabBar(
            tabs: [
              Tab(text: 'Nights (${_trip.nights.length})'),
              Tab(
                text:
                    'Packing (${_trip.packedCount}/${_trip.packingList.length})',
              ),
            ],
          ),
        ),
        body: TabBarView(children: [_buildNightsTab(), _buildPackingTab()]),
      ),
    );
  }

  Widget _buildNightsTab() {
    return Column(
      children: [
        Expanded(
          child: _trip.nights.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Add your first night camp from downloaded campsites or My Camps.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white54),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _trip.nights.length,
                  itemBuilder: (context, i) {
                    final n = _trip.nights[i];
                    final weather = _nightWeather[n.id];
                    final leg = i < _trip.nights.length - 1
                        ? _legs['${n.id}->${_trip.nights[i + 1].id}']
                        : null;
                    return Column(
                      children: [
                        Card(
                          child: ListTile(
                            leading: CircleAvatar(
                              backgroundColor: Colors.orangeAccent.withValues(
                                alpha: 0.2,
                              ),
                              child: Text(
                                'N${n.nightNumber}',
                                style: const TextStyle(
                                  color: Colors.orangeAccent,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            title: Text(n.campName),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (n.sourceLabel != null)
                                  Text(
                                    n.sourceLabel!,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                if (weather != null)
                                  Text(
                                    '${WeatherCondition.fromWmo(weather.weatherCode).label} • High ${widget.units.temperatureFromF(weather.highF)} / Low ${widget.units.temperatureFromF(weather.lowF)}',
                                    style: const TextStyle(
                                      color: Colors.lightBlueAccent,
                                      fontSize: 12,
                                    ),
                                  ),
                              ],
                            ),
                            trailing: IconButton(
                              icon: const Icon(
                                Icons.delete_outline,
                                color: Colors.redAccent,
                              ),
                              onPressed: () => _removeNight(n.id),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 6, bottom: 4),
                          child: Theme(
                            data: Theme.of(
                              context,
                            ).copyWith(dividerColor: Colors.transparent),
                            child: ExpansionTile(
                              key: Key('trip-night-sky-${n.id}'),
                              initiallyExpanded: false,
                              tilePadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              leading: const Icon(
                                Icons.nights_stay,
                                color: Colors.white70,
                                size: 18,
                              ),
                              title: Text(
                                "Night ${n.nightNumber} Sky",
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                ),
                              ),
                              children: [
                                TonightsSkyCard(
                                  lat: n.lat,
                                  lon: n.lon,
                                  date: (_trip.startDate ?? DateTime.now()).add(
                                    Duration(days: i),
                                  ),
                                  fetchWeather: widget.fetchWeather,
                                  compact: true,
                                  onOpenStarFinder: () {
                                    Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => StarFinderScreen(
                                          lat: n.lat,
                                          lon: n.lon,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (leg != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.directions_car,
                                  size: 15,
                                  color: Colors.white54,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '${widget.units.distance(leg.meters)} • ${_formatDuration(leg.seconds)}${leg.isStraightLine ? ' (est.)' : ''}',
                                  style: const TextStyle(
                                    color: Colors.white54,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    );
                  },
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const Key('add-trip-night-btn'),
                onPressed: _addNight,
                icon: const Icon(Icons.add_location_alt_outlined),
                label: const Text('Add Night Camp'),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPackingTab() {
    final total = _trip.packingList.length;
    final packed = _trip.packedCount;
    return Column(
      children: [
        if (total > 0)
          LinearProgressIndicator(
            value: packed / total,
            minHeight: 4,
            color: Colors.greenAccent,
          ),
        Expanded(
          child: ListView.builder(
            itemCount: _trip.packingList.length,
            itemBuilder: (context, i) {
              final item = _trip.packingList[i];
              return CheckboxListTile(
                value: item.isChecked,
                title: Text(
                  item.name,
                  style: TextStyle(
                    decoration: item.isChecked
                        ? TextDecoration.lineThrough
                        : null,
                    color: item.isChecked ? Colors.white54 : Colors.white,
                  ),
                ),
                subtitle: item.category == null ? null : Text(item.category!),
                secondary: IconButton(
                  icon: const Icon(
                    Icons.close,
                    size: 18,
                    color: Colors.white38,
                  ),
                  onPressed: () {
                    final updated = _trip.packingList
                        .where((x) => x.id != item.id)
                        .toList();
                    _save(_trip.copyWith(packingList: updated));
                  },
                ),
                onChanged: (checked) {
                  final updated = [
                    for (final x in _trip.packingList)
                      x.id == item.id
                          ? x.copyWith(isChecked: checked ?? false)
                          : x,
                  ];
                  _save(_trip.copyWith(packingList: updated));
                },
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('add-packing-item-btn'),
                onPressed: _addPackingItem,
                icon: const Icon(Icons.add),
                label: const Text('Add Packing Item'),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PickCampForNightSheet extends StatefulWidget {
  final List<Campsite> sites;
  const _PickCampForNightSheet({required this.sites});

  @override
  State<_PickCampForNightSheet> createState() => _PickCampForNightSheetState();
}

class _PickCampForNightSheetState extends State<_PickCampForNightSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final matches = widget.sites
        .where(
          (s) =>
              _query.isEmpty ||
              s.name.toLowerCase().contains(_query.toLowerCase()),
        )
        .take(80)
        .toList();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Pick Night Camp',
              style: TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search campsites or My Camps...',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              onChanged: (v) => setState(() => _query = v.trim()),
            ),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: matches.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(20),
                      child: Text(
                        'No campsites loaded yet. Turn on the Campsites layer, download an area, or add a My Camp first.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white54),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: matches.length,
                      itemBuilder: (ctx, i) {
                        final s = matches[i];
                        return ListTile(
                          title: Text(
                            s.name,
                            style: const TextStyle(color: Colors.white),
                          ),
                          subtitle: Text(
                            '${s.agency} • ${s.type.shortLabel}',
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 12,
                            ),
                          ),
                          onTap: () => Navigator.of(ctx).pop(s),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
