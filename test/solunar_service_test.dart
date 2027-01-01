import 'package:atlix/services/solunar_service.dart';
import 'package:flutter_test/flutter_test.dart';

// Reference moon times from timeanddate.com for Halifax, NS
// (44.6488 N, 63.5752 W), local clock time.
const _lat = 44.6488;
const _lon = -63.5752;

SolunarDay _day(int m, int d, int offsetHours) => SolunarService.forDay(
  year: 2026,
  month: m,
  day: d,
  lat: _lat,
  lon: _lon,
  utcOffset: Duration(hours: offsetHours),
);

/// Minutes between [t] (UTC) and local [hh]:[mm] on [day] of the month.
int _diffMinutes(DateTime t, Duration offset, int day, int hh, int mm) {
  final local = t.toUtc().add(offset);
  final ref = DateTime.utc(local.year, local.month, day, hh, mm);
  return local.difference(ref).inMinutes.abs();
}

void _expectTime(
  List<DateTime> times,
  Duration offset,
  int day,
  int hh,
  int mm,
  String what,
) {
  expect(times, isNotEmpty, reason: '$what missing');
  final best = times
      .map((t) => _diffMinutes(t, offset, day, hh, mm))
      .reduce((a, b) => a < b ? a : b);
  expect(best, lessThanOrEqualTo(1), reason: '$what off by $best min');
}

