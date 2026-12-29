import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../models/camping_trip.dart';
import '../../models/campsite.dart';
import '../../services/camping/camping_forecast.dart';
import '../../services/camping/camping_storage_service.dart';
import '../../services/camping/camping_trip_links.dart';
import '../../services/units.dart';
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

class _CampingTripsScreenState extends State<CampingTripsScreen> {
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Camping Trips')),
      floatingActionButton: FloatingActionButton.extended(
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
          : ListView.separated(
              itemCount: _trips.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final t = _trips[i];
                return ListTile(
                  leading: const Icon(
                    Icons.map_outlined,
                    color: Colors.orangeAccent,
                  ),
                  title: Text(t.name),
                  subtitle: Text(
                    '${formatCampingSpan(t) == null ? '' : '${formatCampingSpan(t)}\n'}${t.nights.length} night${t.nights.length == 1 ? '' : 's'} • ${t.packedCount}/${t.packingList.length} packed',
                  ),
                  onTap: () => _openDetail(t),
                  trailing: IconButton(
                    icon: const Icon(
                      Icons.delete_outline,
                      color: Colors.redAccent,
                    ),
                    onPressed: () async {
                      await _storage.deleteTrip(t.id);
                      await _reload();
                    },
                  ),
                );
              },
            ),
    );
  }
}
