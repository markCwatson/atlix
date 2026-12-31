import 'dart:ui' show Color;

import 'package:equatable/equatable.dart';

import 'waypoint_colors.dart';
import 'waypoint_types.dart';

/// Legacy pin types. Kept so pins saved before the waypoint catalogue (and
/// older app versions) still read and write; new pins use [Poi.typeId].
enum PoiType {
  campsite,
  treeStand,
  trailCam,
  waterSource,
  foodPlot,
  parking,
  custom,
}

extension PoiTypeLabel on PoiType {
  String get label => switch (this) {
    PoiType.campsite => 'Campsite',
    PoiType.treeStand => 'Tree Stand',
    PoiType.trailCam => 'Trail Cam',
    PoiType.waterSource => 'Water Source',
    PoiType.foodPlot => 'Food Plot',
    PoiType.parking => 'Parking',
    PoiType.custom => 'Custom',
  };
}

/// A saved waypoint (point-of-interest pin) on the map.
class Poi extends Equatable {
  final String id;

  /// Id from [WaypointTypes]. Pins saved before the catalogue existed are
  /// migrated from their legacy [PoiType] on read.
  final String typeId;

  /// User-chosen waypoint name (null on pins saved before names existed).
  final String? name;
  final double latitude;
  final double longitude;
  final String? note;

  /// Photos attached to the waypoint, oldest first. Pins saved before
  /// multi-photo support stored a single `photoPath`; it is read as a
  /// one-photo list.
  final List<String> photoPaths;

  /// Custom icon colour as "#RRGGBB", or null for the default orange.
  final String? colorHex;

  final DateTime timestamp;

  /// Id of the hike that was recording when this pin was dropped (null for
  /// pins dropped outside a hike and for pins saved before this field).
  final String? hikeId;

  /// Optional folder id for organising waypoints by property or hunting area.
  /// Null means "Unfiled" (including all pins saved before folders existed).
  final String? folderId;

  /// Optional user tags (e.g. "rut", "north-wind", "public-land").
  final List<String> tags;

  /// Trims, drops empty entries and deduplicates [raw] case-insensitively.
  static List<String> normalizeTags(Iterable<String>? raw) {
    if (raw == null) return const [];
    final seen = <String>{};
    final out = <String>[];
    for (final entry in raw) {
      final t = entry.trim();
      if (t.isEmpty) continue;
      final key = t.toLowerCase();
      if (seen.add(key)) out.add(t);
    }
    return List.unmodifiable(out);
  }
  /// Preferred 8-point compass wind directions (wind FROM, e.g. ['NW', 'W'])
  /// for hunting stand/blind waypoints. Empty when not configured.
  final List<String> goodWinds;

