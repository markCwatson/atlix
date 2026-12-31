import 'dart:convert';

import 'package:equatable/equatable.dart';

/// A geographic vertex in a saved hunting-spot measurement.
class SpotPoint extends Equatable {
  final double lat;
  final double lon;
  final double? elevationMeters;

  const SpotPoint({required this.lat, required this.lon, this.elevationMeters});

  Map<String, dynamic> toJson() => {
    'lat': lat,
    'lon': lon,
    if (elevationMeters != null) 'ele': elevationMeters,
  };

  factory SpotPoint.fromJson(Map<String, dynamic> json) => SpotPoint(
    lat: (json['lat'] as num).toDouble(),
    lon: (json['lon'] as num).toDouble(),
    elevationMeters: (json['ele'] as num?)?.toDouble(),
  );

  @override
  List<Object?> get props => [lat, lon, elevationMeters];
}

/// A distance measurement (2+ map points) saved to a [HuntingSpot].
class SpotMeasurement extends Equatable {
  final String id;
  final String? label;
  final List<SpotPoint> points;
  final double totalMeters;
  final double? bearingDeg;
  final DateTime createdAt;

  SpotMeasurement({
    required this.id,
    this.label,
    required List<SpotPoint> points,
    required this.totalMeters,
    this.bearingDeg,
    required this.createdAt,
  }) : points = List.unmodifiable(points);

  String get displayLabel {
    final l = label?.trim();
    return (l != null && l.isNotEmpty) ? l : 'Measurement';
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    if (label != null && label!.trim().isNotEmpty) 'label': label!.trim(),
    'points': [for (final p in points) p.toJson()],
    'totalMeters': totalMeters,
    if (bearingDeg != null) 'bearingDeg': bearingDeg,
    'createdAt': createdAt.toUtc().toIso8601String(),
  };

  factory SpotMeasurement.fromJson(Map<String, dynamic> json) =>
      SpotMeasurement(
        id: json['id'] as String,
        label: json['label'] as String?,
        points: [
          for (final p in (json['points'] as List? ?? const []))
            SpotPoint.fromJson((p as Map).cast<String, dynamic>()),
        ],
        totalMeters: (json['totalMeters'] as num).toDouble(),
        bearingDeg: (json['bearingDeg'] as num?)?.toDouble(),
        createdAt: DateTime.parse(json['createdAt'] as String),
      );

  @override
  List<Object?> get props => [
    id,
    label,
    points,
    totalMeters,
    bearingDeg,
    createdAt,
  ];
}

/// A ballistics calculation saved to a [HuntingSpot] (from either the
/// standalone Ballistic Calculator or a map shot line).
class SpotBallisticSolution extends Equatable {
  final String id;
  final String? label;
  final String? rifleName;

  /// Optional local weapon profile id; stripped when sharing via .atlix.
  final String? profileId;
  final double rangeYards;
  final double shotAngleDeg;
  final double dropInches;
  final double dropMoa;
  final int dropClicks;
  final double windDriftInches;
  final double windDriftMoa;
  final int windDriftClicks;
  final double? headwindMph;
  final double? crosswindMph;
  final double? velocityAtTargetFps;
  final double? energyAtTargetFtLbs;
  final double? timeOfFlightSec;
  final double? shooterLat;
  final double? shooterLon;
  final double? targetLat;
  final double? targetLon;
  final DateTime createdAt;

  const SpotBallisticSolution({
    required this.id,
    this.label,
    this.rifleName,
    this.profileId,
    required this.rangeYards,
    required this.shotAngleDeg,
    required this.dropInches,
    required this.dropMoa,
    required this.dropClicks,
    required this.windDriftInches,
    required this.windDriftMoa,
    required this.windDriftClicks,
    this.headwindMph,
    this.crosswindMph,
    this.velocityAtTargetFps,
    this.energyAtTargetFtLbs,
    this.timeOfFlightSec,
    this.shooterLat,
    this.shooterLon,
    this.targetLat,
    this.targetLon,
    required this.createdAt,
  });

  bool get hasMapCoordinates =>
      shooterLat != null &&
      shooterLon != null &&
      targetLat != null &&
      targetLon != null;

