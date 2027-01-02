import 'dart:async';

import 'package:flutter/material.dart';

import '../map_menu_layers.dart';

import '../../models/camping_trip.dart';
import '../../services/camping/camping_storage_service.dart';
import '../../services/camping/camping_trip_lifecycle.dart';
import '../../services/units.dart';

/// Rebuilds with the current time, every second in a trip's first minute and
/// every 20 seconds after.
class CampingTicker extends StatefulWidget {
  final CampingTrip trip;
  final DateTime Function() clock;
  final Widget Function(BuildContext context, CampingTripProgress progress)
  builder;

  const CampingTicker({
    super.key,
    required this.trip,
    required this.clock,
    required this.builder,
  });

  @override
  State<CampingTicker> createState() => _CampingTickerState();
}

class _CampingTickerState extends State<CampingTicker> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    final p = CampingTripProgress.of(widget.trip, widget.clock());
    if (p == null || !widget.trip.isActive) return;
    final wait = p.elapsed.inSeconds < 60
        ? const Duration(seconds: 1)
        : const Duration(seconds: 20);
    _timer = Timer(wait, () {
      if (!mounted) return;
      setState(() {});
      _schedule();
    });
  }

  @override
  void didUpdateWidget(CampingTicker old) {
    super.didUpdateWidget(old);
    if (old.trip.status != widget.trip.status ||
        old.trip.startedAt != widget.trip.startedAt) {
      _schedule();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = CampingTripProgress.of(widget.trip, widget.clock());
    if (p == null) return const SizedBox.shrink();
    return widget.builder(context, p);
  }
}

/// Compact chip on the main map for the trip underway.
class ActiveCampingTripChip extends StatelessWidget {
  final CampingTrip trip;
  final double bottom;
  final VoidCallback onOpen;
  final DateTime Function() clock;

  const ActiveCampingTripChip({
    super.key,
    required this.trip,
    required this.bottom,
    required this.onOpen,
    this.clock = DateTime.now,
  });

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 68,
      right: 68,
      bottom: bottom,
      child: MapMenuCard(stackOrder: MapCardOrder.detail, child: Center(heightFactor: 1,
        child: Material(
          key: const ValueKey('active-camping-chip'),
          color: Colors.black87,
          elevation: 4,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Colors.greenAccent),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.cabin, color: Colors.greenAccent, size: 18),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          trip.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 11,
                          ),
                        ),
                        CampingTicker(
                          trip: trip,
                          clock: clock,
                          builder: (_, p) => FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              p.label,
                              key: const ValueKey('active-camping-chip-label'),
                              maxLines: 1,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      )),
    );
  }
}

/// Main-map chip for the active camping trip. Loads it from [storage] and
/// follows every save or delete. [child] is placed in a [Stack].
class ActiveCampingTripLayer extends StatefulWidget {
  final CampingStorageService storage;
  final double bottom;
  final ValueChanged<CampingTrip> onOpen;
  final bool hidden;
  final DateTime Function() clock;

  const ActiveCampingTripLayer({
    super.key,
    required this.storage,
    required this.bottom,
    required this.onOpen,
    this.hidden = false,
    this.clock = DateTime.now,
  });

  @override
  State<ActiveCampingTripLayer> createState() => _ActiveCampingTripLayerState();
}

class _ActiveCampingTripLayerState extends State<ActiveCampingTripLayer> {
  CampingTrip? _trip;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    widget.storage.tripsRevision.addListener(_load);
    _load();
  }

  Future<void> _load() async {
    final seq = ++_seq;
    CampingTrip? trip;
    try {
      trip = await widget.storage.activeTrip();
    } catch (_) {}
    if (!mounted || seq != _seq || trip == _trip) return;
    setState(() => _trip = trip);
  }

  @override
  void dispose() {
    widget.storage.tripsRevision.removeListener(_load);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final trip = _trip;
    if (trip == null || widget.hidden) return const SizedBox.shrink();
    return ActiveCampingTripChip(
      trip: trip,
      bottom: widget.bottom,
      clock: widget.clock,
      onOpen: () => widget.onOpen(trip),
    );
  }
}

/// Food and water estimates for a trip.
class CampingSuppliesCard extends StatelessWidget {
  final CampingTrip trip;
  final Units units;
  final bool flat;

  const CampingSuppliesCard({
    super.key,
    required this.trip,
    this.units = Units.imperial,
    this.flat = false,
  });

  @override
  Widget build(BuildContext context) {
    final s = CampingSupplies.of(trip);
    const muted = TextStyle(color: Colors.white60, fontSize: 12);

    Widget row(
      IconData icon,
      Color color,
      String title,
      String key,
      List<String> lines,
    ) {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    key: Key(key),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  for (final l in lines) Text(l, style: muted),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final dog = s.dogFood;
    final body = Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Supplies · Food & water estimate',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 2),
          Text(s.basis, key: const Key('camping-supplies-basis'), style: muted),
          row(
            Icons.water_drop_outlined,
            Colors.lightBlueAccent,
            'Water: ${s.waterTotal(units)}',
            'camping-water',
            [s.waterDaily(units), s.waterRule],
          ),
          row(
            Icons.restaurant_outlined,
            Colors.orangeAccent,
            'Food: ${s.foodTotal(units)}',
            'camping-food',
            [s.foodDaily(units), s.foodRule(units)],
          ),
          if (dog != null)
            row(Icons.pets, Colors.amber, 'Dog food', 'camping-dog-food', [
              dog,
            ]),
          const SizedBox(height: 10),
          const Text(
            'Rough estimate. Heat and hard hiking can raise water needs. '
            'Treating water from natural sources means carrying less.',
            style: muted,
          ),
        ],
      ),
    );
    if (flat) {
      return Container(
        key: const Key('camping-supplies'),
        decoration: BoxDecoration(
          color: Colors.white10,
          borderRadius: BorderRadius.circular(12),
        ),
        child: body,
      );
    }
    return Card(key: const Key('camping-supplies'), child: body);
  }
}

/// The numbers of a finished trip.
class CampingSummaryGrid extends StatelessWidget {
  final CampingTripSummary summary;
  final Units units;

  const CampingSummaryGrid({
    super.key,
    required this.summary,
    this.units = Units.imperial,
  });

  @override
  Widget build(BuildContext context) {
    final s = summary;
    final gain = s.elevationGainMeters;
    final stats = <(String, String, String)>[
      (
        'duration',
        'Duration',
        CampingTripProgress.formatDuration(s.progress.elapsed),
      ),
      ('nights', 'Nights', '${s.progress.nights}'),
      (
        'distance',
        'Distance hiked',
        units.distance(s.distanceMeters, precise: true),
      ),
      if (gain != null) ('elevation', 'Elevation gain', units.elevation(gain)),
      ('hikes', 'Hikes recorded', '${s.hikes.length}'),
      ('photos', 'Photos', '${s.photoCount}'),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (id, label, value) in stats)
              Container(
                width: 130,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white10,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 11,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      value,
                      key: Key('camping-summary-$id'),
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          s.hikes.isEmpty
              ? 'No hikes were recorded during this trip.'
              : 'Distance and elevation come from hikes recorded during the trip.',
          style: const TextStyle(color: Colors.white54, fontSize: 11),
        ),
      ],
    );
  }
}
