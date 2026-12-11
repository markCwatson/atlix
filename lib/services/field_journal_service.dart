import 'package:flutter/foundation.dart';

import '../models/field_journal_entry.dart';
import '../models/hike_track.dart';
import '../models/plant_result.dart';
import '../models/poi.dart';
import '../models/track_result.dart';
import 'plant_service.dart';
import 'poi_service.dart';
import 'track_service.dart';

/// The time span a hike covers. Both ends are inclusive.
class HikeWindow {
  final DateTime start;
  final DateTime end;

  const HikeWindow(this.start, this.end);

  /// Window for [hike]. A hike without an end time (e.g. recovered after a
  /// crash) ends at its last GPS point, else at start + active duration.
  factory HikeWindow.of(HikeTrack hike) {
    final start = hike.startTime;
    var end = hike.endTime;
    if (end == null && hike.points.isNotEmpty) {
      end = hike.points
          .map((p) => p.timestamp)
          .reduce((a, b) => a.isAfter(b) ? a : b);
    }
    end ??= start.add(Duration(seconds: hike.activeDurationSeconds));
    if (end.isBefore(start)) end = start;
    return HikeWindow(start, end);
  }

  bool contains(DateTime t) => !t.isBefore(start) && !t.isAfter(end);
}

/// Builds a hike's field journal: the waypoints and AI identifications made
/// during it, oldest first.
///
/// A record belongs to the hike when it carries the hike's id, or when its
/// timestamp falls inside the hike window. Each record appears once.
class FieldJournal {
  const FieldJournal._();

  static List<FieldJournalEntry> build({
    required HikeTrack hike,
    Iterable<Poi> waypoints = const [],
    Iterable<PlantResult> plants = const [],
    Iterable<TrackResult> tracks = const [],
  }) {
    final window = HikeWindow.of(hike);
    final seen = <String>{};
    final entries = <FieldJournalEntry>[];

    void add(FieldJournalEntry e) {
      if (seen.add('${e.kind.name}:${e.id}')) entries.add(e);
    }

    bool belongs(String? hikeId, DateTime t) =>
        hikeId == hike.id || window.contains(t);

    for (final p in waypoints) {
      if (belongs(p.hikeId, p.timestamp)) add(_fromPoi(p, hike.id));
    }
    for (final r in plants) {
      if (belongs(r.hikeId, r.timestamp)) add(_fromPlant(r, hike.id));
    }
    for (final r in tracks) {
      if (belongs(r.hikeId, r.timestamp)) add(_fromTrack(r, hike.id));
    }

    // Stable, deterministic order: time, then kind, then id.
    entries.sort((a, b) {
      final t = a.timestamp.compareTo(b.timestamp);
      if (t != 0) return t;
      final k = a.kind.index.compareTo(b.kind.index);
      if (k != 0) return k;
      return a.id.compareTo(b.id);
    });
    return entries;
  }

  static FieldJournalKind kindForTrace(TraceType type) => switch (type) {
    TraceType.footprint => FieldJournalKind.track,
    TraceType.feces => FieldJournalKind.scat,
    TraceType.animal => FieldJournalKind.animal,
  };

  static FieldJournalEntry _fromPoi(Poi p, String hikeId) {
    final note = p.note?.trim();
    final type = p.waypointType.label;
    return FieldJournalEntry(
      id: p.id,
      kind: FieldJournalKind.waypoint,
      timestamp: p.timestamp,
      title: p.displayName,
      subtitle: p.displayName == type ? null : type,
      // displayName falls back to the note; don't repeat it.
      note: (note == null || note.isEmpty || note == p.displayName)
          ? null
          : note,
      photoPath: p.photoPath,
      linkedByHikeId: p.hikeId == hikeId,
      source: p,
    );
  }

  static FieldJournalEntry _fromPlant(PlantResult r, String hikeId) {
    final top = r.topPrediction;
    final common = top?.commonName?.trim();
    final title = top == null
        ? 'Unknown plant'
        : (common != null && common.isNotEmpty
              ? common
              : PlantResult.formatSpeciesName(top.className));
    final pct = top == null ? null : '${(top.displayScore * 100).round()}%';
    return FieldJournalEntry(
      id: r.id,
      kind: FieldJournalKind.plant,
      timestamp: r.timestamp,
      title: title,
      subtitle: [r.partLabel, ?pct].join(' · '),
      photoPath: r.imagePath,
      linkedByHikeId: r.hikeId == hikeId,
      source: r,
    );
  }

  static FieldJournalEntry _fromTrack(TrackResult r, String hikeId) {
    final top = r.topDetection;
    final title = top == null
        ? 'Unidentified ${r.traceLabel.toLowerCase()}'
        : TrackResult.formatSpeciesName(top.className);
    final pct = top == null ? null : '${(top.confidence * 100).round()}%';
    return FieldJournalEntry(
      id: r.id,
      kind: kindForTrace(r.traceType),
      timestamp: r.timestamp,
      title: title,
      subtitle: pct,
      photoPath: r.imagePath,
      linkedByHikeId: r.hikeId == hikeId,
      source: r,
    );
  }
}

/// Loads saved waypoints and identifications and builds a hike's journal.
class FieldJournalService {
  final PoiService _pois;
  final PlantService _plants;
  final TrackService _tracks;

  FieldJournalService({
    PoiService? pois,
    PlantService? plants,
    TrackService? tracks,
  }) : _pois = pois ?? PoiService(),
       _plants = plants ?? PlantService(),
       _tracks = tracks ?? TrackService();

  Future<List<FieldJournalEntry>> forHike(HikeTrack hike) async {
    final results = await Future.wait([
      _safe(_pois.loadAll),
      _safe(_plants.loadResults),
      _safe(_tracks.loadResults),
    ]);
    return FieldJournal.build(
      hike: hike,
      waypoints: results[0].cast<Poi>(),
      plants: results[1].cast<PlantResult>(),
      tracks: results[2].cast<TrackResult>(),
    );
  }

  /// One unreadable store shouldn't hide the rest of the journal.
  static Future<List<Object>> _safe(
    Future<List<Object>> Function() load,
  ) async {
    try {
      return await load();
    } catch (e) {
      debugPrint('[FieldJournalService] load failed: $e');
      return const [];
    }
  }
}
