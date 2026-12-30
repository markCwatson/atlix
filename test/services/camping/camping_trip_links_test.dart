import 'dart:convert';

import 'package:atlix/models/camping_trip.dart';
import 'package:atlix/services/camping/camping_storage_service.dart';
import 'package:atlix/services/camping/camping_trip_links.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../backup_fixtures.dart';
import '../../camping_links_fixtures.dart';
import '../../camping_plan_fixtures.dart';

class _Memory extends CampingStorageService {
  final Map<String, String> data = {};
  @override
  Future<List<CampingTrip>> loadTrips() async => [
    for (final v in data.values) CampingTrip.fromJson(jsonDecode(v)),
  ];
  @override
  Future<void> saveTrip(CampingTrip trip) async =>
      data[trip.id] = jsonEncode(trip.toJson());

  @override
  Future<CampingTrip?> updateTripForecast(
    String tripId,
    CampingTripForecast? Function(CampingTrip latest) forecast,
  ) async {
    final current = await loadTrip(tripId);
    if (current == null) return null;
    final next = forecast(current);
    final updated = next == null
        ? current.copyWith(clearTripForecast: true, updatedAt: current.updatedAt)
        : current.copyWith(tripForecast: next, updatedAt: current.updatedAt);
    await saveTrip(updated);
    return updated;
  }
}

CampingTrip roundTrip(CampingTrip t) =>
    CampingTrip.fromJson(jsonDecode(jsonEncode(t.toJson())));

