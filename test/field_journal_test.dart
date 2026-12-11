import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/models/detection.dart';
import 'package:atlix/models/field_journal_entry.dart';
import 'package:atlix/models/hike_track.dart';
import 'package:atlix/models/plant_result.dart';
import 'package:atlix/models/poi.dart';
import 'package:atlix/models/track_result.dart';
import 'package:atlix/services/field_journal_service.dart';

final _start = DateTime(2026, 6, 14, 8);
final _end = DateTime(2026, 6, 14, 12);

HikeTrack _hike({
  String id = 'hike-1',
  DateTime? start,
  DateTime? end,
  bool noEnd = false,
  List<HikePoint> points = const [],
  int activeSeconds = 4 * 3600,
}) => HikeTrack(
  id: id,
  name: 'Ridge loop',
  points: points,
  startTime: start ?? _start,
  endTime: noEnd ? null : (end ?? _end),
  totalDistanceMeters: 1000,
  activeDurationSeconds: activeSeconds,
  elevationGainMeters: 0,
  elevationLossMeters: 0,
);

Poi _poi(String id, DateTime t, {String? hikeId, String? name, String? note}) =>
    Poi(
      id: id,
      typeId: 'camp',
      latitude: 45,
      longitude: -63,
      timestamp: t,
      name: name,
      note: note,
      hikeId: hikeId,
    );

PlantResult _plant(String id, DateTime t, {String? hikeId}) => PlantResult(
  id: id,
  imagePath: '/photos/$id.jpg',
  plantPart: PlantPart.leaf,
  predictions: const [
    PlantPrediction(
      className: 'acer_saccharum',
      confidence: 0.87,
      commonName: 'Sugar maple',
    ),
  ],
  timestamp: t,
  imageWidth: 10,
  imageHeight: 10,
  hikeId: hikeId,
);

TrackResult _trace(String id, DateTime t, TraceType type, {String? hikeId}) =>
    TrackResult(
      id: id,
      imagePath: '/photos/$id.jpg',
      traceType: type,
      detections: const [
        Detection(
          x1: 0,
          y1: 0,
          x2: 0,
          y2: 0,
          className: 'odocoileus_virginianus',
          confidence: 0.91,
        ),
      ],
      timestamp: t,
      imageWidth: 10,
      imageHeight: 10,
      hikeId: hikeId,
    );

List<String> _ids(List<FieldJournalEntry> e) => e.map((x) => x.id).toList();

