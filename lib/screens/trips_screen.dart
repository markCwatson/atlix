import 'package:flutter/material.dart';

import '../models/trip.dart';
import '../services/trip_service.dart';
import '../widgets/share_selection.dart';
import 'trip_detail_screen.dart';

/// List of trips with dates, linked counts and packing progress.
class TripsScreen extends StatefulWidget {
  final TripService? service;
  final TripLinkSources? sources;

  const TripsScreen({super.key, this.service, this.sources});

  @override
  State<TripsScreen> createState() => _TripsScreenState();
}

class _TripsScreenState extends State<TripsScreen> with ShareSelectionState {
  @override
  String get shareDomain => 'trips';

  late final TripService _service = widget.service ?? TripService();
  List<Trip>? _trips;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final trips = await _service.loadAll();
    if (mounted) setState(() => _trips = trips);
  }

  Future<void> _create() async {
    final draft = await showTripEditor(context);
    if (draft == null) return;
    final trip = await _service.create(
      name: draft.name,
      startDate: draft.startDate,
      endDate: draft.endDate,
      notes: draft.notes,
      template: draft.template,
    );
    await _load();
    if (mounted) await _open(trip);
  }

  Future<void> _open(Trip trip) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TripDetailScreen(
          tripId: trip.id,
          service: _service,
          sources: widget.sources,
        ),
      ),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final trips = _trips;
    return Scaffold(
      backgroundColor: Colors.grey[900],
      appBar: selection.active
          ? ShareSelectionAppBar(
              controller: selection,
              all: [for (final t in trips ?? const <Trip>[]) t.id],
            )
          : AppBar(
              title: const Text('Trips'),
              backgroundColor: Colors.grey[850],
              foregroundColor: Colors.white,
              actions: [
                if (trips != null && trips.isNotEmpty)
                  ShareSelectButton(selection),
              ],
            ),
      floatingActionButton: selection.active
          ? null
          : FloatingActionButton.extended(
              backgroundColor: Colors.teal,
              foregroundColor: Colors.white,
              onPressed: _create,
              icon: const Icon(Icons.add),
              label: const Text('New Trip'),
            ),
      body: trips == null
          ? const Center(
              child: CircularProgressIndicator(color: Colors.orangeAccent),
            )
          : trips.isEmpty
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.backpack_outlined,
                    color: Colors.white24,
                    size: 64,
                  ),
                  SizedBox(height: 12),
                  Text(
                    'No trips yet',
                    style: TextStyle(color: Colors.white54, fontSize: 16),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Plan a trip and pack with a checklist',
                    style: TextStyle(color: Colors.white38, fontSize: 13),
                  ),
                ],
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
              itemCount: trips.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (_, i) => ShareSelectable(
                controller: selection,
                id: trips[i].id,
                child: _TripCard(trip: trips[i], onTap: () => _open(trips[i])),
              ),
            ),
    );
  }
}

class _TripCard extends StatelessWidget {
  final Trip trip;
  final VoidCallback onTap;