void main() {
  final start = DateTime(2026, 12, 31);

  test('old trips load with no links and keep their old shape', () {
    final legacy = Map<String, dynamic>.from(campingTripJson('old'));
    final t = CampingTrip.fromJson(legacy);
    expect(t.routeIds, isEmpty);
    expect(t.hikeIds, isEmpty);
    expect(t.waypointIds, isEmpty);
    expect(t.days, isEmpty);
    final json = t.toJson();
    for (final k in ['routeIds', 'hikeIds', 'waypointIds', 'days']) {
      expect(json.containsKey(k), isFalse, reason: k);
    }
  });

  test('links and day plans survive JSON', () {
    final t = campingPlan(start: start)
        .withRoute('r1')
        .withHike('h1')
        .withWaypoint('w1')
        .withDay(
          const CampingTripDay(
            dayNumber: 2,
            note: 'Hike the ridge',
            routeIds: ['r1'],
            hikeIds: ['h1'],
          ),
        );
    expect(roundTrip(t), t);
  });

  test('malformed links and days are skipped', () {
    final json = campingPlan(start: start).toJson()
      ..['routeIds'] = ['r1', 4, null, '', 'r1']
      ..['hikeIds'] = 'nope'
      ..['waypointIds'] = {'a': 1}
      ..['days'] = [
        'bad',
        {'dayNumber': 0, 'note': 'x'},
        {'dayNumber': 'two', 'note': 'x'},
        {'dayNumber': 9999, 'note': 'x'},
        {'dayNumber': 2},
        {
          'dayNumber': 3,
          'note': 7,
          'routeIds': [1, 'r1'],
        },
        {'dayNumber': 1, 'note': 'Arrive'},
      ];
    final t = CampingTrip.fromJson(json);
    expect(t.routeIds, ['r1']);
    expect(t.hikeIds, isEmpty);
    expect(t.waypointIds, isEmpty);
    expect(t.days.map((d) => d.dayNumber), [1, 3]);
    expect(t.day(3).note, '');
    expect(t.day(3).routeIds, ['r1']);
  });

  test('days run from the start date through the day home', () {
    final t = campingPlan(start: start, nights: 2);
    expect(t.dayCount, 3);
    expect(t.dayDate(1), DateTime(2026, 12, 31));
    expect(t.dayDate(3), t.departureDate);
    expect(t.dayDate(3), DateTime(2027, 1, 2));
    final none = campingPlan(nights: 0);
    expect(none.dayCount, 1);
    expect(none.dayDate(1), isNull);
  });

  test('moving the start date moves the day plans with it', () {
    final t = campingPlan(start: start)
        .withDay(const CampingTripDay(dayNumber: 2, note: 'Fish'))
        .copyWith(startDate: DateTime(2027, 6, 1));
    expect(t.day(2).note, 'Fish');
    expect(t.dayDate(2), DateTime(2027, 6, 2));
  });

  test('day links join the trip and unlinking clears every day', () {
    var t = campingPlan(start: start).withDay(
      const CampingTripDay(dayNumber: 1, routeIds: ['r1'], hikeIds: ['h1']),
    );
    expect(t.routeIds, ['r1']);
    expect(t.hikeIds, ['h1']);
    t = t.withoutRoute('r1');
    expect(t.routeIds, isEmpty);
    expect(t.day(1).routeIds, isEmpty);
    expect(t.day(1).hikeIds, ['h1']);
    t = t.withoutHike('h1');
    expect(t.days, isEmpty);
  });

  test('links are not duplicated and empty plans are removed', () {
    var t = campingPlan().withWaypoint('w').withWaypoint('w');
    expect(t.waypointIds, ['w']);
    t = t.withoutWaypoint('w');
    expect(t.waypointIds, isEmpty);
    t = t.withDay(const CampingTripDay(dayNumber: 1, note: 'a'));
    t = t.withDay(const CampingTripDay(dayNumber: 1, note: '  '));
    expect(t.days, isEmpty);
  });

  test('a plan past the new end of the trip stays visible', () {
    final t = campingPlan(start: start, nights: 3)
        .withDay(const CampingTripDay(dayNumber: 4, note: 'Drive'))
        .withNights([campingNight('1', 1)]);
    expect(t.dayCount, 2);
    expect(t.plannedDayCount, 4);
  });

  test('map content skips deleted links and merges repeat camps', () {
    final t = campingPlan(nights: 0)
        .withNights([
          campingNight('a', 1, lat: 44.0),
          campingNight('b', 2, lat: 44.0),
        ])
        .copyWith(
          routeIds: ['gone', 'r1'],
          hikeIds: ['h1', 'gone'],
          waypointIds: ['gone', 'w1'],
        );
    final c = CampingTripMapContent.of(
      t,
      routes: [linkRoute('r1'), linkRoute('other')],
      hikes: [linkHike('h1')],
      waypoints: [linkPoi('w1', 'parking', 'Lot')],
    );
    expect(c.camps.single.nights, [1, 2]);
    expect(c.routes.map((r) => r.id), ['r1']);
    expect(c.hikes.map((h) => h.id), ['h1']);
    expect(c.waypoints.map((w) => w.id), ['w1']);
    expect(c.summary, '1 camp · 2 routes · 1 waypoint');
    expect(c.coords, hasLength(6));
  });

  test('empty trip has nothing for the map', () {
    final t = campingPlan(nights: 0);
    expect(campingTripHasMapContent(t), isFalse);
    expect(CampingTripMapContent.of(t).isEmpty, isTrue);
  });

  test('route length follows the segments', () {
    expect(campingRouteLength(linkRoute('r')), closeTo(1112, 5));
  });

  test('updateTrip edits the saved copy and ignores missing trips', () async {
    final s = _Memory();
    await s.saveTrip(campingPlan());
    final next = await s.updateTrip('plan-1', (t) => t.withRoute('r9'));
    expect(next!.routeIds, ['r9']);
    expect((await s.loadTrip('plan-1'))!.routeIds, ['r9']);
    expect(await s.updateTrip('missing', (t) => t), isNull);
  });

  test('map fit leaves room for the planning panel and drop banner', () {
    expect(campingTripTopClearance(), 0);
    final picking = campingTripTopClearance(picking: true);
    expect(picking, greaterThan(0));
    expect(campingTripTopClearance(planning: true), greaterThan(picking));
  });

  test('summary leaves out empty groups', () {
    final only = CampingTripMapContent.of(campingPlan(nights: 2));
    expect(only.summary, '2 camps');
    final none = CampingTripMapContent.of(campingPlan(nights: 0));
    expect(none.summary, 'Nothing to show yet');
  });
}
