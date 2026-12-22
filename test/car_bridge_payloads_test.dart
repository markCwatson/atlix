import 'dart:convert';

import 'package:atlix/blocs/hike_track_cubit.dart';
import 'package:atlix/models/camp_target.dart';
import 'package:atlix/models/poi.dart';
import 'package:atlix/services/car/car_bridge.dart';
import 'package:atlix/services/car/car_config.dart';
import 'package:atlix/services/car/car_directions.dart';
import 'package:atlix/services/car/car_payloads.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _roundTrip(Map<String, dynamic> j) =>
    jsonDecode(jsonEncode(j)) as Map<String, dynamic>;

const _directions = '''
{"code":"Ok","routes":[{"distance":1520.5,"duration":140.2,
 "geometry":{"type":"LineString","coordinates":[[-63.60,44.60],[-63.59,44.61],[-63.58,44.615]]},
 "legs":[{"steps":[
  {"distance":800,"duration":70,"name":"Main St","maneuver":{"type":"depart","instruction":"Drive north on Main St","location":[-63.60,44.60]}},
  {"distance":700,"duration":65,"name":"Forest Rd","maneuver":{"type":"turn","modifier":"slight right","instruction":"Turn slight right onto Forest Rd","location":[-63.59,44.61]}},
  {"distance":0,"duration":0,"name":"","maneuver":{"type":"arrive","instruction":"You have arrived","location":[-63.58,44.615]}}
 ]}]}]}
''';