  String get displayLabel {
    final l = label?.trim();
    if (l != null && l.isNotEmpty) return l;
    final rifle = rifleName?.trim();
    final rangeStr = '${rangeYards.round()} yd';
    if (rifle != null && rifle.isNotEmpty) return '$rifle @ $rangeStr';
    return 'Shot @ $rangeStr';
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    if (label != null && label!.trim().isNotEmpty) 'label': label!.trim(),
    if (rifleName != null && rifleName!.trim().isNotEmpty)
      'rifleName': rifleName!.trim(),
    if (profileId != null && profileId!.isNotEmpty) 'profileId': profileId,
    'rangeYards': rangeYards,
    'shotAngleDeg': shotAngleDeg,
    'dropInches': dropInches,
    'dropMoa': dropMoa,
    'dropClicks': dropClicks,
    'windDriftInches': windDriftInches,
    'windDriftMoa': windDriftMoa,
    'windDriftClicks': windDriftClicks,
    if (headwindMph != null) 'headwindMph': headwindMph,
    if (crosswindMph != null) 'crosswindMph': crosswindMph,
    if (velocityAtTargetFps != null) 'velocityAtTargetFps': velocityAtTargetFps,
    if (energyAtTargetFtLbs != null) 'energyAtTargetFtLbs': energyAtTargetFtLbs,
    if (timeOfFlightSec != null) 'timeOfFlightSec': timeOfFlightSec,
    if (shooterLat != null) 'shooterLat': shooterLat,
    if (shooterLon != null) 'shooterLon': shooterLon,
    if (targetLat != null) 'targetLat': targetLat,
    if (targetLon != null) 'targetLon': targetLon,
    'createdAt': createdAt.toUtc().toIso8601String(),
  };

  factory SpotBallisticSolution.fromJson(Map<String, dynamic> json) =>
      SpotBallisticSolution(
        id: json['id'] as String,
        label: json['label'] as String?,
        rifleName: json['rifleName'] as String?,
        profileId: json['profileId'] as String?,
        rangeYards: (json['rangeYards'] as num).toDouble(),
        shotAngleDeg: (json['shotAngleDeg'] as num).toDouble(),
        dropInches: (json['dropInches'] as num).toDouble(),
        dropMoa: (json['dropMoa'] as num).toDouble(),
        dropClicks: (json['dropClicks'] as num).toInt(),
        windDriftInches: (json['windDriftInches'] as num).toDouble(),
        windDriftMoa: (json['windDriftMoa'] as num).toDouble(),
        windDriftClicks: (json['windDriftClicks'] as num).toInt(),
        headwindMph: (json['headwindMph'] as num?)?.toDouble(),
        crosswindMph: (json['crosswindMph'] as num?)?.toDouble(),
        velocityAtTargetFps: (json['velocityAtTargetFps'] as num?)?.toDouble(),
        energyAtTargetFtLbs: (json['energyAtTargetFtLbs'] as num?)?.toDouble(),
        timeOfFlightSec: (json['timeOfFlightSec'] as num?)?.toDouble(),
        shooterLat: (json['shooterLat'] as num?)?.toDouble(),
        shooterLon: (json['shooterLon'] as num?)?.toDouble(),
        targetLat: (json['targetLat'] as num?)?.toDouble(),
        targetLon: (json['targetLon'] as num?)?.toDouble(),
        createdAt: DateTime.parse(json['createdAt'] as String),
      );

  @override
  List<Object?> get props => [
    id,
    label,
    rifleName,
    profileId,
    rangeYards,
    shotAngleDeg,
    dropInches,
    dropMoa,
    dropClicks,
    windDriftInches,
    windDriftMoa,
    windDriftClicks,
    headwindMph,
    crosswindMph,
    velocityAtTargetFps,
    energyAtTargetFtLbs,
    timeOfFlightSec,
    shooterLat,
    shooterLon,
    targetLat,
    targetLon,
    createdAt,
  ];
}

/// Per-spot layer visibility toggles shown on the hunting spot map card.
class HuntingSpotVisibility extends Equatable {
  final bool showScentCone;
  final bool showGoodWindTicks;
  final bool showWalkInRoute;
  final bool showParking;
  final bool showLinkedPois;
  final bool showMeasurements;
  final bool showBallistics;

