import 'package:atlix/services/sun_moon_calc.dart';
import 'package:flutter_test/flutter_test.dart';

/// Minutes between [actual] and the expected UTC wall-clock time.
double minutesOff(DateTime? actual, DateTime expected) {
  expect(actual, isNotNull);
  return actual!.difference(expected).inSeconds.abs() / 60;
}

void main() {
  group('sun times', () {
    test('London, June solstice (sunrise ~03:43, sunset ~20:21 UTC)', () {
      final t = SunMoonCalc.sunTimes(DateTime(2024, 6, 21), 51.5074, -0.1278);
      expect(
        minutesOff(t.sunrise, DateTime.utc(2024, 6, 21, 3, 43)),
        lessThan(4),
      );
      expect(
        minutesOff(t.sunset, DateTime.utc(2024, 6, 21, 20, 21)),
        lessThan(4),
      );
      expect(t.polar, isNull);
      expect(t.dayLength!.inMinutes, closeTo(16 * 60 + 38, 6));
    });

    test('London, December solstice (sunrise ~08:04, sunset ~15:54 UTC)', () {
      final t = SunMoonCalc.sunTimes(DateTime(2024, 12, 21), 51.5074, -0.1278);
      expect(
        minutesOff(t.sunrise, DateTime.utc(2024, 12, 21, 8, 4)),
        lessThan(4),
      );
      expect(
        minutesOff(t.sunset, DateTime.utc(2024, 12, 21, 15, 54)),
        lessThan(4),
      );
      // Civil twilight ~07:25 / ~16:33 UTC.
      expect(
        minutesOff(t.civilDawn, DateTime.utc(2024, 12, 21, 7, 25)),
        lessThan(5),
      );
      expect(
        minutesOff(t.civilDusk, DateTime.utc(2024, 12, 21, 16, 33)),
        lessThan(5),
      );
    });

    test('events are in order and golden hour sits inside daylight', () {
      final t = SunMoonCalc.sunTimes(DateTime(2026, 9, 1), 44.6488, -63.5752);
      expect(t.civilDawn!.isBefore(t.sunrise!), isTrue);
      expect(t.sunrise!.isBefore(t.goldenHourMorningEnd!), isTrue);
      expect(t.goldenHourMorningEnd!.isBefore(t.solarNoon), isTrue);
      expect(t.solarNoon.isBefore(t.goldenHourEveningStart!), isTrue);
      expect(t.goldenHourEveningStart!.isBefore(t.sunset!), isTrue);
      expect(t.sunset!.isBefore(t.civilDusk!), isTrue);
      expect(t.goldenHourMorningStart, t.sunrise);
      expect(t.goldenHourEveningEnd, t.sunset);
      // Halifax (UTC-3 in September): solar noon is around 16:20 UTC.
      expect(t.solarNoon.hour, anyOf(16, 15));
    });

    test('equator at the equinox has ~12 h of daylight', () {
      final t = SunMoonCalc.sunTimes(DateTime(2025, 3, 20), 0, 0);
      expect(t.dayLength!.inMinutes, closeTo(12 * 60 + 7, 4));
    });

    test('result does not depend on the time of day passed in', () {
      final a = SunMoonCalc.sunTimes(
        DateTime(2026, 7, 4, 0, 1),
        39.74,
        -104.99,
      );
      final b = SunMoonCalc.sunTimes(
        DateTime(2026, 7, 4, 23, 59),
        39.74,
        -104.99,
      );
      expect(a.sunrise, b.sunrise);
      expect(a.sunset, b.sunset);
    });

    test('far west longitude still returns that calendar day', () {
      final t = SunMoonCalc.sunTimes(
        DateTime(2026, 7, 4),
        61.2,
        -149.9,
      ); // Anchorage
      // Local solar noon ~ 22:00 UTC on 4 July.
      expect(t.solarNoon.day, 4);
      expect(t.solarNoon.hour, inInclusiveRange(21, 22));
    });

    test('Tromsø polar night: no sunrise but civil twilight exists', () {
      final t = SunMoonCalc.sunTimes(DateTime(2026, 12, 21), 69.6496, 18.9560);
      expect(t.polar, PolarCondition.polarNight);
      expect(t.sunrise, isNull);
      expect(t.sunset, isNull);
      expect(t.goldenHourMorningEnd, isNull);
      expect(t.goldenHourEveningStart, isNull);
      expect(t.civilDawn, isNotNull);
      expect(t.civilDusk, isNotNull);
    });

    test('Tromsø midnight sun: polar day, all thresholds null', () {
      final t = SunMoonCalc.sunTimes(DateTime(2026, 6, 21), 69.6496, 18.9560);
      expect(t.polar, PolarCondition.polarDay);
      expect(t.sunrise, isNull);
      expect(t.civilDawn, isNull);
      expect(t.dayLength, isNull);
    });

    test('poles never crash or produce NaN', () {
      for (final lat in [90.0, -90.0, 89.999, -89.999]) {
        for (final month in [3, 6, 9, 12]) {
          final t = SunMoonCalc.sunTimes(DateTime(2026, month, 21), lat, 0);
          expect(t.solarNoon.millisecondsSinceEpoch, isNonZero);
          for (final x in [t.sunrise, t.sunset, t.civilDawn, t.civilDusk]) {
            if (x != null) expect(x.year, 2026);
          }
        }
      }
      expect(
        SunMoonCalc.sunTimes(DateTime(2026, 6, 21), 90, 0).polar,
        PolarCondition.polarDay,
      );
      expect(
        SunMoonCalc.sunTimes(DateTime(2026, 12, 21), 90, 0).polar,
        PolarCondition.polarNight,
      );
    });

    test('high-latitude summer: sun sets but never reaches civil twilight', () {
      // Yellowknife-ish 62°N at the solstice: twilight lasts all night.
      final t = SunMoonCalc.sunTimes(DateTime(2026, 6, 21), 62.0, -114.0);
      expect(t.sunrise, isNotNull);
      expect(t.civilDawn, isNull);
      expect(t.polar, isNull);
    });
  });

  group('moon', () {
    test('full moon 2024-01-25 17:54 UTC', () {
      final m = SunMoonCalc.moon(DateTime.utc(2024, 1, 25, 17, 54));
      expect(m.illumination, greaterThan(0.98));
      expect(m.cycle, closeTo(0.5, 0.02));
      expect(m.phase, MoonPhase.fullMoon);
      expect(m.illuminationPercent, greaterThanOrEqualTo(98));
    });

    test('new moon 2024-01-11 11:57 UTC', () {
      final m = SunMoonCalc.moon(DateTime.utc(2024, 1, 11, 11, 57));
      expect(m.illumination, lessThan(0.02));
      expect(m.phase, MoonPhase.newMoon);
    });

    test('first quarter 2024-01-18 03:53 UTC is half lit and waxing', () {
      final m = SunMoonCalc.moon(DateTime.utc(2024, 1, 18, 3, 53));
      expect(m.illumination, closeTo(0.5, 0.04));
      expect(m.cycle, closeTo(0.25, 0.02));
      expect(m.phase, MoonPhase.firstQuarter);
      expect(m.isWaxing, isTrue);
    });

    test('last quarter 2024-02-02 23:18 UTC is half lit and waning', () {
      final m = SunMoonCalc.moon(DateTime.utc(2024, 2, 2, 23, 18));
      expect(m.illumination, closeTo(0.5, 0.04));
      expect(m.phase, MoonPhase.lastQuarter);
      expect(m.isWaxing, isFalse);
    });

    test('local and UTC inputs for the same instant agree', () {
      final utc = DateTime.utc(2026, 12, 11, 12);
      expect(
        SunMoonCalc.moon(utc).cycle,
        SunMoonCalc.moon(utc.toLocal()).cycle,
      );
    });

    test('phase names cover the cycle and wrap', () {
      expect(MoonPhase.fromCycle(0), MoonPhase.newMoon);
      expect(MoonPhase.fromCycle(0.99), MoonPhase.newMoon);
      expect(MoonPhase.fromCycle(1.0), MoonPhase.newMoon);
      expect(MoonPhase.fromCycle(0.125), MoonPhase.waxingCrescent);
      expect(MoonPhase.fromCycle(0.25), MoonPhase.firstQuarter);
      expect(MoonPhase.fromCycle(0.375), MoonPhase.waxingGibbous);
      expect(MoonPhase.fromCycle(0.5), MoonPhase.fullMoon);
      expect(MoonPhase.fromCycle(0.625), MoonPhase.waningGibbous);
      expect(MoonPhase.fromCycle(0.75), MoonPhase.lastQuarter);
      expect(MoonPhase.fromCycle(0.875), MoonPhase.waningCrescent);
      expect(MoonPhase.fromCycle(-0.25), MoonPhase.lastQuarter);
    });

    test('illumination is always 0–1 over a cycle', () {
      for (var h = 0; h < 24 * 30; h += 7) {
        final m = SunMoonCalc.moon(
          DateTime.utc(2026, 1, 1).add(Duration(hours: h)),
        );
        expect(m.illumination, inInclusiveRange(0, 1));
        expect(m.cycle, inInclusiveRange(0, 1));
      }
    });
  });
}
