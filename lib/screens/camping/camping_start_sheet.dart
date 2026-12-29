import 'package:flutter/material.dart';

import '../../models/camping_trip.dart';
import '../../models/trip.dart';
import '../../services/camping/camping_forecast.dart';
import '../../services/camping/camping_trip_lifecycle.dart';
import '../../services/units.dart';
import '../../widgets/camping/camping_extras.dart';
import '../../widgets/camping/camping_trip_status.dart';

/// Pre-departure reminder: what is still unpacked, the refreshed weather and
/// the food and water estimate. Pops true to start the trip.
class CampingStartSheet extends StatefulWidget {
  final CampingTrip Function() trip;
  final Future<void> Function(CampingTrip Function(CampingTrip) change)
  onUpdate;
  final Future<void> weatherRefresh;
  final DateTime now;
  final Units units;

  const CampingStartSheet({
    super.key,
    required this.trip,
    required this.onUpdate,
    required this.weatherRefresh,
    required this.now,
    this.units = Units.imperial,
  });

  @override
  State<CampingStartSheet> createState() => _CampingStartSheetState();
}

class _CampingStartSheetState extends State<CampingStartSheet> {
  bool _weatherDone = false;

  @override
  void initState() {
    super.initState();
    widget.weatherRefresh.whenComplete(() {
      if (mounted) setState(() => _weatherDone = true);
    }).ignore();
  }

  Future<void> _update(CampingTrip Function(CampingTrip) change) async {
    await widget.onUpdate(change);
    if (mounted) setState(() {});
  }

  String _weatherText(CampingTrip t) {
    if (!_weatherDone) return 'Updating weather for each night…';
    if (t.nights.isEmpty) {
      return 'No nights planned, so there is no weather to load.';
    }
    if (t.startDate == null) {
      return "Today becomes the start date. Weather loads once the trip starts.";
    }
    var inRange = 0, saved = 0;
    DateTime? latest;
    for (var i = 0; i < t.nights.length; i++) {
      final date = t.nightDate(i);
      if (CampingForecast.windowFor(date, widget.now) !=
          CampingForecastWindow.inRange) {
        continue;
      }
      inRange++;
      final w = t.savedWeather(i);
      if (w != null) {
        saved++;
        if (latest == null || w.fetchedAt.isAfter(latest)) latest = w.fetchedAt;
      }
    }
    if (inRange == 0) return 'No nights are in forecast range yet.';
    if (saved == 0) return 'Weather unavailable. Connect to load the forecast.';
    return 'Weather saved for $saved of $inRange night${inRange == 1 ? '' : 's'} · ${formatCampingFetchedAt(latest!)}';
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.trip();
    final left = t.packingList.where((i) => !i.isChecked).length;
    final items = [
      ...t.packingList.where((i) => !i.isChecked),
      ...t.packingList.where((i) => i.isChecked),
    ];
    return Column(
      key: const Key('camping-start-sheet'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Row(
            children: [
              const Icon(Icons.checklist, color: Colors.orangeAccent),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Before you go',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      t.packingList.isEmpty
                          ? 'Your packing list is empty.'
                          : left == 0
                          ? 'Everything is packed.'
                          : '$left item${left == 1 ? '' : 's'} still to pack',
                      key: const Key('camping-start-left'),
                      style: TextStyle(
                        color: left == 0
                            ? Colors.greenAccent
                            : Colors.orangeAccent,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            key: const Key('camping-start-list'),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.lightBlueAccent.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.wb_cloudy_outlined,
                      size: 18,
                      color: Colors.lightBlueAccent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _weatherText(t),
                        key: const Key('camping-start-weather'),
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _suppliesNotice(t),
              ),
              if (left > 0)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    key: const Key('camping-mark-all-packed'),
                    onPressed: () => _update((c) => c.withAllPacked()),
                    icon: const Icon(Icons.done_all, size: 18),
                    label: const Text('Mark all packed'),
                  ),
                ),
              for (final item in items) _item(item),
              const SizedBox(height: 12),
              CampingReminders(trip: t, units: widget.units, now: widget.now),
              const SizedBox(height: 12),
              CampingSuppliesCard(trip: t, units: widget.units, flat: true),
              const SizedBox(height: 12),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    key: const Key('camping-start-back'),
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Go back'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    key: const Key('camping-start-confirm'),
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(left == 0 ? 'Start trip' : 'Start anyway'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Always-visible summary of the estimate spelled out under the list.
  Widget _suppliesNotice(CampingTrip t) {
    final s = CampingSupplies.of(t);
    final u = widget.units;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.amber.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          const Icon(Icons.local_drink_outlined, size: 18, color: Colors.amber),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Estimate for ${s.days} day${s.days == 1 ? '' : 's'}: '
              '${s.waterTotal(u)} water and ${s.foodTotal(u)} dry food'
              "${s.dogs > 0 ? ', plus dog food' : ''}. Details below the list.",
              key: const Key('camping-start-supplies'),
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _item(PackingItem item) {
    final open = !item.isChecked;
    return Container(
      key: Key('camping-check-${item.id}'),
      margin: const EdgeInsets.only(top: 4),
      decoration: BoxDecoration(
        color: open
            ? Colors.orangeAccent.withValues(alpha: 0.14)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: open
              ? Colors.orangeAccent.withValues(alpha: 0.6)
              : Colors.white10,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: CheckboxListTile(
          dense: true,
          visualDensity: VisualDensity.compact,
          controlAffinity: ListTileControlAffinity.leading,
          value: item.isChecked,
          title: Text(
            item.name,
            style: TextStyle(
              color: open ? Colors.white : Colors.white54,
              decoration: open ? null : TextDecoration.lineThrough,
            ),
          ),
          onChanged: (v) => _update(
            (c) => c.copyWith(
              packingList: [
                for (final p in c.packingList)
                  p.id == item.id ? p.copyWith(isChecked: v ?? false) : p,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
