import 'package:equatable/equatable.dart';

/// A named collection of hunting stands (for example, one hunting area with
/// several stands) that can be turned on together on the map.
class StandGroup extends Equatable {
  final String id;
  final String name;
  final List<String> standPoiIds;
  final DateTime createdAt;
  final DateTime updatedAt;

  StandGroup({
    required this.id,
    required this.name,
    List<String> standPoiIds = const [],
    required this.createdAt,
    required this.updatedAt,
  }) : standPoiIds = List.unmodifiable(standPoiIds.toSet().toList());

  StandGroup copyWith({
    String? name,
    List<String>? standPoiIds,
    DateTime? updatedAt,
  }) => StandGroup(
    id: id,
    name: name ?? this.name,
    standPoiIds: standPoiIds ?? this.standPoiIds,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'standPoiIds': standPoiIds,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  factory StandGroup.fromJson(Map<String, dynamic> json) {
    final created = DateTime.parse(json['createdAt'] as String);
    final updatedRaw = json['updatedAt'] as String?;
    return StandGroup(
      id: json['id'] as String,
      name: (json['name'] as String).trim(),
      standPoiIds: [
        for (final id in (json['standPoiIds'] as List? ?? const []))
          if (id is String && id.isNotEmpty) id,
      ],
      createdAt: created,
      updatedAt: updatedRaw != null ? DateTime.parse(updatedRaw) : created,
    );
  }

  @override
  List<Object?> get props => [id, name, standPoiIds, createdAt, updatedAt];
}
