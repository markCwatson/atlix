import 'dart:convert';

import 'package:atlix/models/camping_trip.dart';
import 'package:atlix/models/poi.dart';
import 'package:atlix/models/trip.dart';
import 'package:atlix/services/camping/camping_forecast.dart';
import 'package:atlix/services/camping/camping_trip_extras.dart';
import 'package:atlix/services/camping/camping_trip_links.dart';
import 'package:atlix/services/units.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../backup_fixtures.dart';
import '../../camping_links_fixtures.dart';
import '../../camping_plan_fixtures.dart';

CampingTrip withWeather(CampingTrip t) {
  final f = campingForecast(DateTime(2026, 12, 28));
  return t.copyWith(
    weatherByNight: [
      for (var i = 0; i < t.nights.length; i++)
        CampingForecast.snapshot(
          night: t.nights[i],
          date: t.nightDate(i)!,
          weather: f,
          fetchedAt: DateTime(2026, 12, 28),
        )!,
    ],
  );
}

void main() {
  // Lows are 15, 16 and 17 °F.
  final plan = withWeather(campingPlan(start: DateTime(2026, 12, 28)));

  test('cold nights compare the low with the bag rating', () {
    expect(CampingColdCheck.of(plan, 0), isNull);
    expect(
      CampingColdCheck.of(campingPlan().copyWith(sleepingBagF: 0), 0),
      isNull,
    );
    CampingCold level(double bag) =>
        CampingColdCheck.of(plan.copyWith(sleepingBagF: bag), 0)!.level;
    expect(level(20), CampingCold.below);
    expect(level(15), CampingCold.below);
    expect(level(10), CampingCold.near);
    expect(level(6), CampingCold.near);
    expect(level(5), CampingCold.none);
    final c = CampingColdCheck.of(plan.copyWith(sleepingBagF: 20), 0)!;
    expect(c.message(Units.imperial), contains('15°F'));
    expect(c.message(Units.imperial), contains('20°F'));
    expect(campingTempToF(0, Units.metric), 32);
    expect(campingTempToF(20, Units.imperial), 20);
  });

  test('overnight low wins over the daily low', () {
    final w = plan.weatherByNight.first;
    final t = plan.copyWith(
      sleepingBagF: 0,
      weatherByNight: [
        CampingNightWeather(
          nightId: w.nightId,
          fetchedAt: w.fetchedAt,
          dateKey: w.dateKey,
          highF: 30,
          lowF: 20,
          weatherCode: 0,
          precipitationIn: 0,
          overnightLowF: -5,
          lat: w.lat,
          lon: w.lon,
        ),
      ],
    );
    expect(CampingColdCheck.of(t, 0)!.lowF, -5);
    expect(CampingColdCheck.of(t, 0)!.level, CampingCold.below);
  });

  test('nearest water uses only the trip water waypoints', () {
    final n = plan.nights.first;
    Poi at(String id, String type, double d) => Poi(
      id: id,
      typeId: type,
      name: id,
      latitude: n.lat + d,
      longitude: n.lon,
      timestamp: DateTime(2026, 12, 1),
    );
    final all = [
      at('out', 'water', 0.0001),
      at('camp', 'camp', 0.0001),
      at('far', 'water', 0.02),
      at('near', 'water', 0.01),
    ];
    expect(CampingWater.nearest(plan, n, all), isNull);
    expect(
      CampingWater.nearest(plan.copyWith(waypointIds: ['camp']), n, all),
      isNull,
    );
    final t = plan.copyWith(waypointIds: ['camp', 'far', 'near', 'gone']);
    final w = CampingWater.nearest(t, n, all)!;
    expect(w.waypoint.id, 'near');
    expect(w.meters, closeTo(1112, 5));
    expect(w.label(Units.metric), endsWith('to near'));
  });

  test('templates follow length, season and party', () {
    expect(CampingLength.forNights(1), CampingLength.overnight);
    expect(CampingLength.forNights(2), CampingLength.weekend);
    expect(CampingLength.forNights(3), CampingLength.long);
    expect(CampingSeason.forDate(DateTime(2026, 7, 1)), CampingSeason.summer);
    expect(
      CampingSeason.forDate(DateTime(2026, 10, 1)),
      CampingSeason.shoulder,
    );
    expect(CampingSeason.forDate(DateTime(2026, 1, 1)), CampingSeason.winter);
    expect(
      CampingSeason.forDate(DateTime(2026, 1, 1), lat: -40),
      CampingSeason.summer,
    );
    Set<String> ids(CampingLength l, CampingSeason s, [int k = 0, int d = 0]) =>
        {
          for (final i in CampingPackingTemplates.items(
            l,
            s,
            kidCount: k,
            dogCount: d,
          ))
            i.id,
        };
    final base = ids(CampingLength.overnight, CampingSeason.summer);
    expect(base, containsAll(['camp_tent', 'tpl_sun']));
    expect(base, isNot(contains('tpl_shovel')));
    expect(base, isNot(contains('tpl_dog_food')));
    expect(base, isNot(contains('tpl_kid_whistle')));
    final full = ids(CampingLength.long, CampingSeason.winter, 1, 1);
    expect(
      full,
      containsAll([
        'tpl_fuel',
        'tpl_shovel',
        'tpl_dog_food',
        'tpl_kid_whistle',
      ]),
    );
    expect(
      ids(CampingLength.weekend, CampingSeason.shoulder),
      containsAll(['tpl_tarp', 'tpl_chairs']),
    );
  });

  test('merging templates adds no duplicates and keeps packed items', () {
    final list = [
      const PackingItem(id: 'camp_tent', name: 'My tent', isChecked: true),
      const PackingItem(id: 'x', name: '  dog   FOOD & bowl'),
    ];
    final tpl = CampingPackingTemplates.items(
      CampingLength.weekend,
      CampingSeason.winter,
      dogCount: 2,
    );
    final once = CampingPackingTemplates.merge(list, tpl);
    expect(once.first.isChecked, isTrue);
    expect(once.where((i) => i.id == 'camp_tent'), hasLength(1));
    expect(once.where((i) => i.id == 'tpl_dog_food'), isEmpty);
    expect(CampingPackingTemplates.merge(once, tpl), once);
  });

  test('itinerary lists the plan and never photos', () {
    final t = plan
        .withNights([
          plan.nights[0].withSite('12', 'ABC-9'),
          ...plan.nights.skip(1),
        ])
        .copyWith(
          partyAdults: 2,
          partyKids: 1,
          photoPaths: ['secret-photo.jpg'],
          routeIds: ['r1'],
          waypointIds: ['w1'],
          days: const [
            CampingTripDay(dayNumber: 2, note: 'Summit hike', routeIds: ['r1']),
          ],
        );
    final text = campingItineraryText(
      t,
      routes: [linkRoute('r1', 'Ridge Loop')],
      waypoints: [linkPoi('w1', 'parking', 'Lot')],
    );
    for (final s in [
      'Camping trip: Lake Loop',
      'Dec 28 – Dec 31, 2026 (3 nights)',
      'Party: 2 adults, 1 kid',
      'Expected return: Thu, Dec 31, 2026',
      'Night 1 (Mon, Dec 28): Camp 1',
      '44.10000, -63.50000',
      'Site 12 · Permit/reservation ABC-9',
      'Day 2 (Tue, Dec 29): Summit hike · Ridge Loop',
      'Day 4 (Thu, Dec 31): No plans noted',
      '${campingWaypointLabel(linkPoi('w1', 'parking', 'Lot'))}: 44.05000, -63.45000',
    ]) {
      expect(text, contains(s));
    }
    expect(text, isNot(contains('secret-photo')));
    final empty = campingItineraryText(
      CampingTrip(
        id: 'e',
        name: 'E',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
    );
    expect(empty, contains('Expected return: Not set'));
    expect(empty, contains('No camps planned yet.'));
  });

  test('extra fields persist and old trips load without them', () {
    final t = plan
        .withNights([plan.nights.first.withSite(' 5 ', 'R1')])
        .copyWith(
          sleepingBagF: -4,
          checkFireRestrictions: true,
          fireNote: 'Ban on',
        );
    final back = CampingTrip.fromJson(
      jsonDecode(jsonEncode(t.toJson())) as Map<String, dynamic>,
    );
    expect(back, t);
    expect(back.nights.single.siteNumber, '5');
    expect(back.withNights(back.nights).nights.single.permitNumber, 'R1');
    final cleared = back.copyWith(clearSleepingBag: true, fireNote: '');
    expect(cleared.sleepingBagF, isNull);
    expect(cleared.fireNote, isNull);
    final old = CampingTrip.fromJson(campingTripJson('old'));
    expect(old.sleepingBagF, isNull);
    expect(old.checkFireRestrictions, isFalse);
    expect(old.fireNote, isNull);
    expect(old.nights.single.siteNumber, isNull);
    expect(old.nights.single.toJson().containsKey('permitNumber'), isFalse);
    expect(old.toJson().containsKey('sleepingBagF'), isFalse);
  });
}
