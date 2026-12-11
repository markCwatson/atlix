import 'dart:io';

import 'package:flutter/material.dart';

import '../models/field_journal_entry.dart';
import '../models/hike_track.dart';
import '../models/plant_result.dart';
import '../models/track_result.dart';
import '../screens/plant_result_screen.dart';
import '../screens/track_result_screen.dart';
import '../services/field_journal_service.dart';

typedef FieldJournalLoader =
    Future<List<FieldJournalEntry>> Function(HikeTrack hike);

/// Waypoints and AI identifications made during a hike, oldest first.
class HikeJournalTimeline extends StatefulWidget {
  final HikeTrack track;

  /// Defaults to [FieldJournalService.forHike]; injectable for tests.
  final FieldJournalLoader? loader;

  const HikeJournalTimeline({super.key, required this.track, this.loader});

  @override
  State<HikeJournalTimeline> createState() => _HikeJournalTimelineState();
}

class _HikeJournalTimelineState extends State<HikeJournalTimeline> {
  late Future<List<FieldJournalEntry>> _entries;

  @override
  void initState() {
    super.initState();
    final load = widget.loader ?? FieldJournalService().forHike;
    _entries = load(widget.track);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<FieldJournalEntry>>(
      future: _entries,
      builder: (context, snap) {
        final entries = snap.data;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  'Field Journal',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                if (entries != null && entries.isNotEmpty)
                  Text(
                    '${entries.length}',
                    style: const TextStyle(color: Colors.white54),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (entries == null)
              const Padding(
                padding: EdgeInsets.all(8),
                child: Center(
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.teal,
                    ),
                  ),
                ),
              )
            else if (entries.isEmpty)
              const Text(
                'No waypoints or identifications during this hike.',
                style: TextStyle(color: Colors.white38, fontSize: 13),
              )
            else
              for (var i = 0; i < entries.length; i++)
                _JournalRow(
                  entry: entries[i],
                  showDate: _spansDays(entries),
                  isLast: i == entries.length - 1,
                ),
          ],
        );
      },
    );
  }

  static bool _spansDays(List<FieldJournalEntry> entries) {
    final first = entries.first.timestamp;
    return entries.any(
      (e) =>
          e.timestamp.day != first.day ||
          e.timestamp.month != first.month ||
          e.timestamp.year != first.year,
    );
  }
}

/// Icon and colour for each kind of entry.
({IconData icon, Color color}) journalKindStyle(FieldJournalKind kind) =>
    switch (kind) {
      FieldJournalKind.waypoint => (icon: Icons.place, color: Colors.orange),
      FieldJournalKind.plant => (icon: Icons.eco, color: Colors.lightGreen),
      FieldJournalKind.animal => (icon: Icons.pets, color: Colors.amber),
      FieldJournalKind.track => (
        icon: Icons.fingerprint,
        color: Colors.lightBlueAccent,
      ),
      FieldJournalKind.scat => (icon: Icons.grain, color: Colors.brown),
    };

/// "8:05 AM", or "6/14 8:05 AM" when [withDate].
String formatJournalTime(DateTime t, {bool withDate = false}) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final m = t.minute.toString().padLeft(2, '0');
  final ampm = t.hour >= 12 ? 'PM' : 'AM';
  final time = '$h:$m $ampm';
  return withDate ? '${t.month}/${t.day} $time' : time;
}

class _JournalRow extends StatelessWidget {
  final FieldJournalEntry entry;
  final bool showDate;
  final bool isLast;

  const _JournalRow({
    required this.entry,
    required this.showDate,
    required this.isLast,
  });

  @override
  Widget build(BuildContext context) {
    final style = journalKindStyle(entry.kind);
    final canOpen = entry.source is PlantResult || entry.source is TrackResult;
    final details = [
      entry.kind.label,
      if (entry.subtitle != null && entry.subtitle!.isNotEmpty) entry.subtitle!,
    ].join(' · ');

    return InkWell(
      onTap: canOpen ? () => _open(context) : null,
      borderRadius: BorderRadius.circular(8),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: showDate ? 76 : 58,
              child: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  formatJournalTime(entry.timestamp, withDate: showDate),
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ),
            ),
            // Rail: badge with a connecting line to the next entry.
            SizedBox(
              width: 32,
              child: Column(
                children: [
                  const SizedBox(height: 6),
                  CircleAvatar(
                    radius: 13,
                    backgroundColor: style.color.withAlpha(45),
                    child: Icon(style.icon, size: 15, color: style.color),
                  ),
                  if (!isLast)
                    Expanded(
                      child: Container(width: 1.5, color: Colors.white12),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      details,
                      style: TextStyle(color: style.color, fontSize: 12),
                    ),
                    if (entry.note != null)
                      Text(
                        entry.note!,
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 12,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
            ),
            if (entry.photoPath != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: _Thumb(path: entry.photoPath!),
              ),
            if (canOpen)
              const Icon(Icons.chevron_right, color: Colors.white24, size: 18),
          ],
        ),
      ),
    );
  }

  void _open(BuildContext context) {
    final source = entry.source;
    final Widget screen = source is PlantResult
        ? PlantResultScreen(result: source, viewOnly: true)
        : TrackResultScreen(result: source as TrackResult, viewOnly: true);
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
  }
}

class _Thumb extends StatelessWidget {
  final String path;
  const _Thumb({required this.path});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        width: 40,
        height: 40,
        child: Image.file(
          File(path),
          fit: BoxFit.cover,
          cacheWidth: 120,
          errorBuilder: (_, _, _) => Container(color: Colors.grey[800]),
        ),
      ),
    );
  }
}