  const HuntingSpotVisibility({
    this.showScentCone = true,
    this.showGoodWindTicks = true,
    this.showWalkInRoute = true,
    this.showParking = true,
    this.showLinkedPois = true,
    this.showMeasurements = true,
    this.showBallistics = true,
  });

  static const HuntingSpotVisibility allOn = HuntingSpotVisibility();

  static const HuntingSpotVisibility allOff = HuntingSpotVisibility(
    showScentCone: false,
    showGoodWindTicks: false,
    showWalkInRoute: false,
    showParking: false,
    showLinkedPois: false,
    showMeasurements: false,
    showBallistics: false,
  );

  bool get allVisible =>
      showScentCone &&
      showGoodWindTicks &&
      showWalkInRoute &&
      showParking &&
      showLinkedPois &&
      showMeasurements &&
      showBallistics;

  bool get anyVisible =>
      showScentCone ||
      showGoodWindTicks ||
      showWalkInRoute ||
      showParking ||
      showLinkedPois ||
      showMeasurements ||
      showBallistics;

  HuntingSpotVisibility copyWith({
    bool? showScentCone,
    bool? showGoodWindTicks,
    bool? showWalkInRoute,
    bool? showParking,
    bool? showLinkedPois,
    bool? showMeasurements,
    bool? showBallistics,
  }) => HuntingSpotVisibility(
    showScentCone: showScentCone ?? this.showScentCone,
    showGoodWindTicks: showGoodWindTicks ?? this.showGoodWindTicks,
    showWalkInRoute: showWalkInRoute ?? this.showWalkInRoute,
    showParking: showParking ?? this.showParking,
    showLinkedPois: showLinkedPois ?? this.showLinkedPois,
    showMeasurements: showMeasurements ?? this.showMeasurements,
    showBallistics: showBallistics ?? this.showBallistics,
  );

  Map<String, dynamic> toJson() => {
    'showScentCone': showScentCone,
    'showGoodWindTicks': showGoodWindTicks,
    'showWalkInRoute': showWalkInRoute,
    'showParking': showParking,
    'showLinkedPois': showLinkedPois,
    'showMeasurements': showMeasurements,
    'showBallistics': showBallistics,
  };

  factory HuntingSpotVisibility.fromJson(Map<String, dynamic>? json) {
    if (json == null) return allOn;
    return HuntingSpotVisibility(
      showScentCone: json['showScentCone'] as bool? ?? true,
      showGoodWindTicks: json['showGoodWindTicks'] as bool? ?? true,
      showWalkInRoute: json['showWalkInRoute'] as bool? ?? true,
      showParking: json['showParking'] as bool? ?? true,
      showLinkedPois: json['showLinkedPois'] as bool? ?? true,
      showMeasurements: json['showMeasurements'] as bool? ?? true,
      showBallistics: json['showBallistics'] as bool? ?? true,
    );
  }

  @override
  List<Object?> get props => [
    showScentCone,
    showGoodWindTicks,
    showWalkInRoute,
    showParking,
    showLinkedPois,
    showMeasurements,
    showBallistics,
  ];
}

/// First-class hunting spot aggregating a stand/blind POI with its parking
/// spot, walk-in route, linked POIs (tracks, scrapes, cameras, etc.), saved
/// distance measurements, ballistics solutions, and per-spot visibility flags.
///
/// Good wind directions remain on the stand [Poi.goodWinds] for full backward
/// compatibility with existing wind cones, Best Stands Now, and backups.
class HuntingSpot extends Equatable {
  final String id;

  /// Required reference to the hunt-from stand/blind [Poi].
  final String standPoiId;

  /// Optional custom spot name (falls back to the stand POI's displayName).
  final String? name;

  /// Optional reference to a parking [Poi].
  final String? parkingPoiId;

  /// Optional reference to a walk-in [GpxRoute].
  final String? walkInRouteId;

  /// Deduplicated list of associated [Poi] ids (tracks, scrapes, cams, etc.),
  /// never including [standPoiId].
  final List<String> linkedPoiIds;