  Poi({
    required this.id,
    required this.typeId,
    required this.latitude,
    required this.longitude,
    required this.timestamp,
    this.name,
    this.note,
    String? photoPath,
    List<String>? photoPaths,
    String? colorHex,
    this.hikeId,
    String? folderId,
    Iterable<String>? tags,
  }) : photoPaths = List.unmodifiable(photoPaths ?? [?photoPath]),
       colorHex = WaypointColors.normalize(colorHex),
       folderId = (folderId != null && folderId.trim().isNotEmpty)
           ? folderId.trim()
           : null,
       tags = normalizeTags(tags);
    List<String>? goodWinds,
  }) : photoPaths = List.unmodifiable(photoPaths ?? [?photoPath]),
       colorHex = WaypointColors.normalize(colorHex),
       goodWinds = List.unmodifiable(goodWinds ?? const []);

  WaypointType get waypointType => WaypointTypes.byId(typeId);

  /// First (cover) photo, or null when the pin has none.
  String? get photoPath => photoPaths.isEmpty ? null : photoPaths.first;

  /// The pin's icon colour (custom, or the default orange).
  Color get color => WaypointColors.resolve(colorHex);

  /// Label shown on the map and as the detail title.
  String get displayName {
    final n = name?.trim();
    if (n != null && n.isNotEmpty) return n;
    final nt = note?.trim();
    if (nt != null && nt.isNotEmpty) return nt;
    return waypointType.label;
  }

  Poi copyWith({
    String? name,
    String? typeId,
    double? latitude,
    double? longitude,
    String? note,
    String? photoPath,
    List<String>? photoPaths,
    String? colorHex,
    String? folderId,
    Iterable<String>? tags,
    List<String>? goodWinds,
    bool clearPhoto = false,
    bool clearNote = false,
    bool clearColor = false,
    bool clearFolder = false,
  }) => Poi(
    id: id,
    typeId: typeId ?? this.typeId,
    name: name ?? this.name,
    latitude: latitude ?? this.latitude,
    longitude: longitude ?? this.longitude,
    timestamp: timestamp,
    note: clearNote ? null : (note ?? this.note),
    photoPaths: clearPhoto
        ? const []
        : (photoPaths ??
              (photoPath != null
                  ? [photoPath, ...this.photoPaths.skip(1)]
                  : this.photoPaths)),
    colorHex: clearColor ? null : (colorHex ?? this.colorHex),
    hikeId: hikeId,
    folderId: clearFolder ? null : (folderId ?? this.folderId),
    tags: tags ?? this.tags,
    goodWinds: goodWinds ?? this.goodWinds,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    // Legacy field, still written so older builds can read stored pins.
    'type': WaypointTypes.legacyNameFor(typeId),
    'typeId': typeId,
    'name': name,
    'latitude': latitude,
    'longitude': longitude,
    'note': note,
    // Legacy single-photo field (the cover photo), still written so older
    // builds keep showing a photo.
    'photoPath': photoPath,
    'photoPaths': photoPaths,
    if (colorHex != null) 'color': colorHex,
    'timestamp': timestamp.toIso8601String(),
    if (hikeId != null) 'hikeId': hikeId,
    if (folderId != null) 'folderId': folderId,
    if (tags.isNotEmpty) 'tags': tags,
    if (goodWinds.isNotEmpty) 'goodWinds': goodWinds,
  };

  /// True for stored JSON written before waypoint types existed.
  static bool isLegacyJson(Map<String, dynamic> json) => json['typeId'] == null;

  factory Poi.fromJson(Map<String, dynamic> json) {
    final storedId = json['typeId'] as String?;
    final typeId = storedId != null
        ? (WaypointTypes.isKnown(storedId) ? storedId : WaypointTypes.defaultId)
        : WaypointTypes.idForLegacy(json['type'] as String?);
    return Poi(
      id: json['id'] as String,
      typeId: typeId,
      name: json['name'] as String?,
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      note: json['note'] as String?,
      photoPaths: _photoPathsFromJson(json),
      colorHex: json['color'] as String?,
      timestamp: DateTime.parse(json['timestamp'] as String),
      hikeId: json['hikeId'] as String?,
      folderId: json['folderId'] as String?,
      tags: _tagsFromJson(json),
    );
  }

  static List<String> _tagsFromJson(Map<String, dynamic> json) {
    final raw = json['tags'];
    if (raw is! List) return const [];
    return [for (final e in raw) if (e is String) e];
      goodWinds: _goodWindsFromJson(json),
    );
  }

  static List<String> _goodWindsFromJson(Map<String, dynamic> json) {
    final list = json['goodWinds'];
    if (list is List) {
      return [
        for (final e in list)
          if (e is String && e.trim().isNotEmpty) e.trim().toUpperCase(),
      ];
    }
    return const [];
  }

  /// `photoPaths` when present, else the legacy single `photoPath`.
  static List<String> _photoPathsFromJson(Map<String, dynamic> json) {
    final list = json['photoPaths'];
    if (list is List) {
      return [
        for (final e in list)
          if (e is String && e.trim().isNotEmpty) e,
      ];
    }
    final single = json['photoPath'];
    return single is String && single.trim().isNotEmpty ? [single] : const [];
  }

  /// This pin at a new position. Everything else (id, name, type, note,
  /// photo, hike and the drop time) is kept, so trips that list the pin by id
  /// keep pointing at it.
  Poi movedTo(double latitude, double longitude) =>
      copyWith(latitude: latitude, longitude: longitude);

  @override
  List<Object?> get props => [id];
}