void main() {
  group('HikeWindow', () {
    test('uses start and end time', () {
      final w = HikeWindow.of(_hike());
      expect(w.start, _start);
      expect(w.end, _end);
    });

    test('missing end falls back to the last GPS point', () {
      final w = HikeWindow.of(
        _hike(
          noEnd: true,
          points: [
            HikePoint(lat: 0, lon: 0, altitudeMeters: 0, timestamp: _start),
            HikePoint(
              lat: 0,
              lon: 0,
              altitudeMeters: 0,
              timestamp: _start.add(const Duration(hours: 2)),
            ),
            HikePoint(
              lat: 0,
              lon: 0,
              altitudeMeters: 0,
              timestamp: _start.add(const Duration(hours: 1)),
            ),
          ],
        ),
      );
      expect(w.end, _start.add(const Duration(hours: 2)));
    });

    test('missing end and no points falls back to active duration', () {
      final w = HikeWindow.of(_hike(noEnd: true, activeSeconds: 90 * 60));
      expect(w.end, _start.add(const Duration(minutes: 90)));
    });

    test('end before start collapses to the start instant', () {
      final w = HikeWindow.of(
        _hike(end: _start.subtract(const Duration(hours: 1))),
      );
      expect(w.end, _start);
      expect(w.contains(_start), isTrue);
    });
  });

  group('FieldJournal.build', () {
    test('empty when nothing was logged', () {
      expect(FieldJournal.build(hike: _hike()), isEmpty);
    });

    test('includes records inside the window, excludes before and after', () {
      final entries = FieldJournal.build(
        hike: _hike(),
        waypoints: [
          _poi('before', _start.subtract(const Duration(seconds: 1))),
          _poi('inside', _start.add(const Duration(hours: 1))),
          _poi('after', _end.add(const Duration(seconds: 1))),
        ],
      );
      expect(_ids(entries), ['inside']);
    });

    test('window boundaries are inclusive', () {
      final entries = FieldJournal.build(
        hike: _hike(),
        waypoints: [_poi('at-end', _end)],
        plants: [_plant('at-start', _start)],
      );
      expect(_ids(entries), ['at-start', 'at-end']);
    });

    test('explicit hikeId matches even outside the window', () {
      final entries = FieldJournal.build(
        hike: _hike(),
        waypoints: [
          _poi('linked', _end.add(const Duration(days: 1)), hikeId: 'hike-1'),
          _poi('other-hike', _end.add(const Duration(days: 1)), hikeId: 'x'),
        ],
        tracks: [
          _trace(
            'linked-track',
            _start.subtract(const Duration(hours: 3)),
            TraceType.footprint,
            hikeId: 'hike-1',
          ),
        ],
      );
      expect(_ids(entries), ['linked-track', 'linked']);
      expect(entries.every((e) => e.linkedByHikeId), isTrue);
    });

    test('record matching by both hikeId and time appears once', () {
      final t = _start.add(const Duration(minutes: 30));
      final p = _poi('both', t, hikeId: 'hike-1');
      final entries = FieldJournal.build(
        hike: _hike(),
        waypoints: [p, p], // duplicated record too
        plants: [_plant('both-plant', t, hikeId: 'hike-1')],
      );
      expect(_ids(entries), ['both', 'both-plant']);
      expect(entries.first.linkedByHikeId, isTrue);
    });

    test('mixes waypoints, plants, animals, tracks and scat oldest first', () {
      DateTime at(int m) => _start.add(Duration(minutes: m));
      final entries = FieldJournal.build(
        hike: _hike(),
        waypoints: [_poi('wp', at(50), name: 'Camp')],
        plants: [_plant('plant', at(10))],
        tracks: [
          _trace('scat', at(40), TraceType.feces),
          _trace('animal', at(20), TraceType.animal),
          _trace('track', at(30), TraceType.footprint),
        ],
      );
      expect(_ids(entries), ['plant', 'animal', 'track', 'scat', 'wp']);
      expect(entries.map((e) => e.kind).toList(), [
        FieldJournalKind.plant,
        FieldJournalKind.animal,
        FieldJournalKind.track,
        FieldJournalKind.scat,
        FieldJournalKind.waypoint,
      ]);
    });

    test('ties break by kind then id, regardless of input order', () {
      final t = _start.add(const Duration(minutes: 5));
      final a = FieldJournal.build(
        hike: _hike(),
        waypoints: [_poi('w2', t), _poi('w1', t)],
        plants: [_plant('p1', t)],
        tracks: [_trace('s1', t, TraceType.feces)],
      );
      final b = FieldJournal.build(
        hike: _hike(),
        tracks: [_trace('s1', t, TraceType.feces)],
        plants: [_plant('p1', t)],
        waypoints: [_poi('w1', t), _poi('w2', t)],
      );
      expect(_ids(a), ['w1', 'w2', 'p1', 's1']);
      expect(_ids(b), _ids(a));
    });

    test('entries carry display details', () {
      final t = _start.add(const Duration(minutes: 5));
      final entries = FieldJournal.build(
        hike: _hike(),
        waypoints: [_poi('w', t, name: 'Spring', note: 'Cold water')],
        plants: [_plant('p', t)],
        tracks: [_trace('a', t, TraceType.animal)],
      );
      final wp = entries.firstWhere((e) => e.id == 'w');
      expect(wp.title, 'Spring');
      expect(wp.subtitle, 'Camp');
      expect(wp.note, 'Cold water');
      final plant = entries.firstWhere((e) => e.id == 'p');
      expect(plant.title, 'Sugar maple');
      expect(plant.subtitle, 'Leaf · 87%');
      expect(plant.photoPath, '/photos/p.jpg');
      final animal = entries.firstWhere((e) => e.id == 'a');
      expect(animal.title, 'Odocoileus Virginianus');
      expect(animal.subtitle, '91%');
      expect(animal.linkedByHikeId, isFalse);
    });
  });

  group('hikeId on stored records', () {
    test('legacy JSON without hikeId still reads', () {
      final poi = Poi.fromJson({
        'id': '1',
        'typeId': 'campsite',
        'latitude': 1,
        'longitude': 2,
        'timestamp': _start.toIso8601String(),
      });
      expect(poi.hikeId, isNull);
      final plantJson = _plant('p', _start).toJson()..remove('hikeId');
      expect(PlantResult.fromJson(plantJson).hikeId, isNull);
      final trackJson = _trace('t', _start, TraceType.feces).toJson();
      expect(trackJson.containsKey('hikeId'), isFalse);
      expect(TrackResult.fromJson(trackJson).hikeId, isNull);
    });

    test('hikeId round-trips and survives copies', () {
      final poi = _poi('1', _start, hikeId: 'h');
      expect(Poi.fromJson(poi.toJson()).hikeId, 'h');
      expect(poi.copyWith(name: 'n').hikeId, 'h');
      final plant = _plant('p', _start, hikeId: 'h');
      expect(PlantResult.fromJson(plant.toJson()).hikeId, 'h');
      expect(plant.withImagePath('x').hikeId, 'h');
      final trace = _trace('t', _start, TraceType.footprint, hikeId: 'h');
      expect(TrackResult.fromJson(trace.toJson()).hikeId, 'h');
      expect(trace.withImagePath('x').hikeId, 'h');
    });
  });
}