  /// Saved distance measurements attached to this spot.
  final List<SpotMeasurement> measurements;

  /// Saved ballistics solutions attached to this spot.
  final List<SpotBallisticSolution> ballisticSolutions;

  /// Per-spot layer visibility flags.
  final HuntingSpotVisibility visibility;

  /// The user removed the walk-in route; automatic migration must not attach
  /// another one until the user picks a route again.
  final bool walkInRouteDetached;

  final DateTime createdAt;
  final DateTime updatedAt;

  /// Deterministic id used when migrating an existing stand POI.
  static String migratedIdFor(String standPoiId) => 'spot_$standPoiId';

  static List<String> _normalizeLinkedIds(
    Iterable<String>? raw,
    String standPoiId,
  ) {
    if (raw == null) return const [];
    final seen = <String>{standPoiId};
    final out = <String>[];
    for (final id in raw) {
      final trimmed = id.trim();
      if (trimmed.isEmpty) continue;
      if (seen.add(trimmed)) out.add(trimmed);
    }
    return List.unmodifiable(out);
  }

  HuntingSpot({
    required this.id,
    required this.standPoiId,
    this.name,
    String? parkingPoiId,
    String? walkInRouteId,
    Iterable<String>? linkedPoiIds,
    List<SpotMeasurement> measurements = const [],
    List<SpotBallisticSolution> ballisticSolutions = const [],
    this.visibility = HuntingSpotVisibility.allOn,
    this.walkInRouteDetached = false,
    required this.createdAt,
    required this.updatedAt,
  }) : parkingPoiId = (parkingPoiId != null && parkingPoiId.trim().isNotEmpty)
           ? parkingPoiId.trim()
           : null,
       walkInRouteId =
           (walkInRouteId != null && walkInRouteId.trim().isNotEmpty)
           ? walkInRouteId.trim()
           : null,
       linkedPoiIds = _normalizeLinkedIds(linkedPoiIds, standPoiId),
       measurements = List.unmodifiable(measurements),
       ballisticSolutions = List.unmodifiable(ballisticSolutions);