void main() {
  test('car switch is off by default', () {
    expect(CarConfig.enabled, isFalse);
    expect(CarConfig.channel, 'dev.markcwatson.atlix/car');
  });

  test('waypoint payload keeps only car-safe fields and round-trips', () {
    final poi = Poi(
      id: 'p1',
      typeId: 'parking',
      name: 'Truck',
      latitude: 44.6,
      longitude: -63.6,
      timestamp: DateTime(2026, 12, 1),
      note: 'secret note',
      photoPath: '/x/photo.jpg',
      colorHex: '#00FF00',
    );
    final json = _roundTrip(CarWaypoint.fromPoi(poi).toJson());
    expect(json.keys.toSet(), {'id', 'name', 'type', 'typeId', 'lat', 'lon', 'color'});
    expect(json['typeId'], 'parking');
    expect(json['name'], 'Truck');
    expect(json['color'], '#00FF00');
    final back = CarWaypoint.fromJson(json)!;
    expect(back.lat, 44.6);
    expect(back.lon, -63.6);
    expect(CarWaypoint.fromJson({'id': 'x'}), isNull);
  });

  test('waypoint without a colour gets the default orange', () {
    final poi = Poi(
      id: 'p2',
      typeId: 'parking',
      latitude: 1,
      longitude: 2,
      timestamp: DateTime(2026),
    );
    expect(CarWaypoint.fromPoi(poi).colorHex, '#EF6C00');
  });

  test('camp payload', () {
    const t = CampTarget(
      kind: CampTargetKind.camp,
      latitude: 45,
      longitude: -64,
      name: 'Base',
      poiId: 'p9',
    );
    expect(_roundTrip(carCampJson(t)), {
      'kind': 'camp',
      'label': 'Camp · Base',
      'lat': 45.0,
      'lon': -64.0,
      'poiId': 'p9',
    });
    const truck = CampTarget(
      kind: CampTargetKind.truck,
      latitude: 1,
      longitude: 2,
    );
    expect(carCampJson(truck).containsKey('poiId'), isFalse);
  });

  test('recording payload maps every hike state', () {
    const rec = HikeTrackRecording(
      points: [],
      distanceMeters: 1234,
      activeDurationSeconds: 600,
      elevGainMeters: 0,
      elevLossMeters: 0,
    );
    final r = _roundTrip(carRecordingFor(rec, canStart: true).toJson());
    expect(r['status'], 'recording');
    expect(r['canStart'], false);
    expect(r['distanceMeters'], 1234);
    expect(r['durationSeconds'], 600);
    expect(
      carRecordingFor(const HikeTrackIdle(), canStart: true).toJson(),
      containsPair('canStart', true),
    );
    final back = CarRecording.fromJson(r);
    expect(back.status, CarRecordingStatus.recording);
    expect(CarRecording.fromJson({}).status, CarRecordingStatus.idle);
  });

  test('downsample keeps first and last and caps length', () {
    final pts = List.generate(1000, (i) => i);
    final d = downsample(pts, 400);
    expect(d.length, 400);
    expect(d.first, 0);
    expect(d.last, 999);
    expect(downsample([1, 2, 3], 400), [1, 2, 3]);
  });

  test('snapshot json has version and all sections', () {
    final snap = CarSnapshot(
      waypoints: const [
        CarWaypoint(
          id: 'a',
          name: 'A',
          typeLabel: 'Stand',
          lat: 1,
          lon: 2,
          colorHex: '#FF9800',
        ),
      ],
      recording: const CarRecording(),
      metric: false,
      generatedAt: DateTime.utc(2026, 12, 13),
      routes: const [
        CarRouteLine('r', 'Route', [(1, 2), (3, 4)]),
      ],
      activeTripName: 'Moose trip',
    );
    final j = _roundTrip(snap.toJson());
    expect(j['version'], kCarSnapshotVersion);
    expect(j.containsKey('mapboxToken'), isFalse);
    expect(j['metric'], false);
    expect((j['waypoints'] as List).length, 1);
    expect(j['camp'], isNull);
    expect((j['routes'] as List).first['points'], [
      [1.0, 2.0],
      [3.0, 4.0],
    ]);
    expect(j['activeTrip'], 'Moose trip');
    expect(j['generatedAt'], '2026-12-13T00:00:00.000Z');
  });

  group('directions → maneuvers', () {
    test('parses steps, symbols and the off-road leg', () {
      final r = parseCarDirections(
        _directions,
        targetId: 'camp',
        targetLat: 44.62,
        targetLon: -63.58,
        now: DateTime.utc(2026),
      )!;
      expect(r.distanceMeters, 1520.5);
      expect(r.geometry.first, (44.60, -63.60));
      expect(r.maneuvers.map((m) => m.symbol), [
        'straight',
        'slight_right',
        'arrive',
      ]);
      expect(r.maneuvers[1].road, 'Forest Rd');
      expect(r.maneuvers[1].instruction, 'Turn slight right onto Forest Rd');
      expect(r.endLat, 44.615);
      // ~556 m north of the road end.
      expect(r.offRoadMeters, closeTo(556, 5));
      expect(r.offRoadMeters > kOffRoadThresholdMeters, isTrue);
      final j = _roundTrip(r.toJson());
      expect((j['maneuvers'] as List).length, 3);
      expect(j['targetId'], 'camp');
    });

    test('no route, bad code or bad json gives null', () {
      const args = (id: 'x', lat: 0.0, lon: 0.0);
      expect(
        parseCarDirections(
          '{"code":"NoRoute","routes":[]}',
          targetId: args.id,
          targetLat: args.lat,
          targetLon: args.lon,
        ),
        isNull,
      );
      expect(
        parseCarDirections(
          'not json',
          targetId: args.id,
          targetLat: 0,
          targetLon: 0,
        ),
        isNull,
      );
      expect(
        parseCarDirections(
          '{"code":"Ok","routes":[]}',
          targetId: args.id,
          targetLat: 0,
          targetLon: 0,
        ),
        isNull,
      );
    });

    test('remaining distance/ETA counts the step after the next maneuver', () {
      final r = parseCarDirections(
        _directions,
        targetId: 'camp',
        targetLat: 44.62,
        targetLon: -63.58,
      )!;
      // At the start: maneuver 1 (the turn) is ahead, 800 m away, on step 0.
      final atStart = carRemaining(
        r.maneuvers,
        1,
        toStepMeters: 800,
        offRoadMeters: 0,
      );
      expect(atStart.meters, 1500);
      expect(atStart.seconds, closeTo(70 + 65 + 0, 1e-9));
      // Halfway to the turn: half of step 0's time left, plus step 1.
      final half = carRemaining(
        r.maneuvers,
        1,
        toStepMeters: 400,
        offRoadMeters: 140,
      );
      expect(half.meters, 400 + 700 + 140);
      expect(half.seconds, closeTo(35 + 65 + 100, 1e-9));
      // On the last road step (arrive ahead).
      final last = carRemaining(
        r.maneuvers,
        2,
        toStepMeters: 350,
        offRoadMeters: 0,
      );
      expect(last.meters, 350);
      expect(last.seconds, closeTo(65 * 0.5, 1e-9));
      // stepIndex 0 (depart ahead): no approach step.
      final first = carRemaining(
        r.maneuvers,
        0,
        toStepMeters: 10,
        offRoadMeters: 0,
      );
      expect(first.meters, 10 + 1500);
      expect(first.seconds, closeTo(135, 1e-9));
    });

    test('symbol mapping', () {
      expect(carManeuverSymbol('turn', 'left'), 'left');
      expect(carManeuverSymbol('turn', 'sharp left'), 'sharp_left');
      expect(carManeuverSymbol('turn', 'uturn'), 'uturn');
      expect(carManeuverSymbol('roundabout', 'right'), 'roundabout');
      expect(carManeuverSymbol('arrive', ''), 'arrive');
      expect(carManeuverSymbol('continue', ''), 'straight');
    });

    test('directions url uses driving profile and lon,lat order', () {
      final u = carDirectionsUri(
        fromLat: 44.6,
        fromLon: -63.6,
        toLat: 44.7,
        toLon: -63.5,
        token: 'pk.t',
      );
      expect(
        u.path,
        '/directions/v5/mapbox/driving-traffic/-63.6,44.6;-63.5,44.7',
      );
      expect(u.queryParameters['steps'], 'true');
      expect(u.queryParameters['geometries'], 'geojson');
    });
  });

  test('geo helpers', () {
    expect(haversineMeters(0, 0, 0, 1), closeTo(111195, 10));
    expect(bearingDegrees(0, 0, 1, 0), closeTo(0, 0.01));
    expect(bearingDegrees(0, 0, 0, 1), closeTo(90, 0.01));
    expect(compassLabel(0), 'N');
    expect(compassLabel(44), 'NE');
    expect(compassLabel(359), 'N');
    final line = [(0.0, 0.0), (0.0, 0.01)];
    expect(distanceToPolylineMeters(0.0005, 0.005, line), closeTo(55.6, 1));
    expect(distanceToPolylineMeters(0, 0, const []), double.infinity);
  });
}
