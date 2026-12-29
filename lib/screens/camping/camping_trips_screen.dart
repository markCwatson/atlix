import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../models/camping_trip.dart';
import '../../models/campsite.dart';
import '../../services/camping/camping_forecast.dart';
import '../../services/camping/camping_storage_service.dart';
import '../../services/camping/camping_trip_lifecycle.dart';
import '../../services/camping/camping_trip_links.dart';
import '../../services/units.dart';
import '../../widgets/camping/camping_trip_status.dart';
import '../../widgets/share_selection.dart';
import 'camping_trip_detail_screen.dart';

/// Multi-night Camping Trips list modeled on the Hiking Trips screen.
class CampingTripsScreen extends StatefulWidget {
  final List<Campsite> availableSites;
  final Units units;
  final CampingStorageService? storage;
  final ValueChanged<Campsite>? onDirections;
  final CampingTripMapHooks? mapHooks;

  const CampingTripsScreen({
    super.key,
    required this.availableSites,
    this.units = Units.imperial,
    this.storage,
    this.onDirections,
    this.mapHooks,
  });

  @override
  State<CampingTripsScreen> createState() => _CampingTripsScreenState();
}

class _CampingTripsScreenState extends State<CampingTripsScreen>
    with ShareSelectionState {
  @override
  String get shareDomain => 'camping_trips';

  CampingStorageService get _storage =>
      widget.storage ?? CampingStorageService.instance;
  List<CampingTrip> _trips = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final trips = await _storage.loadTrips();
    if (!mounted) return;
    setState(() {
      _trips = trips;
      _loading = false;
    });
  }

  Future<void> _createTrip() async {
    final ctrl = TextEditingController();
    DateTime? startDate;
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('New Camping Trip'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const Key('new-camping-trip-name'),
                controller: ctrl,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'e.g. Rockies Overland Loop',
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                key: const Key('new-camping-trip-date'),
                icon: const Icon(Icons.event, size: 18),
                label: Text(
                  startDate == null
                      ? 'Set start date'
                      : 'Starts ${formatCampingDate(startDate!)}',
                ),
                onPressed: () async {
                  final picked = await pickCampingStartDate(ctx, startDate);
                  if (picked != null && ctx.mounted) {
                    setDialogState(() => startDate = picked);
                  }
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('create-camping-trip-confirm'),
              onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );
    if (name == null || name.isEmpty) return;
    final now = DateTime.now();
    final trip = CampingTrip(
      id: const Uuid().v4(),
      name: name,
      startDate: startDate,
      packingList: defaultCampingPackingList(),
      createdAt: now,
      updatedAt: now,
    );
    await _storage.saveTrip(trip);
    await _reload();
    if (!mounted) return;
    await _openDetail(trip);
  }

  Future<void> _openDetail(CampingTrip trip) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CampingTripDetailScreen(
          trip: trip,
          availableSites: widget.availableSites,
          units: widget.units,
          storage: _storage,
          onDirections: widget.onDirections,
          mapHooks: widget.mapHooks,
        ),
      ),
    );
    await _reload();
  }

  List<Widget> _rows() {
    final active = _trips.where((t) => t.isActive).toList();
    final planned = _trips.where((t) => t.isPlanned).toList();
    final done = _trips.where((t) => t.isCompleted).toList()
      ..sort((a, b) => b.endedAt!.compareTo(a.endedAt!));
    final rows = <Widget>[];
    void add(String? header, String key, List<CampingTrip> trips) {
      if (trips.isEmpty) return;
      if (header != null) {
        rows.add(
          Padding(
            key: Key(key),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(
              header,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 13,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        );
      }
      for (var i = 0; i < trips.length; i++) {
        if (i > 0) rows.add(const Divider(height: 1));
        rows.add(
          ShareSelectable(
            controller: selection,
            id: trips[i].id,
            child: _row(trips[i]),
          ),
        );
      }
    }

    add('Underway', 'camping-active-header', active);
    add(
      active.isEmpty && done.isEmpty ? null : 'Planned',
      'camping-planned-header',
      planned,
    );
    add('Completed', 'camping-completed-header', done);
    return rows;
  }

  Widget _row(CampingTrip t) {
    final span = formatCampingSpan(t);
    final Widget subtitle;
    if (t.isActive) {
      subtitle = CampingTicker(
        trip: t,
        clock: DateTime.now,
        builder: (_, p) => Text(
          'Active · ${p.label}',
          style: const TextStyle(color: Colors.greenAccent),
        ),
      );
    } else if (t.isCompleted) {
      final p = CampingTripProgress.of(t, DateTime.now())!;
      final photos = t.photoPaths.length;
      subtitle = Text(
        'Ended ${formatCampingDate(t.endedAt!.toLocal())}\n'
        '${CampingTripProgress.formatDuration(p.elapsed)} • ${p.nightsLabel}'
        "${photos == 0 ? '' : ' • $photos photo${photos == 1 ? '' : 's'}'}",
      );
    } else {
      subtitle = Text(
        '${span == null ? '' : '$span\n'}${t.nights.length} night${t.nights.length == 1 ? '' : 's'} • ${t.packedCount}/${t.packingList.length} packed',
      );
    }
    return ListTile(
      key: Key('camping-trip-${t.id}'),
      tileColor: t.isActive ? Colors.greenAccent.withValues(alpha: 0.08) : null,
      leading: Icon(
        t.isActive
            ? Icons.cabin
            : t.isCompleted
            ? Icons.check_circle_outline
            : Icons.map_outlined,
        color: t.isPlanned ? Colors.orangeAccent : Colors.greenAccent,
      ),
      title: Text(t.name),
      subtitle: subtitle,
      onTap: () => _openDetail(t),
      trailing: IconButton(
        icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
        onPressed: () async {
          await _storage.deleteTrip(t.id);
          await _reload();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: selection.active
          ? ShareSelectionAppBar(
              controller: selection,
              all: [for (final t in _trips) t.id],
            )
          : AppBar(
              title: const Text('Camping Trips'),
              actions: [if (_trips.isNotEmpty) ShareSelectButton(selection)],
            ),
      floatingActionButton: selection.active
          ? null
          : FloatingActionButton.extended(
              key: const Key('new-camping-trip-btn'),
              onPressed: _createTrip,
              icon: const Icon(Icons.add),
              label: const Text('New Trip'),
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _trips.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Plan multi-night camping trips with dates, nightly camps, drive times between stops, weather for each night, and a packing checklist.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white54),
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.only(bottom: 88),
              children: _rows(),
            ),
    );
  }
}