  HuntingSpot copyWith({
    String? id,
    String? standPoiId,
    String? name,
    bool clearName = false,
    String? parkingPoiId,
    bool clearParkingPoiId = false,
    String? walkInRouteId,
    bool clearWalkInRouteId = false,
    Iterable<String>? linkedPoiIds,
    List<SpotMeasurement>? measurements,
    List<SpotBallisticSolution>? ballisticSolutions,
    HuntingSpotVisibility? visibility,
    bool? walkInRouteDetached,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => HuntingSpot(
    id: id ?? this.id,
    standPoiId: standPoiId ?? this.standPoiId,
    name: clearName ? null : (name ?? this.name),
    parkingPoiId: clearParkingPoiId
        ? null
        : (parkingPoiId ?? this.parkingPoiId),
    walkInRouteId: clearWalkInRouteId
        ? null
        : (walkInRouteId ?? this.walkInRouteId),
    linkedPoiIds: linkedPoiIds ?? this.linkedPoiIds,
    measurements: measurements ?? this.measurements,
    ballisticSolutions: ballisticSolutions ?? this.ballisticSolutions,
    visibility: visibility ?? this.visibility,
    walkInRouteDetached:
        walkInRouteDetached ??
        (walkInRouteId != null ? false : this.walkInRouteDetached),
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  /// Combines another spot for the same stand into this one without dropping
  /// either spot's data. Local choices win when both set the same single value.
  HuntingSpot mergedWith(HuntingSpot incoming, {DateTime? now}) {
    if (incoming.standPoiId != standPoiId) {
      throw ArgumentError('Cannot merge hunting spots for different stands.');
    }

    String content(Map<String, dynamic> json) {
      final copy = {...json}
        ..remove('id')
        ..remove('profileId');
      return jsonEncode(copy);
    }

    List<Map<String, dynamic>> union(
      List<Map<String, dynamic>> local,
      List<Map<String, dynamic>> other,
    ) {
      final result = [
        for (final x in local) {...x},
      ];
      for (final x in other) {
        final duplicate = result.any((y) {
          if (content(y) != content(x)) return false;
          final yp = y['profileId'], xp = x['profileId'];
          return yp == xp || yp == null || xp == null;
        });
        if (duplicate) continue;
        final copy = {...x};
        final stem = copy['id'] as String;
        var id = stem;
        var n = 1;
        while (result.any((y) => y['id'] == id)) {
          id = '${stem}_$n';
          n++;
        }
        copy['id'] = id;
        result.add(copy);
      }
      return result;
    }

    final links = <String>{...linkedPoiIds, ...incoming.linkedPoiIds};
    final parking = parkingPoiId ?? incoming.parkingPoiId;
    if (incoming.parkingPoiId != null && incoming.parkingPoiId != parking) {
      // Keep a different incoming parking pin associated with the spot.
      links.add(incoming.parkingPoiId!);
    }

    var route = walkInRouteId;
    if (route == null &&
        !walkInRouteDetached &&
        incoming.walkInRouteId != null) {
      route = incoming.walkInRouteId;
    }

    final mergedMeasurements = union(
      [for (final m in measurements) m.toJson()],
      [for (final m in incoming.measurements) m.toJson()],
    );
    final mergedBallistics = union(
      [for (final m in ballisticSolutions) m.toJson()],
      [for (final m in incoming.ballisticSolutions) m.toJson()],
    );

    final merged = copyWith(
      name: (name != null && name!.trim().isNotEmpty) ? name : incoming.name,
      parkingPoiId: parking,
      walkInRouteId: route,
      linkedPoiIds: links,
      measurements: [
        for (final m in mergedMeasurements) SpotMeasurement.fromJson(m),
      ],
      ballisticSolutions: [
        for (final m in mergedBallistics) SpotBallisticSolution.fromJson(m),
      ],
    );
    if (jsonEncode(merged.toJson()) == jsonEncode(toJson())) return this;
    return merged.copyWith(updatedAt: now ?? DateTime.now());
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'standPoiId': standPoiId,
    if (name != null && name!.trim().isNotEmpty) 'name': name!.trim(),
    if (parkingPoiId != null) 'parkingPoiId': parkingPoiId,
    if (walkInRouteId != null) 'walkInRouteId': walkInRouteId,
    if (linkedPoiIds.isNotEmpty) 'linkedPoiIds': linkedPoiIds,
    if (measurements.isNotEmpty)
      'measurements': [for (final m in measurements) m.toJson()],
    if (ballisticSolutions.isNotEmpty)
      'ballisticSolutions': [for (final s in ballisticSolutions) s.toJson()],
    'visibility': visibility.toJson(),
    if (walkInRouteDetached) 'walkInRouteDetached': true,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  factory HuntingSpot.fromJson(Map<String, dynamic> json) => HuntingSpot(
    id: json['id'] as String,
    standPoiId: json['standPoiId'] as String,
    name: json['name'] as String?,
    parkingPoiId: json['parkingPoiId'] as String?,
    walkInRouteId: json['walkInRouteId'] as String?,
    linkedPoiIds: (json['linkedPoiIds'] as List?)?.whereType<String>(),
    measurements: [
      for (final m in (json['measurements'] as List? ?? const []))
        SpotMeasurement.fromJson((m as Map).cast<String, dynamic>()),
    ],
    ballisticSolutions: [
      for (final s in (json['ballisticSolutions'] as List? ?? const []))
        SpotBallisticSolution.fromJson((s as Map).cast<String, dynamic>()),
    ],
    visibility: HuntingSpotVisibility.fromJson(
      (json['visibility'] as Map?)?.cast<String, dynamic>(),
    ),
    walkInRouteDetached: json['walkInRouteDetached'] as bool? ?? false,
    createdAt: DateTime.parse(json['createdAt'] as String),
    updatedAt: DateTime.parse(json['updatedAt'] as String),
  );

  @override
  List<Object?> get props => [
    id,
    standPoiId,
    name,
    parkingPoiId,
    walkInRouteId,
    linkedPoiIds,
    measurements,
    ballisticSolutions,
    visibility,
    walkInRouteDetached,
    createdAt,
    updatedAt,
  ];
}
