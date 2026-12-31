import 'package:equatable/equatable.dart';

/// One point on an imported GPX track or route (`<trkpt>` / `<rtept>`).
class GpxPoint extends Equatable {
  final double lat;
  final double lon;

  /// Elevation in meters (`<ele>`), or null when the file has none.
  final double? elevationMeters;

  /// Timestamp (`<time>`), or null when the file has none.
  final DateTime? time;

  const GpxPoint({
    required this.lat,
    required this.lon,
    this.elevationMeters,
    this.time,
  });

  Map<String, dynamic> toJson() => {
    'lat': lat,
    'lon': lon,
    if (elevationMeters != null) 'ele': elevationMeters,
    if (time != null) 'time': time!.toUtc().toIso8601String(),
  };

  factory GpxPoint.fromJson(Map<String, dynamic> json) => GpxPoint(
    lat: (json['lat'] as num).toDouble(),
    lon: (json['lon'] as num).toDouble(),
    elevationMeters: (json['ele'] as num?)?.toDouble(),
    time: json['time'] != null ? DateTime.parse(json['time'] as String) : null,
  );

  @override
  List<Object?> get props => [lat, lon, elevationMeters, time];
}

/// A named GPX waypoint (`<wpt>`).
class GpxWaypoint extends Equatable {
  final double lat;
  final double lon;
  final double? elevationMeters;
  final DateTime? time;
  final String? name;
  final String? description;

  const GpxWaypoint({
    required this.lat,
    required this.lon,
    this.elevationMeters,
    this.time,
    this.name,
    this.description,
  });

  Map<String, dynamic> toJson() => {
    'lat': lat,
    'lon': lon,
    if (elevationMeters != null) 'ele': elevationMeters,
    if (time != null) 'time': time!.toUtc().toIso8601String(),
    if (name != null) 'name': name,
    if (description != null) 'desc': description,
  };

  factory GpxWaypoint.fromJson(Map<String, dynamic> json) => GpxWaypoint(
    lat: (json['lat'] as num).toDouble(),
    lon: (json['lon'] as num).toDouble(),
    elevationMeters: (json['ele'] as num?)?.toDouble(),
    time: json['time'] != null ? DateTime.parse(json['time'] as String) : null,
    name: json['name'] as String?,
    description: json['desc'] as String?,
  );

  @override
  List<Object?> get props => [
    lat,
    lon,
    elevationMeters,
    time,
    name,
    description,
  ];
}

/// An imported GPX route: one or more line segments plus waypoints.
///
/// Every `<trkseg>` and every `<rte>` in the file becomes one segment, in
/// file order. Segments are kept apart so a gap between them (e.g. a paused
/// GPS recording) is not drawn or measured as if it were walked.
class GpxRoute extends Equatable {
  final String id;
  final String name;
  final String? description;
  final List<List<GpxPoint>> segments;
  final List<GpxWaypoint> waypoints;
  final DateTime importedAt;

  /// Optional waypoint/stand id this walk-in route leads to.
  final String? targetPoiId;

  /// True for pre-dawn stand walk-in routes.
  final bool isWalkIn;

  const GpxRoute({
    required this.id,
    required this.name,
    this.description,
    required this.segments,
    this.waypoints = const [],
    required this.importedAt,
    this.targetPoiId,
    this.isWalkIn = false,
  });

  /// All segment points in order (segments joined end to end).
  List<GpxPoint> get points => [for (final s in segments) ...s];

  int get pointCount => segments.fold(0, (n, s) => n + s.length);

  GpxRoute copyWith({
    String? id,
    String? name,
    DateTime? importedAt,
    List<List<GpxPoint>>? segments,
    String? targetPoiId,
    bool clearTargetPoi = false,
    bool? isWalkIn,
  }) => GpxRoute(
    id: id ?? this.id,
    name: name ?? this.name,
    description: description,
    segments: segments ?? this.segments,
    waypoints: waypoints,
    importedAt: importedAt ?? this.importedAt,
    targetPoiId: clearTargetPoi ? null : (targetPoiId ?? this.targetPoiId),
    isWalkIn: isWalkIn ?? this.isWalkIn,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (description != null) 'desc': description,
    'segments': [
      for (final s in segments) [for (final p in s) p.toJson()],
    ],
    'waypoints': [for (final w in waypoints) w.toJson()],
    'importedAt': importedAt.toIso8601String(),
    if (targetPoiId != null) 'targetPoiId': targetPoiId,
    if (isWalkIn) 'isWalkIn': true,
  };

  factory GpxRoute.fromJson(Map<String, dynamic> json) => GpxRoute(
    id: json['id'] as String,
    name: json['name'] as String,
    description: json['desc'] as String?,
    segments: [
      for (final s in json['segments'] as List)
        [
          for (final p in s as List)
            GpxPoint.fromJson((p as Map).cast<String, dynamic>()),
        ],
    ],
    waypoints: [
      for (final w in (json['waypoints'] as List? ?? const []))
        GpxWaypoint.fromJson((w as Map).cast<String, dynamic>()),
    ],
    importedAt: DateTime.parse(json['importedAt'] as String),
    targetPoiId: json['targetPoiId'] as String?,
    isWalkIn: json['isWalkIn'] == true,
  );

  // Segments are left out on purpose: comparing thousands of points on
  // every state change is wasteful, and an id's geometry never changes.
  @override
  List<Object?> get props => [
    id,
    name,
    description,
    importedAt,
    targetPoiId,
    isWalkIn,
  ];
}
