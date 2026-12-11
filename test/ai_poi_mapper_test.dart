import 'package:atlix/models/detection.dart';
import 'package:atlix/models/plant_result.dart';
import 'package:atlix/models/poi.dart';
import 'package:atlix/models/track_result.dart';
import 'package:atlix/models/waypoint_types.dart';
import 'package:atlix/services/ai_poi_mapper.dart';
import 'package:atlix/services/ai_waypoint_service.dart';
import 'package:atlix/services/poi_service.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime(2026, 12, 11, 8, 30);
const _gps = AiPinLocation(44.65, -63.57, isMapCenter: false);
const _center = AiPinLocation(45.0, -64.0, isMapCenter: true);

PlantResult plant(
  List<PlantPrediction> preds, {
  double? lat = 44.65,
  double? lon = -63.57,
}) => PlantResult(
  id: 'p1',
  imagePath: '/tmp/p.jpg',
  plantPart: PlantPart.leaf,
  predictions: preds,
  timestamp: _now,
  imageWidth: 10,
  imageHeight: 10,
  latitude: lat,
  longitude: lon,
);

TrackResult track(
  TraceType type,
  List<String> names, {
  double? lat = 44.65,
  double? lon = -63.57,
}) => TrackResult(
  id: 't1',
  imagePath: '/tmp/t.jpg',
  traceType: type,
  detections: [
    for (final n in names)
      Detection(x1: 0, y1: 0, x2: 0, y2: 0, className: n, confidence: 0.82),
  ],
  timestamp: _now,
  imageWidth: 10,
  imageHeight: 10,
  latitude: lat,
  longitude: lon,
);

class _FakePoiService extends PoiService {
  final List<Poi> saved = [];
  bool fail = false;

  @override
  Future<void> save(Poi poi) async {
    if (fail) throw Exception('disk full');
    saved.add(poi);
  }
}

