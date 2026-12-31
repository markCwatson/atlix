import 'dart:ui' show Color;

import 'package:equatable/equatable.dart';

import 'waypoint_colors.dart';
import 'poi.dart';

/// Sentinel folder id meaning "waypoints not in any folder".
const String kUnfiledFolderId = '__unfiled__';

/// A user-created folder for organising waypoints by property or hunting area.
class WaypointFolder extends Equatable {
  final String id;
  final String name;

  /// Optional folder accent colour as "#RRGGBB".
  final String? colorHex;

  final DateTime createdAt;

  WaypointFolder({
    required this.id,
    required String name,
    String? colorHex,
    required this.createdAt,
  }) : name = name.trim(),
       colorHex = WaypointColors.normalize(colorHex);

  Color get color => WaypointColors.resolve(colorHex);

  WaypointFolder copyWith({
    String? name,
    String? colorHex,
    bool clearColor = false,
  }) => WaypointFolder(
    id: id,
    name: name ?? this.name,
    colorHex: clearColor ? null : (colorHex ?? this.colorHex),
    createdAt: createdAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (colorHex != null) 'color': colorHex,
    'createdAt': createdAt.toIso8601String(),
  };

  factory WaypointFolder.fromJson(Map<String, dynamic> json) => WaypointFolder(
    id: json['id'] as String,
    name: (json['name'] as String? ?? '').trim(),
    colorHex: json['color'] as String?,
    createdAt: DateTime.parse(json['createdAt'] as String),
  );

  @override
  List<Object?> get props => [id, name, colorHex, createdAt];
}

/// Active folder and/or tag filter applied to waypoints on the map.
class WaypointMapFilter extends Equatable {
  /// Null shows all folders, [kUnfiledFolderId] shows unfiled waypoints only,
  /// and any other value shows waypoints with that [Poi.folderId].
  final String? folderId;

  /// Optional case-insensitive tag filter.
  final String? tag;

  const WaypointMapFilter({this.folderId, this.tag});

  static const none = WaypointMapFilter();

  bool get isActive => folderId != null || (tag != null && tag!.trim().isNotEmpty);

  bool matches(Poi poi) {
    if (folderId != null) {
      if (folderId == kUnfiledFolderId) {
        if (poi.folderId != null) return false;
      } else if (poi.folderId != folderId) {
        return false;
      }
    }
    final t = tag?.trim().toLowerCase();
    if (t != null && t.isNotEmpty) {
      if (!poi.tags.any((pt) => pt.toLowerCase() == t)) return false;
    }
    return true;
  }

  /// Short human-readable summary for the map filter pill.
  String label(List<WaypointFolder> folders) {
    final parts = <String>[];
    if (folderId == kUnfiledFolderId) {
      parts.add('Unfiled');
    } else if (folderId != null) {
      final f = folders.where((e) => e.id == folderId).firstOrNull;
      parts.add(f?.name ?? 'Folder');
    }
    final t = tag?.trim();
    if (t != null && t.isNotEmpty) {
      parts.add('#$t');
    }
    return parts.join(' · ');
  }

  @override
  List<Object?> get props => [folderId, tag];
}