  const _TripCard({required this.trip, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final counts = [
      _plural(trip.hikeIds.length, 'hike'),
      _plural(trip.waypointIds.length, 'waypoint'),
      _plural(trip.offlineRegionNames.length, 'map'),
    ].join(' · ');
    final items = trip.packingList.length;

    return Material(
      color: Colors.grey[850],
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                trip.name,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Text(
                formatTripDates(trip),
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
              const SizedBox(height: 6),
              Text(
                counts,
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
              if (items > 0) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: trip.packingProgress,
                          minHeight: 6,
                          color: Colors.teal,
                          backgroundColor: Colors.white12,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '${trip.packedCount}/$items packed',
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static String _plural(int n, String word) => '$n $word${n == 1 ? '' : 's'}';
}

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String formatTripDate(DateTime d) =>
    '${_months[d.month - 1]} ${d.day}, ${d.year}';

/// "Jun 14, 2026" or "Jun 14, 2026 – Jun 16, 2026".
String formatTripDates(Trip trip) {
  final start = formatTripDate(trip.startDate);
  final end = trip.endDate;
  if (end == null || DateUtils.isSameDay(end, trip.startDate)) return start;
  return '$start – ${formatTripDate(end)}';
}

/// Values from the trip editor sheet.
class TripDraft {
  final String name;
  final DateTime startDate;
  final DateTime? endDate;
  final String notes;
  final PackingTemplate? template;

  const TripDraft({
    required this.name,
    required this.startDate,
    this.endDate,
    this.notes = '',
    this.template,
  });
}

/// Create (no [initial]) or edit a trip's name, dates and notes. Creating
/// also offers a starter packing list.
Future<TripDraft?> showTripEditor(BuildContext context, {Trip? initial}) {
  return showModalBottomSheet<TripDraft>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.grey[900],
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _TripEditorSheet(initial: initial),
  );
}

class _TripEditorSheet extends StatefulWidget {
  final Trip? initial;
  const _TripEditorSheet({this.initial});

  @override
  State<_TripEditorSheet> createState() => _TripEditorSheetState();
}

class _TripEditorSheetState extends State<_TripEditorSheet> {
  late final _name = TextEditingController(text: widget.initial?.name ?? '');
  late final _notes = TextEditingController(text: widget.initial?.notes ?? '');
  late DateTime _start =
      widget.initial?.startDate ?? DateUtils.dateOnly(DateTime.now());
  late DateTime? _end = widget.initial?.endDate;
  PackingTemplate? _template;

  bool get _isNew => widget.initial == null;

  @override
  void dispose() {
    _name.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickDate({required bool start}) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: start ? _start : (_end ?? _start),
      firstDate: start ? DateTime(2000) : _start,
      lastDate: DateTime(2100),
    );
    if (picked == null) return;
    setState(() {
      if (start) {
        _start = picked;
        if (_end != null && _end!.isBefore(picked)) _end = picked;
      } else {
        _end = picked;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    const label = TextStyle(color: Colors.white54);
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _isNew ? 'New Trip' : 'Edit Trip',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('trip-name'),
                controller: _name,
                autofocus: _isNew,
                textCapitalization: TextCapitalization.sentences,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: 'Name',
                  labelStyle: label,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _DateField(
                      label: 'Start',
                      value: formatTripDate(_start),
                      onTap: () => _pickDate(start: true),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _DateField(
                      label: 'End (optional)',
                      value: _end == null ? '—' : formatTripDate(_end!),
                      onTap: () => _pickDate(start: false),
                      onClear: _end == null
                          ? null
                          : () => setState(() => _end = null),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _notes,
                minLines: 1,
                maxLines: 4,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: 'Notes',
                  labelStyle: label,
                ),
              ),
              if (_isNew) ...[
                const SizedBox(height: 16),
                const Text('Packing list', style: label),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    ChoiceChip(
                      label: const Text('Empty'),
                      selected: _template == null,
                      onSelected: (_) => setState(() => _template = null),
                    ),
                    for (final t in PackingTemplates.all)
                      ChoiceChip(
                        label: Text(t.name),
                        selected: _template?.id == t.id,
                        onSelected: (_) => setState(() => _template = t),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.teal,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => Navigator.pop(
                    context,
                    TripDraft(
                      name: _name.text,
                      startDate: _start,
                      endDate: _end,
                      notes: _notes.text,
                      template: _template,
                    ),
                  ),
                  child: Text(_isNew ? 'Create Trip' : 'Save'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DateField extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback onTap;
  final VoidCallback? onClear;

  const _DateField({
    required this.label,
    required this.value,
    required this.onTap,
    this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(color: Colors.white54),
          suffixIcon: onClear == null
              ? null
              : IconButton(
                  icon: const Icon(Icons.close, size: 16),
                  color: Colors.white38,
                  onPressed: onClear,
                ),
        ),
        child: Text(value, style: const TextStyle(color: Colors.white)),
      ),
    );
  }
}