void main() {
  group('resolveLocation', () {
    test('prefers the sighting GPS fix', () {
      final loc = AiPoiMapper.resolveLocation(
        sightingLat: 1,
        sightingLon: 2,
        mapCenterLat: 3,
        mapCenterLon: 4,
      )!;
      expect((loc.latitude, loc.longitude, loc.isMapCenter), (1, 2, false));
    });

    test('falls back to the map center without GPS', () {
      final loc = AiPoiMapper.resolveLocation(
        sightingLat: 1,
        mapCenterLat: 3,
        mapCenterLon: 4,
      )!;
      expect((loc.latitude, loc.longitude, loc.isMapCenter), (3, 4, true));
    });

    test('null when neither is known', () {
      expect(AiPoiMapper.resolveLocation(), isNull);
    });
  });

  group('fromPlant', () {
    test('uses the common name, confidence and part in the note', () {
      final poi = AiPoiMapper.fromPlant(
        plant([
          const PlantPrediction(
            className: 'acer_saccharum',
            confidence: 0.6,
            commonName: 'Sugar Maple',
            adjustedScore: 0.874,
          ),
        ]),
        location: _gps,
        id: '42',
        now: _now,
      )!;
      expect(poi.id, '42');
      expect(poi.name, 'Sugar Maple');
      expect(poi.typeId, 'food_plot');
      expect((poi.latitude, poi.longitude), (44.65, -63.57));
      expect(poi.timestamp, _now);
      expect(poi.note, contains('AI ID: Plant (Leaf) · 87% confidence'));
      expect(poi.note, contains('Scientific name: Acer Saccharum'));
      expect(poi.note, isNot(contains('map center')));
      expect(poi.note, contains('AI identification can be wrong'));
    });

    test('falls back to the scientific name without a common name', () {
      final poi = AiPoiMapper.fromPlant(
        plant([
          const PlantPrediction(className: 'quercus_alba', confidence: 0.5),
        ]),
        location: _center,
        id: '1',
        now: _now,
      )!;
      expect(poi.name, 'Quercus Alba');
      expect(poi.note, isNot(contains('Scientific name')));
      expect(poi.note, contains('Location: map center'));
      expect((poi.latitude, poi.longitude), (45.0, -64.0));
    });

    test('hazardous plant gets the hazard icon and a caution line', () {
      final poi = AiPoiMapper.fromPlant(
        plant([
          const PlantPrediction(
            className: 'Toxicodendron radicans',
            confidence: 0.9,
            commonName: 'Poison Ivy',
          ),
        ]),
        location: _gps,
        id: '1',
        now: _now,
      )!;
      expect(poi.typeId, 'hazard');
      expect(poi.note, contains('Caution: Poison Ivy'));
    });

    test('hazard among lower candidates is flagged as possible', () {
      final poi = AiPoiMapper.fromPlant(
        plant([
          const PlantPrediction(
            className: 'angelica_atropurpurea',
            confidence: 0.3,
          ),
          const PlantPrediction(className: 'conium_maculatum', confidence: 0.2),
        ]),
        location: _gps,
        id: '1',
        now: _now,
      )!;
      expect(poi.typeId, 'hazard');
      expect(poi.note, contains('possible Poison Hemlock'));
    });

    test('nothing identified gives null', () {
      expect(
        AiPoiMapper.fromPlant(plant([]), location: _gps, id: '1', now: _now),
        isNull,
      );
      expect(AiPoiMapper.canPinPlant(plant([])), isFalse);
    });
  });

  group('fromTrack', () {
    test('footprint → Track icon, splits common/scientific names', () {
      final poi = AiPoiMapper.fromTrack(
        track(TraceType.footprint, [
          'White-tailed Deer (Odocoileus virginianus)',
        ]),
        location: _gps,
        id: '7',
        now: _now,
      )!;
      expect(poi.typeId, 'track');
      expect(poi.name, 'White-tailed Deer');
      expect(poi.note, contains('AI ID: Footprint · 82% confidence'));
      expect(poi.note, contains('Scientific name: Odocoileus virginianus'));
    });

    test('scat → Scat icon, legacy snake_case names formatted', () {
      final poi = AiPoiMapper.fromTrack(
        track(TraceType.feces, ['sus_scrofa']),
        location: _center,
        id: '7',
        now: _now,
      )!;
      expect(poi.typeId, 'scat');
      expect(poi.name, 'Sus Scrofa');
      expect(poi.note, contains('AI ID: Scat'));
      expect(poi.note, contains('map center'));
    });

    test('animal photo uses the species icon when one exists', () {
      String idFor(String n) => AiPoiMapper.fromTrack(
        track(TraceType.animal, [n]),
        location: _gps,
        id: '1',
        now: _now,
      )!.typeId;
      expect(idFor('American Black Bear (Ursus americanus)'), 'bear');
      expect(idFor('Mule Deer (Odocoileus hemionus)'), 'mule_deer');
      expect(idFor('White-tailed Deer (Odocoileus virginianus)'), 'whitetail');
      expect(idFor('Moose (Alces alces)'), 'moose');
      expect(idFor('Wild Turkey (Meleagris gallopavo)'), 'turkey');
      expect(idFor('Bobcat (Lynx rufus)'), 'bobcat');
      expect(idFor('sus_scrofa'), 'hog');
      expect(idFor('Red Squirrel (Tamiasciurus hudsonicus)'), 'photo');
    });

    test('every chosen icon exists in the waypoint catalogue', () {
      for (final id in ['track', 'scat', 'photo', 'hazard', 'food_plot']) {
        expect(WaypointTypes.isKnown(id), isTrue, reason: id);
      }
      for (final name in [
        'bear',
        'elk',
        'moose',
        'caribou',
        'pronghorn',
        'bighorn',
        'coyote',
        'bobcat',
        'turkey',
        'grouse',
        'goose',
        'duck',
        'wild boar',
        'deer',
      ]) {
        final id = AiPoiMapper.speciesTypeId(name);
        expect(WaypointTypes.isKnown(id), isTrue, reason: name);
      }
    });

    test('nothing identified gives null', () {
      expect(AiPoiMapper.canPinTrack(track(TraceType.animal, [])), isFalse);
    });
  });

  group('splitSpeciesName', () {
    test('handles both name styles', () {
      expect(AiPoiMapper.splitSpeciesName('Elk (Cervus canadensis)'), (
        'Elk',
        'Cervus canadensis',
      ));
      expect(AiPoiMapper.splitSpeciesName('Sus Scrofa'), ('Sus Scrofa', null));
      expect(AiPoiMapper.splitSpeciesName('(Cervus canadensis)'), (
        'Cervus canadensis',
        null,
      ));
    });
  });

  group('AiWaypointService', () {
    test('saves at the sighting GPS and tells the map', () async {
      final store = _FakePoiService();
      final svc = AiWaypointService(poiService: store, clock: () => _now);
      final drawn = <Poi>[];
      svc.attachMap(
        AiWaypointMapHooks(
          mapCenter: () async => fail('GPS present; center not needed'),
          onAdded: (p) async => drawn.add(p),
        ),
      );
      final r = await svc.dropTrack(track(TraceType.footprint, ['Elk']));
      expect(r.ok, isTrue);
      expect(store.saved.single.latitude, 44.65);
      expect(store.saved.single.id, '${_now.millisecondsSinceEpoch}');
      expect(drawn.single, store.saved.single);
    });

    test('uses the map center when the sighting has no GPS', () async {
      final store = _FakePoiService();
      final svc = AiWaypointService(poiService: store, clock: () => _now);
      svc.attachMap(
        AiWaypointMapHooks(
          mapCenter: () async => (45.5, -65.5),
          onAdded: (_) async {},
        ),
      );
      final r = await svc.dropPlant(
        plant(
          [const PlantPrediction(className: 'acer_rubrum', confidence: 0.7)],
          lat: null,
          lon: null,
        ),
      );
      expect(r.poi!.latitude, 45.5);
      expect(r.poi!.longitude, -65.5);
      expect(r.poi!.note, contains('map center'));
    });

    test(
      'fails cleanly without GPS or a map, or with nothing to pin',
      () async {
        final store = _FakePoiService();
        final svc = AiWaypointService(poiService: store, clock: () => _now);
        final noLoc = await svc.dropTrack(
          track(TraceType.animal, ['Elk'], lat: null, lon: null),
        );
        expect(noLoc.failure, AiPinFailure.noLocation);
        final empty = await svc.dropPlant(plant([]));
        expect(empty.failure, AiPinFailure.nothingIdentified);
        expect(store.saved, isEmpty);
      },
    );

    test('reports save failures and detaches only its own hooks', () async {
      final store = _FakePoiService()..fail = true;
      final svc = AiWaypointService(poiService: store, clock: () => _now);
      final r = await svc.dropTrack(track(TraceType.animal, ['Elk']));
      expect(r.failure, AiPinFailure.saveFailed);

      final a = AiWaypointMapHooks(
        mapCenter: () async => (1.0, 2.0),
        onAdded: (_) async {},
      );
      final b = AiWaypointMapHooks(
        mapCenter: () async => (3.0, 4.0),
        onAdded: (_) async {},
      );
      store.fail = false;
      svc.attachMap(a);
      svc.attachMap(b);
      svc.detachMap(a); // stale screen must not remove the live hooks
      final ok = await svc.dropTrack(
        track(TraceType.animal, ['Elk'], lat: null, lon: null),
      );
      expect(ok.poi!.latitude, 3.0);
    });
  });
}
