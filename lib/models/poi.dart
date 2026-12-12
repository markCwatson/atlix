import 'package:equatable/equatable.dart';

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
  final String? photoPath;
  final DateTime timestamp;

  /// Id of the hike that was recording when this pin was dropped (null for
  /// pins dropped outside a hike and for pins saved before this field).
  final String? hikeId;

  const Poi({
    required this.id,
    required this.typeId,
    required this.latitude,
    required this.longitude,
    required this.timestamp,
    this.name,
    this.note,
    this.photoPath,
    this.hikeId,
  });

  WaypointType get waypointType => WaypointTypes.byId(typeId);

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
    bool clearPhoto = false,
    bool clearNote = false,
  }) => Poi(
    id: id,
    typeId: typeId ?? this.typeId,
    name: name ?? this.name,
    latitude: latitude ?? this.latitude,
    longitude: longitude ?? this.longitude,
    timestamp: timestamp,
    note: clearNote ? null : (note ?? this.note),
    photoPath: clearPhoto ? null : (photoPath ?? this.photoPath),
    hikeId: hikeId,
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
    'photoPath': photoPath,
    'timestamp': timestamp.toIso8601String(),
    if (hikeId != null) 'hikeId': hikeId,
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
      photoPath: json['photoPath'] as String?,
      timestamp: DateTime.parse(json['timestamp'] as String),
      hikeId: json['hikeId'] as String?,
    );
  }

  /// This pin at a new position. Everything else (id, name, type, note,
  /// photo, hike and the drop time) is kept, so trips that list the pin by id
  /// keep pointing at it.
  Poi movedTo(double latitude, double longitude) =>
      copyWith(latitude: latitude, longitude: longitude);

  @override
  List<Object?> get props => [id];
}
