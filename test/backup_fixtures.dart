// Valid stored-JSON records for backup tests (they decode through the
// app's models, as the import validation requires).
import 'dart:convert';

import 'package:atlix/models/rifle_profile.dart';
import 'package:atlix/models/shotgun_setup.dart';

Map<String, dynamic> waypointFolderJson(
  String id, {
  String name = 'North 40',
  String color = '#2E7D32',
}) => {
  'id': id,
  'name': name,
  'color': color,
  'createdAt': '2026-10-01T09:00:00.000',
};

Map<String, dynamic> poiJson(
  String id, {
  String name = 'Pin',
  List<String> photos = const [],
  String timestamp = '2026-10-01T10:00:00.000',
  String? note,
}) => {
  'id': id,
  'type': 'other',
  'typeId': 'tree_stand',
  'name': name,
  'latitude': 45.1,
  'longitude': -63.2,
  'note': note,
  'photoPath': photos.isEmpty ? null : photos.first,
  'photoPaths': photos,
  'timestamp': timestamp,
};

Map<String, dynamic> trackJson(String id, String image) => {
  'id': id,
  'imagePath': image,
  'traceType': 'feces',
  'detections': [
    {
      'x1': 0.0,
      'y1': 0.0,
      'x2': 10.0,
      'y2': 10.0,
      'className': 'white_tailed_deer',
      'confidence': 0.91,
    },
    {
      'x1': 0.0,
      'y1': 0.0,
      'x2': 10.0,
      'y2': 10.0,
      'className': 'moose',
      'confidence': 0.05,
    },
  ],
  'timestamp': '2026-10-02T08:30:00.000',
  'imageWidth': 1024,
  'imageHeight': 768,
  'latitude': 45.0,
  'longitude': -63.0,
  'hikeId': 'hike-1',
};

Map<String, dynamic> plantJson(String id, String image) => {
  'id': id,
  'imagePath': image,
  'plantPart': 'leaf',
  'predictions': [
    {'className': 'Vaccinium angustifolium', 'confidence': 0.87},
  ],
  'timestamp': '2026-08-15T14:00:00.000',
  'imageWidth': 800,
  'imageHeight': 600,
};

Map<String, dynamic> tripJson(String id, {String name = 'Rut week'}) => {
  'id': id,
  'name': name,
  'startDate': '2026-11-01T00:00:00.000',
  'endDate': null,
  'notes': '',
  'hikeIds': ['hike-1'],
  'waypointIds': ['wp-1'],
  'routeIds': <String>[],
  'offlineRegionNames': <String>[],
  'packingList': [
    {'id': 'it-1', 'name': 'Rangefinder', 'category': null, 'isChecked': true},
  ],
};

Map<String, dynamic> hikeJson(String id) => {
  'id': id,
  'name': 'Morning loop',
  'points': [
    {
      'lat': 45.0,
      'lon': -63.0,
      'altitudeMeters': 30.0,
      'timestamp': '2026-10-01T06:00:00.000',
    },
    {
      'lat': 45.01,
      'lon': -63.01,
      'altitudeMeters': 35.0,
      'timestamp': '2026-10-01T06:10:00.000',
    },
  ],
  'startTime': '2026-10-01T06:00:00.000',
  'endTime': '2026-10-01T07:00:00.000',
  'totalDistanceMeters': 1500.0,
  'activeDurationSeconds': 3600,
  'elevationGainMeters': 5.0,
  'elevationLossMeters': 0.0,
};

Map<String, dynamic> lineJson(String id) => {
  'id': id,
  'type': 'rifle',
  'profileId': 'rf-1',
  'shooterLat': 45.0,
  'shooterLon': -63.0,
  'targetLat': 45.001,
  'targetLon': -63.001,
  'createdAt': '2026-10-03T00:00:00.000',
};

Map<String, dynamic> weatherJson(String id) => {
  'id': id,
  'label': 'Ridge',
  'latitude': 45.0,
  'longitude': -63.0,
  'windSpeedMph': 12.5,
  'windDirectionDeg': 270.0,
  'targetTime': '2026-10-04T06:00:00.000',
  'fetchedAt': '2026-10-03T20:00:00.000',
};

Map<String, dynamic> rifleJson(String id, {String name = '.308 Win'}) =>
    RifleProfile.default308().toJson()
      ..['id'] = id
      ..['name'] = name;

Map<String, dynamic> shotgunJson(String id) =>
    ShotgunSetup.default12gaMod().toJson()..['id'] = id;

Map<String, dynamic> gpxRouteJson(String id) => {
  'id': id,
  'name': 'Loop',
  'segments': [
    [
      {'lat': 45.0, 'lon': -63.0},
      {'lat': 45.1, 'lon': -63.1},
    ],
  ],
  'importedAt': '2026-07-01T00:00:00.000',
};

String calJson() => jsonEncode({
  'schemaVersion': 2,
  'setupId': 'sg-1',
  'sigmaMultiplier': 1.1,
  'sampleCount': 1,
  'aggregateConfidence': 0.6,
});

String sessionsJson() => jsonEncode([
  {
    'distanceYards': 30,
    'detectedPelletCount': 1,
    'measuredR50Inches': 4.0,
    'measuredR75Inches': 6.0,
    'pelletsIn10Circle': 1,
    'pelletsIn20Circle': 1,
    'poiOffsetXInches': 0.0,
    'poiOffsetYInches': 0.0,
    'clippingLikelihood': 0.0,
    'sessionConfidence': 0.5,
    'timestamp': '2026-09-10T00:00:00.000',
    'pelletCoordinates': [
      [1.0, 2.0],
    ],
  },
]);

Map<String, dynamic> myCampJson(
  String id, {
  String name = 'Spruce Ridge Camp',
  String? photoPath,
  String? notes = 'Flat tent pad by the brook',
}) => {
  'id': id,
  'name': name,
  'lat': 44.82,
  'lon': -63.55,
  'source': 'user',
  'type': 'userCamp',
  'fee': 'free',
  'access': 'hikeIn',
  'amenities': ['water', 'firePit'],
  'notes': ?notes,
  'photoPath': ?photoPath,
  'createdAt': '2026-11-12T18:30:00.000',
};

Map<String, dynamic> campingTripJson(
  String id, {
  String name = 'Keji 3-Night Loop',
}) => {
  'id': id,
  'name': name,
  'startDate': '2026-10-10T00:00:00.000',
  'notes': 'Bring bear hang rope',
  'nights': [
    {
      'id': 'night-1',
      'nightNumber': 1,
      'campName': 'Spruce Ridge Camp',
      'lat': 44.82,
      'lon': -63.55,
      'campsiteId': 'camp-1',
      'sourceLabel': 'My Camp',
      'notes': 'Arrive before dusk',
    },
  ],
  'packingList': [
    {'id': 'pack-1', 'name': 'Tarp', 'category': 'Shelter', 'isChecked': true},
  ],
  'createdAt': '2026-10-01T12:00:00.000',
  'updatedAt': '2026-10-05T14:00:00.000',
};

Map<String, dynamic> starFinderPrefsJson() => {
  'detail': 'lots',
  'customMagnitudeLimit': 4.8,
  'layers': {
    'stars': true,
    'constellationLines': true,
    'constellationNames': true,
    'constellationBoundaries': true,
    'planets': true,
    'sunMoon': true,
    'satellites': false,
    'labels': true,
    'grid': true,
    'belowHorizon': false,
  },
  'cameraOn': false,
  'nightMode': true,
};