void main() {
  const ast = Duration(hours: -4);
  const adt = Duration(hours: -3);

  group('moon events match timeanddate.com for Halifax', () {
    test('Dec 1 2026: moonset 12:50 pm, overhead 6:22 am, no moonrise', () {
      final d = _day(12, 1, -4);
      expect(d.moonrises, isEmpty);
      _expectTime(d.moonsets, ast, 1, 12, 50, 'moonset');
      _expectTime(d.moonTransits, ast, 1, 6, 22, 'overhead');
    });

    test('Dec 15 2026: rise 11:38 am, set 11:00 pm, overhead 5:14 pm', () {
      final d = _day(12, 15, -4);
      _expectTime(d.moonrises, ast, 15, 11, 38, 'moonrise');
      _expectTime(d.moonsets, ast, 15, 23, 0, 'moonset');
      _expectTime(d.moonTransits, ast, 15, 17, 14, 'overhead');
    });

    test('Dec 23 2026: set 7:39 am, rise 3:56 pm, no overhead transit', () {
      final d = _day(12, 23, -4);
      _expectTime(d.moonsets, ast, 23, 7, 39, 'moonset');
      _expectTime(d.moonrises, ast, 23, 15, 56, 'moonrise');
      expect(d.moonTransits, isEmpty);
    });

    test('Dec 24 2026: overhead 12:21 am, set 8:40 am, rise 5:14 pm', () {
      final d = _day(12, 24, -4);
      _expectTime(d.moonTransits, ast, 24, 0, 21, 'overhead');
      _expectTime(d.moonsets, ast, 24, 8, 40, 'moonset');
      _expectTime(d.moonrises, ast, 24, 17, 14, 'moonrise');
    });

    test('Dec 31 2026: rise 1:01 am, set 11:52 am, overhead 6:32 am', () {
      final d = _day(12, 31, -4);
      _expectTime(d.moonrises, ast, 31, 1, 1, 'moonrise');
      _expectTime(d.moonsets, ast, 31, 11, 52, 'moonset');
      _expectTime(d.moonTransits, ast, 31, 6, 32, 'overhead');
    });

    test('Jun 14 2026 (DST): rise 4:20 am, set 9:11 pm, overhead 12:43 pm',
        () {
      final d = _day(6, 14, -3);
      _expectTime(d.moonrises, adt, 14, 4, 20, 'moonrise');
      _expectTime(d.moonsets, adt, 14, 21, 11, 'moonset');
      _expectTime(d.moonTransits, adt, 14, 12, 43, 'overhead');
    });

    test('Jun 28 2026 (DST): set 3:48 am, rise 8:36 pm, no overhead', () {
      final d = _day(6, 28, -3);
      _expectTime(d.moonsets, adt, 28, 3, 48, 'moonset');
      _expectTime(d.moonrises, adt, 28, 20, 36, 'moonrise');
      expect(d.moonTransits, isEmpty);
    });

    test('Jan 2 2026: set 7:27 am, rise 3:37 pm, no overhead', () {
      final d = _day(1, 2, -4);
      _expectTime(d.moonsets, ast, 2, 7, 27, 'moonset');
      _expectTime(d.moonrises, ast, 2, 15, 37, 'moonrise');
      expect(d.moonTransits, isEmpty);
    });
  });

  test('underfoot transit falls about half a lunar day from overhead',
      () {
    final d = _day(12, 31, -4);
    expect(d.moonUnderfoot, hasLength(1));
    final gap = d.moonUnderfoot.first
        .difference(d.moonTransits.first)
        .inMinutes
        .abs();
    expect(gap, inInclusiveRange(12 * 60, 13 * 60));
  });

  group('periods', () {
    test('majors last 2 h and minors 1 h, centred on the event', () {
      final d = _day(12, 31, -4);
      expect(d.periods, isNotEmpty);
      for (final p in d.periods) {
        final len = p.end.difference(p.start);
        expect(
          len,
          p.kind == SolunarKind.major
              ? const Duration(hours: 2)
              : const Duration(hours: 1),
        );
        expect(p.center.difference(p.start), p.end.difference(p.center));
      }
      for (var i = 1; i < d.periods.length; i++) {
        expect(d.periods[i].start.isBefore(d.periods[i - 1].start), isFalse);
      }
    });

    test('every period overlaps the day', () {
      for (final d in SolunarService.outlook(
        firstDay: DateTime(2026, 12, 20),
        lat: _lat,
        lon: _lon,
        utcOffset: ast,
      )) {
        for (final p in d.periods) {
          expect(p.end.isAfter(d.dayStartUtc), isTrue);
          expect(p.start.isBefore(d.dayEndUtc), isTrue);
        }
      }
    });

    test('periods near sunrise or sunset are starred', () {
      // Dec 31: overhead 6:32 am, sunrise about 7:52 am.
      final d = _day(12, 31, -4);
      final overhead = d.periods.firstWhere(
        (p) => p.cause == SolunarCause.moonOverhead,
      );
      expect(overhead.nearSunEvent, isTrue);
      final under = d.periods.firstWhere(
        (p) => p.cause == SolunarCause.moonUnderfoot,
      );
      expect(under.nearSunEvent, isFalse);
    });

    test('activeAt and nextAfter', () {
      final d = _day(12, 31, -4);
      final first = d.periods.first;
      expect(d.activeAt(first.center), same(first));
      final before = first.start.subtract(const Duration(minutes: 1));
      if (d.activeAt(before) == null) {
        expect(d.nextAfter(before), same(first));
      }
    });
  });

  group('rating', () {
    test('4 stars near new and full moon, 1 near the quarters', () {
      expect(SolunarService.starsForElongation(0), 4);
      expect(SolunarService.starsForElongation(180), 4);
      expect(SolunarService.starsForElongation(355), 4);
      expect(SolunarService.starsForElongation(90), 1);
      expect(SolunarService.starsForElongation(270), 1);
      expect(SolunarService.starsForElongation(40), 3);
      expect(SolunarService.starsForElongation(220), 3);
      expect(SolunarService.starsForElongation(60), 2);
    });

    test('full moon Dec 2026 and new moon Jun 2026 rate high', () {
      expect(_day(12, 23, -4).stars, 4);
      expect(_day(6, 14, -3).stars, 4);
      expect(_day(12, 15, -4).stars, lessThanOrEqualTo(2));
    });
  });

  test('legal hours are 30 min before sunrise to 30 min after sunset', () {
    final d = _day(12, 31, -4);
    expect(
      d.sun.sunrise!.difference(d.legalStart!),
      const Duration(minutes: 30),
    );
    expect(
      d.legalEnd!.difference(d.sun.sunset!),
      const Duration(minutes: 30),
    );
    // Sunrise about 7:52 am AST.
    _expectTime([d.sun.sunrise!], ast, 31, 7, 52, 'sunrise');
  });

  test('7-day outlook covers seven consecutive local days', () {
    final days = SolunarService.outlook(
      firstDay: DateTime(2026, 12, 29),
      lat: _lat,
      lon: _lon,
      utcOffset: ast,
    );
    expect(days, hasLength(7));
    expect(days.first.date, DateTime(2026, 12, 29));
    expect(days.last.date, DateTime(2027, 1, 4));
    for (final d in days) {
      expect(d.dayEndUtc.difference(d.dayStartUtc), const Duration(days: 1));
      expect(d.stars, inInclusiveRange(1, 4));
    }
  });

  test('works at high latitudes without throwing', () {
    for (final lat in [78.2, -77.8, 0.0]) {
      final d = SolunarService.forDay(
        year: 2026,
        month: 6,
        day: 21,
        lat: lat,
        lon: 15,
        utcOffset: Duration.zero,
      );
      expect(d.stars, inInclusiveRange(1, 4));
    }
  });

  test('sunrise and sunset use the local date east of UTC+12', () {
    // Auckland, UTC+13 in December. Local noon is the previous UTC date.
    final d = SolunarService.forDay(
      year: 2026,
      month: 12,
      day: 31,
      lat: -36.85,
      lon: 174.76,
      utcOffset: const Duration(hours: 13),
    );
    final rise = d.toLocal(d.sun.sunrise!);
    final set = d.toLocal(d.sun.sunset!);
    expect([rise.month, rise.day], [12, 31]);
    expect([set.month, set.day], [12, 31]);
    expect(rise.hour, inInclusiveRange(5, 7));
  });

  test('sunrise and sunset use the local date west of UTC-11', () {
    final d = SolunarService.forDay(
      year: 2026,
      month: 12,
      day: 31,
      lat: 1.87,
      lon: -157.4,
      utcOffset: const Duration(hours: -12),
    );
    final rise = d.toLocal(d.sun.sunrise!);
    expect([rise.month, rise.day], [12, 31]);
  });

  test('days follow daylight saving when the location shares the phone zone',
      () {
    final device = DateTime.now().timeZoneOffset;
    // Only meaningful where the phone observes daylight saving.
    final winter = DateTime(2026, 1, 15).timeZoneOffset;
    final summer = DateTime(2026, 7, 15).timeZoneOffset;
    if (winter == summer) return;
    // Find the spring-forward day in the phone zone.
    DateTime? spring;
    for (var i = 0; i < 366; i++) {
      final day = DateTime(2026, 1, 1 + i);
      final next = DateTime(2026, 1, 2 + i);
      if (next.toUtc().difference(day.toUtc()) == const Duration(hours: 23)) {
        spring = day;
      }
    }
    if (spring == null) return;
    final d = SolunarService.forDay(
      year: spring.year,
      month: spring.month,
      day: spring.day,
      lat: _lat,
      lon: _lon,
      utcOffset: device,
    );
    expect(d.followsDeviceZone, isTrue);
    expect(d.dayStartUtc, spring.toUtc());
    expect(
      d.dayEndUtc.difference(d.dayStartUtc),
      const Duration(hours: 23),
    );
    // A time after the change is shown on the new offset.
    final after = d.dayEndUtc.subtract(const Duration(minutes: 30));
    expect(d.toLocal(after).hour, 23);
  });
}
