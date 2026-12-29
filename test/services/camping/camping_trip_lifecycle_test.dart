import 'dart:io';

import 'package:atlix/models/camping_trip.dart';
import 'package:atlix/models/poi.dart';
import 'package:atlix/services/camping/camping_offline_maps.dart';
import 'package:atlix/services/camping/camping_storage_service.dart';
import 'package:atlix/services/camping/camping_trip_lifecycle.dart';
import 'package:atlix/services/camping/camping_trip_links.dart';
import 'package:atlix/services/saved_photo_store.dart';
import 'package:atlix/services/units.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import '../../backup_fixtures.dart';
import '../../camping_links_fixtures.dart';
import '../../camping_plan_fixtures.dart';

CampingTrip other(String id) => CampingTrip(
  id: id,
  name: 'Other $id',
  createdAt: DateTime(2026, 12, 1),
  updatedAt: DateTime(2026, 12, 1),
);

void main() {
  final t0 = DateTime(2026, 12, 28, 16);

  group('progress', () {
    test('counts nights by calendar date change', () {
      final same = CampingTripProgress.between(t0, DateTime(2026, 12, 28, 23));
      expect(same.nights, 0);
      expect(same.day, 1);
      expect(same.elapsed, const Duration(hours: 7));
      final over = CampingTripProgress.between(
        DateTime(2026, 12, 28, 23),
        DateTime(2026, 12, 29, 1),
      );
      expect(over.nights, 1);
      expect(over.label, 'Day 2 · 1 night · 2 h');
      final days = CampingTripProgress.between(t0, DateTime(2026, 12, 31, 12));
      expect(days.nights, 3);
      expect(days.elapsed, const Duration(hours: 68));
      expect(CampingTripProgress.formatDuration(days.elapsed), '2 days 20 h');
    });

    test('works on UTC stamps and formats durations', () {
      final p = CampingTripProgress.between(
        t0.toUtc(),
        DateTime(2026, 12, 29, 18).toUtc(),
      );
      expect(p.label, 'Day 2 · 1 night · 26 h');
      const f = CampingTripProgress.formatDuration;
      expect(f(const Duration(seconds: 45)), '45 s');
      expect(f(const Duration(minutes: 12)), '12 min');
      expect(f(const Duration(hours: 5, minutes: 20)), '5 h 20 min');
      expect(f(const Duration(days: 2)), '2 days');
      expect(
        CampingTripProgress.between(
          t0,
          t0.subtract(const Duration(hours: 1)),
        ).elapsed,
        Duration.zero,
      );
    });

    test('freezes once ended and is absent for plans', () {
      final plan = campingPlan(start: DateTime(2026, 12, 28));
      expect(CampingTripProgress.of(plan, t0), isNull);
      final active = startCampingTrip(plan, const [], t0);
      final ended = endCampingTrip(active, DateTime(2026, 12, 30, 16));
      final p = CampingTripProgress.of(ended, DateTime(2027, 2, 1))!;
      expect(p.nights, 2);
      expect(p.elapsed, const Duration(days: 2));
    });

    test('tonight and early start follow the planned dates', () {
      final plan = campingPlan(start: DateTime(2026, 12, 29));
      expect(campingStartsEarly(plan, t0), isTrue);
      expect(campingStartsEarly(plan, DateTime(2026, 12, 29, 8)), isFalse);
      expect(campingTonightIndex(plan, DateTime(2026, 12, 30, 20)), 1);
      expect(campingTonightIndex(plan, t0), isNull);
      expect(campingTonightIndex(plan, DateTime(2027, 1, 5)), isNull);
    });
  });

  group('supplies', () {
    test('2 adults, 1 kid, 1 dog for 2 nights', () {
      final trip = campingPlan(
        nights: 2,
      ).copyWith(partyAdults: 2, partyKids: 1, partyDogs: 1);
      final s = CampingSupplies.of(trip);
      expect(s.days, 3);
      expect(s.waterL, 27);
      expect(s.foodLowKg, closeTo(5.4, 1e-9));
      expect(s.foodHighKg, closeTo(7.2, 1e-9));
      expect(s.dogFoodDays, 4);
      expect(s.waterTotal(Units.metric), '27 L');
      expect(s.foodTotal(Units.metric), '5.4–7.2 kg');
      expect(s.basis, '2 adults, 1 kid, 1 dog · 3 days, 2 nights');
      expect(s.dogFood, contains('4 days in total'));
      expect(s.waterTotal(Units.imperial), '27 L (7.1 gal)');
      expect(s.foodTotal(Units.imperial), endsWith(' lb'));
    });

    test('scales with party and length', () {
      const one = CampingSupplies(adults: 1, nights: 1);
      expect(one.waterL, 6);
      expect(one.foodLowKg, closeTo(1.4, 1e-9));
      expect(one.foodHighKg, closeTo(1.8, 1e-9));
      expect(one.dogFood, isNull);
      const none = CampingSupplies(adults: 0, kids: 2, dogs: 2, nights: 0);
      expect(none.days, 1);
      expect(none.waterL, 6);
      expect(none.foodLowKg, closeTo(0.8, 1e-9));
      expect(none.dogFood, contains("each dog's"));
    });
  });

  group('transitions', () {
    test('planned to active to completed', () {
      final plan = campingPlan();
      expect(plan.isPlanned, isTrue);
      final active = startCampingTrip(plan, [plan], t0);
      expect(active.status, CampingTripStatus.active);
      expect(active.startedAt!.isAtSameMomentAs(t0), isTrue);
      expect(active.startDate, DateTime(2026, 12, 28));
      expect(active.endedAt, isNull);
      final t1 = DateTime(2026, 12, 30, 10);
      final done = endCampingTrip(active, t1);
      expect(done.status, CampingTripStatus.completed);
      expect(done.endedAt!.isAtSameMomentAs(t1), isTrue);
      expect(() => startCampingTrip(done, const [], t1), throwsStateError);
      expect(() => endCampingTrip(done, t1), throwsStateError);
      expect(() => endCampingTrip(plan, t1), throwsStateError);
    });

    test('only one trip can be active', () {
      final a = startCampingTrip(other('a'), const [], t0);
      final b = other('b');
      expect(otherActiveCampingTrip([a, b], exceptId: 'b')?.id, 'a');
      expect(otherActiveCampingTrip([a, b], exceptId: 'a'), isNull);
      expect(
        () => startCampingTrip(b, [a, b], t0),
        throwsA(isA<CampingTripAlreadyActive>()),
      );
      final done = endCampingTrip(a, t0);
      expect(startCampingTrip(b, [done, b], t0).isActive, isTrue);
    });
  });

  test('summary counts only hikes recorded during the trip', () {
    final active = startCampingTrip(campingPlan(), const [], t0);
    final done = endCampingTrip(
      active.copyWith(photoPaths: ['a.jpg', 'b.jpg']),
      DateTime(2026, 12, 30, 12),
    );
    final s = CampingTripSummary.of(done, [
      hikeAt('before', DateTime(2026, 12, 28, 10)),
      hikeAt('in1', DateTime(2026, 12, 29, 9)),
      hikeAt('in2', DateTime(2026, 12, 29, 15), meters: 1000, gain: 50),
      hikeAt('after', DateTime(2026, 12, 30, 13)),
    ]);
    expect(s.hikes.map((h) => h.id), ['in1', 'in2']);
    expect(s.distanceMeters, 4000);
    expect(s.elevationGainMeters, 150);
    expect(s.photoCount, 2);
    expect(s.progress.nights, 2);
    final flat = CampingTripSummary.of(done, [
      hikeAt('flat', DateTime(2026, 12, 29), gain: 0),
    ]);
    expect(flat.elevationGainMeters, isNull);
  });

  group('persistence', () {
    late Directory dir;
    late SavedPhotoStore photos;
    late CampingStorageService store;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('ctrip_life_');
      Hive.init('${dir.path}/hive');
      photos = SavedPhotoStore(
        documentsDir: () async => dir,
        tempDir: () async => dir,
        folder: SavedPhotoStore.waypointFolderName,
      );
      store = CampingStorageService(tripPhotos: photos);
    });

    tearDown(() async {
      await Hive.close();
      dir.deleteSync(recursive: true);
    });

    test('status and times survive a reopen', () async {
      final before = store.tripsRevision.value;
      final active = startCampingTrip(
        campingPlan(start: DateTime(2026, 12, 28)),
        const [],
        t0,
      );
      await store.saveTrip(active);
      expect(store.tripsRevision.value, before + 1);
      await Hive.close();
      Hive.init('${dir.path}/hive');
      final again = CampingStorageService(tripPhotos: photos);
      final back = (await again.activeTrip())!;
      expect(back, active);
      expect(back.startedAt!.isAtSameMomentAs(t0), isTrue);
      final done = endCampingTrip(
        back.copyWith(offlineRegionId: 'lake-loop'),
        DateTime(2026, 12, 31, 11),
      );
      await again.saveTrip(done);
      expect(await again.activeTrip(), isNull);
      final loaded = (await again.loadTrip(done.id))!;
      expect(loaded, done);
      expect(loaded.endedAt!.isAtSameMomentAs(done.endedAt!), isTrue);
    });

    test('old trips load as planned', () {
      final old = CampingTrip.fromJson(campingTripJson('old'));
      expect(old.status, CampingTripStatus.planned);
      expect(old.startedAt, isNull);
      expect(old.endedAt, isNull);
      expect(old.photoPaths, isEmpty);
      expect(old.toJson().containsKey('status'), isFalse);
      final broken = CampingTrip.fromJson({
        ...campingTripJson('x'),
        'status': 'active',
      });
      expect(broken.isPlanned, isTrue);
    });

    test('trip photos are kept while used and deleted with the trip', () async {
      final src = File('${dir.path}/shot.jpg')..writeAsBytesSync([1, 2, 3]);
      final name = await photos.importPhoto(src.path, 'ctrip-1');
      await store.saveTrip(campingPlan().copyWith(photoPaths: [name]));
      expect(await store.referencedPhotoNames(), contains(name));
      await store.deleteUnusedTripPhotos([name]);
      expect(await photos.find(name), isNotNull);
      await store.deleteTrip('plan-1');
      expect(await photos.find(name), isNull);
    });
  });

  test('offline coverage and download area', () {
    final trip = campingPlan(nights: 2);
    final n = trip.nights.first;
    final region = CampingOfflineRegion(
      'area',
      bounds: [n.lat - 0.05, n.lon - 0.05, n.lat + 0.05, n.lon + 0.05],
    );
    expect(CampingOfflineMaps.covers(trip, [region]), isTrue);
    expect(
      CampingOfflineMaps.covers(trip, [
        CampingOfflineRegion('area', complete: false, bounds: region.bounds),
        const CampingOfflineRegion('legacy'),
      ]),
      isFalse,
    );
    expect(
      CampingOfflineMaps.covers(trip, [
        const CampingOfflineRegion('lake-loop'),
      ]),
      isTrue,
    );
    final b = CampingOfflineMaps.boundsFor(
      CampingTripMapContent.of(campingPlan(nights: 1)).coords,
    )!;
    expect(b[2] - b[0], lessThanOrEqualTo(0.2 + 1e-9));
    expect(CampingOfflineRegion('x', bounds: b).covers(n.lat, n.lon), isTrue);
    expect(CampingOfflineMaps.boundsFor(const []), isNull);
  });

  test('map labels drop a repeated nearby name', () {
    final trip = campingPlan(nights: 1);
    final n = trip.nights.first;
    Poi at(String id, String name, double dLat) => Poi(
      id: id,
      typeId: 'parking',
      name: name,
      latitude: n.lat + dLat,
      longitude: n.lon,
      timestamp: DateTime(2026, 12, 1),
    );
    final pois = [
      at('near', n.campName, 0.0005),
      at('far', n.campName, 0.1),
      at('lot', 'Lot', 0),
    ];
    final labels = campingMapLabels(
      CampingTripMapContent.of(
        trip.copyWith(waypointIds: ['near', 'far', 'lot']),
        waypoints: pois,
      ),
    );
    expect(labels.camps, [n.campName]);
    expect(labels.waypoints[0], '');
    expect(labels.waypoints[1], startsWith(n.campName));
    expect(labels.waypoints[2], startsWith('Lot'));
  });
}
