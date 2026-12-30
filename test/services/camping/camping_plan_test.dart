import 'dart:convert';
import 'dart:io';

import 'package:atlix/models/camping_trip.dart';
import 'package:atlix/services/camping/camping_forecast.dart';
import 'package:atlix/services/camping/camping_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import '../../backup_fixtures.dart';
import '../../camping_plan_fixtures.dart';

CampingTrip roundTrip(CampingTrip t) =>
    CampingTrip.fromJson(jsonDecode(jsonEncode(t.toJson())));

void main() {
  final today = DateTime(2026, 12, 28, 21, 0);

  group('date math', () {
    test('nights follow the start date across a year boundary', () {
      final t = campingPlan(start: DateTime(2026, 12, 30), nights: 4);
      expect(t.nightDate(0), DateTime(2026, 12, 30));
      expect(t.nightDate(1), DateTime(2026, 12, 31));
      expect(t.nightDate(2), DateTime(2027, 1, 1));
      expect(t.nightDate(3), DateTime(2027, 1, 2));
      expect(t.departureDate, DateTime(2027, 1, 3));
      expect(formatCampingSpan(t), 'Dec 30, 2026 – Jan 3, 2027');
    });

    test('dates stay on midnight across daylight saving changes', () {
      for (final start in [DateTime(2026, 3, 7), DateTime(2026, 10, 31)]) {
        final t = campingPlan(start: start, nights: 3);
        for (var i = 0; i < 3; i++) {
          final d = t.nightDate(i)!;
          expect(d.hour, 0);
          expect(CampingForecast.daysBetween(start, d), i);
        }
      }
    });

    test('ignores any time of day on the start date', () {
      final t = campingPlan(start: DateTime(2026, 7, 4, 18, 30));
      expect(t.nightDate(1), DateTime(2026, 7, 5));
      expect(campingDateKey(t.nightDate(1)!), '2026-07-05');
      expect(formatCampingSpan(t), 'Jul 4 – Jul 7, 2026');
    });

    test('no start date means no night dates', () {
      final t = campingPlan();
      expect(t.nightDate(0), isNull);
      expect(t.departureDate, isNull);
      expect(formatCampingSpan(t), isNull);
      expect(
        formatCampingSpan(campingPlan(start: DateTime(2026, 7, 4), nights: 0)),
        'Jul 4, 2026',
      );
    });

    test('labels', () {
      expect(formatCampingDay(DateTime(2026, 12, 30)), 'Wed, Dec 30');
      expect(
        formatCampingFetchedAt(DateTime(2026, 12, 28, 9, 5)),
        'Dec 28, 9:05 AM',
      );
      expect(
        formatCampingFetchedAt(DateTime(2026, 12, 28, 0, 0)),
        'Dec 28, 12:00 AM',
      );
      expect(formatCampingParty(1, 0, 0), '1 adult');
      expect(formatCampingParty(2, 3, 1), '2 adults, 3 kids, 1 dog');
    });
  });

  group('forecast matching', () {
    final weather = campingForecast(DateTime(2026, 12, 28), hourly: true);
    final night = campingNight('1', 1);

    test('window for each kind of date', () {
      CampingForecastWindow w(int? off) => CampingForecast.windowFor(
        off == null ? null : campingAddDays(today, off),
        today,
      );
      expect(w(null), CampingForecastWindow.undated);
      expect(w(-1), CampingForecastWindow.past);
      expect(w(-30), CampingForecastWindow.past);
      expect(w(0), CampingForecastWindow.inRange);
      expect(w(6), CampingForecastWindow.inRange);
      // Camping trips use the provider's full 16-day window.
      expect(w(7), CampingForecastWindow.inRange);
      expect(w(15), CampingForecastWindow.inRange);
      expect(w(16), CampingForecastWindow.beyond);
      expect(
        CampingForecast.mayBeForecast(campingAddDays(today, 10), today),
        isTrue,
      );
      expect(
        CampingForecast.mayBeForecast(campingAddDays(today, 17), today),
        isFalse,
      );
      expect(CampingForecast.mayBeForecast(null, today), isFalse);
    });

    test('in range matches the night date, not the night index', () {
      final snap = CampingForecast.snapshot(
        night: night,
        date: DateTime(2026, 12, 31),
        weather: weather,
        fetchedAt: today,
      )!;
      expect(snap.dateKey, '2026-12-31');
      expect(snap.highF, 33);
      expect(snap.lowF, 18);
      expect(snap.precipitationIn, 0.25);
      // The low comes from 5 AM the next morning (forecast day 4).
      expect(snap.overnightLowF, 14);
      expect(snap.fetchedAt, today);
      expect(snap.matches(night, '2026-12-31'), isTrue);
    });

    test('last forecast day has no full overnight window', () {
      final snap = CampingForecast.snapshot(
        night: night,
        date: DateTime(2027, 1, 3),
        weather: weather,
        fetchedAt: today,
      )!;
      expect(snap.highF, 36);
      expect(snap.overnightLowF, isNull);
    });

    test('out of range and past dates get no forecast', () {
      for (final d in [DateTime(2027, 1, 8), DateTime(2026, 12, 20)]) {
        expect(CampingForecast.dayFor(weather, d), isNull);
        expect(
          CampingForecast.snapshot(
            night: night,
            date: d,
            weather: weather,
            fetchedAt: today,
          ),
          isNull,
        );
      }
      expect(
        CampingForecast.windowIn(DateTime(2027, 1, 8), weather, today),
        CampingForecastWindow.beyond,
      );
      expect(
        CampingForecast.windowIn(DateTime(2026, 12, 20), weather, today),
        CampingForecastWindow.past,
      );
    });

    test('uses the camp calendar when its time zone differs', () {
      final ahead = campingForecast(DateTime(2026, 12, 29));
      expect(
        CampingForecast.windowIn(DateTime(2027, 1, 4), ahead, today),
        CampingForecastWindow.inRange,
      );
      expect(
        CampingForecast.windowIn(DateTime(2026, 12, 28), ahead, today),
        CampingForecastWindow.past,
      );
    });

    test('saved forecasts survive a round trip and only fit their night', () {
      final t0 = campingPlan(start: DateTime(2026, 12, 30));
      final snap = CampingForecast.snapshot(
        night: t0.nights[0],
        date: t0.nightDate(0)!,
        weather: weather,
        fetchedAt: today,
      )!;
      final t = roundTrip(t0.copyWith(weatherByNight: [snap]));
      expect(t.savedWeather(0), snap);
      expect(t.savedWeather(1), isNull);
      expect(t.savedWeather(9), isNull);
      // A moved start date or changed camp invalidates it.
      expect(
        t.copyWith(startDate: DateTime(2026, 12, 31)).savedWeather(0),
        isNull,
      );
      final moved = t.withNights([
        t.nights[0].copyWith(lat: 40),
        ...t.nights.skip(1),
      ]);
      expect(moved.weatherByNight, isEmpty);
    });
  });

  group('reorder', () {
    test('moving a night renumbers and redates the rest', () {
      final t = campingPlan(start: DateTime(2026, 12, 30));
      final moved = t.moveNight(2, 0);
      expect(moved.nights.map((n) => n.id), ['3', '1', '2']);
      expect(moved.nights.map((n) => n.nightNumber), [1, 2, 3]);
      expect(moved.nightDate(0), DateTime(2026, 12, 30));
      expect(moved.nights.first.campsiteId, 'site-3');
      final back = moved.moveNight(0, 1);
      expect(back.nights.map((n) => n.id), ['1', '3', '2']);
    });

    test('invalid moves are ignored', () {
      final t = campingPlan();
      expect(identical(t.moveNight(0, -1), t), isTrue);
      expect(identical(t.moveNight(2, 3), t), isTrue);
      expect(identical(t.moveNight(1, 1), t), isTrue);
    });

    test('reordering drops forecasts tied to the old dates', () {
      final weather = campingForecast(DateTime(2026, 12, 28));
      final t0 = campingPlan(start: DateTime(2026, 12, 30));
      final t = t0.copyWith(
        weatherByNight: [
          for (var i = 0; i < 3; i++)
            CampingForecast.snapshot(
              night: t0.nights[i],
              date: t0.nightDate(i)!,
              weather: weather,
              fetchedAt: today,
            )!,
        ],
      );
      final moved = t.moveNight(0, 1);
      expect(moved.weatherByNight.map((w) => w.nightId), ['3']);
    });

    test('removing a night renumbers the rest', () {
      final t = campingPlan();
      final left = t.withNights(t.nights.skip(1).toList());
      expect(left.nights.map((n) => n.nightNumber), [1, 2]);
    });
  });

  group('persistence', () {
    late Directory dir;
    late CampingStorageService storage;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('atlix_camp_plan_');
      Hive.init(dir.path);
      storage = CampingStorageService(boxPrefix: '${dir.path.hashCode}_');
    });
    tearDown(() async {
      await Hive.close();
      dir.deleteSync(recursive: true);
    });

    test('party size and dates persist', () async {
      final t = campingPlan(
        start: DateTime(2026, 12, 30),
      ).copyWith(partyAdults: 2, partyKids: 3, partyDogs: 1);
      await storage.saveTrip(t);
      final loaded = (await storage.loadTrips()).single;
      expect(loaded.partyAdults, 2);
      expect(loaded.partyKids, 3);
      expect(loaded.partyDogs, 1);
      expect(loaded.startDate, DateTime(2026, 12, 30));
      expect(loaded, t);
      expect(loaded.copyWith(name: 'Renamed').partyKids, 3);
    });

    test('party counts are clamped to sane values', () {
      final json = {
        ...campingPlan().toJson(),
        'partyAdults': 0,
        'partyKids': 900,
        'partyDogs': 'many',
      };
      final t = CampingTrip.fromJson(json);
      expect(t.partyAdults, 1);
      expect(t.partyKids, CampingTrip.maxPartyCount);
      expect(t.partyDogs, 0);
    });
  });

  group('old trips', () {
    test(
      'a trip saved before planning fields loads and re-saves unchanged',
      () {
        final legacy = campingTripJson('old');
        final t = CampingTrip.fromJson(legacy);
        expect(t.partyAdults, 1);
        expect(t.partyKids, 0);
        expect(t.partyDogs, 0);
        expect(t.weatherByNight, isEmpty);
        expect(t.nightDate(0), DateTime(2026, 10, 10));
        expect(t.toJson(), legacy);
      },
    );

    test('a legacy trip without a start date stays undated', () {
      final legacy = Map<String, dynamic>.of(campingTripJson('old'))
        ..remove('startDate');
      final t = CampingTrip.fromJson(legacy);
      expect(t.startDate, isNull);
      expect(t.nightDate(0), isNull);
      expect(t.toJson(), legacy);
    });

    test('a damaged forecast cache never blocks loading', () {
      final t = CampingTrip.fromJson({
        ...campingTripJson('old'),
        'weatherByNight': [
          {'nightId': 'night-1'},
          'junk',
        ],
      });
      expect(t.weatherByNight, isEmpty);
      expect(
        CampingTrip.fromJson({
          ...campingTripJson('old'),
          'weatherByNight': 5,
        }).weatherByNight,
        isEmpty,
      );
    });
  });
}
