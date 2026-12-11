import 'package:equatable/equatable.dart';

/// What a field journal entry records. The order is the tie-break order
/// when two entries share the exact same timestamp.
enum FieldJournalKind { waypoint, plant, animal, track, scat }

extension FieldJournalKindLabel on FieldJournalKind {
  String get label => switch (this) {
    FieldJournalKind.waypoint => 'Waypoint',
    FieldJournalKind.plant => 'Plant',
    FieldJournalKind.animal => 'Animal',
    FieldJournalKind.track => 'Track',
    FieldJournalKind.scat => 'Scat',
  };
}

/// One row of a hike's field journal: a waypoint or an AI identification
/// that happened during the hike.
class FieldJournalEntry extends Equatable {
  /// Id of the underlying record (waypoint, plant or track result).
  final String id;
  final FieldJournalKind kind;
  final DateTime timestamp;

  /// Waypoint name or identified species.
  final String title;

  /// Short detail line, e.g. the waypoint type or "Leaf · 87%".
  final String? subtitle;
  final String? note;
  final String? photoPath;

  /// True when the record carries the hike's id (it was made while the hike
  /// was recording), not just a timestamp inside the hike window.
  final bool linkedByHikeId;

  /// The original [Poi], [PlantResult] or [TrackResult], for tap-through.
  final Object source;

  const FieldJournalEntry({
    required this.id,
    required this.kind,
    required this.timestamp,
    required this.title,
    required this.source,
    this.subtitle,
    this.note,
    this.photoPath,
    this.linkedByHikeId = false,
  });

  @override
  List<Object?> get props => [kind, id];
}
