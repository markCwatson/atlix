import 'package:atlix/services/trip_plan_link.dart';
import 'package:atlix/widgets/backcountry/trip_plan_sheet.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final full = TripPlan(
    latitude: 44.64876,
    longitude: -63.57524,
    title: 'Cape Split loop',
    expectedReturn: DateTime.utc(2026, 12, 12, 22, 30),
    notes: 'Parking at the main lot. 2 people.',
    emergencyNote: 'Call RCMP if not back by 8 pm',
  );

  group('encode', () {
    test('builds the static markcwatson.dev URL with v=1 first', () {
      final uri = TripPlanLink.encode(full);
      expect(uri.scheme, 'https');
      expect(uri.host, 'markcwatson.dev');
      expect(uri.path, '/atlix/trip');
      expect(
        uri.toString(),
        startsWith('https://markcwatson.dev/atlix/trip?v=1&'),
      );
      expect(uri.queryParameters, {
        'v': '1',
        'lat': '44.64876',
        'lng': '-63.57524',
        'title': 'Cape Split loop',
        'ret': '2026-12-12T22:30Z',
        'notes': 'Parking at the main lot. 2 people.',
        'emerg': 'Call RCMP if not back by 8 pm',
      });
    });

    test('omits empty / whitespace optional fields', () {
      final uri = TripPlanLink.encode(
        const TripPlan(latitude: 1, longitude: 2, title: '  ', notes: ''),
      );
      expect(uri.queryParameters.keys, ['v', 'lat', 'lng']);
    });

    test('rounds coordinates to 5 dp and converts return time to UTC', () {
      final local = DateTime(2026, 7, 1, 18, 45, 59);
      final uri = TripPlanLink.encode(
        TripPlan(
          latitude: 1.234567891,
          longitude: -2.000004,
          expectedReturn: local,
        ),
      );
      expect(uri.queryParameters['lat'], '1.23457');
      expect(uri.queryParameters['lng'], '-2.00000');
      expect(
        uri.queryParameters['ret'],
        TripPlanLink.formatReturn(local.toUtc()),
      );
      expect(uri.queryParameters['ret'], endsWith('Z'));
    });

    test('caps long fields by characters without splitting emoji', () {
      final title = '🏕️' * 100;
      final uri = TripPlanLink.encode(
        TripPlan(latitude: 0, longitude: 0, title: title, notes: 'x' * 900),
      );
      final back = TripPlanLink.decode(uri);
      expect(
        back.title!.runes.length,
        lessThanOrEqualTo(TripPlanLink.maxTitle),
      );
      expect(back.notes!.length, TripPlanLink.maxNotes);
      // Still valid UTF-16 (no lone surrogate).
      expect(() => Uri.encodeComponent(back.title!), returnsNormally);
    });

    test('rejects out-of-range coordinates', () {
      expect(
        () => TripPlanLink.encode(const TripPlan(latitude: 91, longitude: 0)),
        throwsFormatException,
      );
      expect(
        () => TripPlanLink.encode(
          const TripPlan(latitude: 0, longitude: double.nan),
        ),
        throwsFormatException,
      );
    });
  });

  group('decode', () {
    test('roundtrip of a full plan', () {
      expect(TripPlanLink.decode(TripPlanLink.encode(full)), full);
    });

    test('roundtrip with special characters', () {
      final plan = TripPlan(
        latitude: -33.86882,
        longitude: 151.20929,
        title: 'Lac-Mégantic & "Bear" #2 / 100% ?=+',
        notes: 'Line one\nLine two — émojis 🐻🔥, a&b=c',
        emergencyNote: '+1 (902) 555-0100',
        expectedReturn: DateTime.utc(2027, 1, 2, 3, 4),
      );
      final uri = TripPlanLink.encode(plan);
      expect(TripPlanLink.decode(Uri.parse(uri.toString())), plan);
    });

    test('accepts a trailing slash and ignores unknown params', () {
      final p = TripPlanLink.tryDecode(
        'https://markcwatson.dev/atlix/trip/?v=1&lat=10&lng=20&foo=bar',
      );
      expect(p, const TripPlan(latitude: 10, longitude: 20));
    });

    test('invalid links return null from tryDecode', () {
      for (final bad in [
        '',
        'not a url',
        'https://evil.example/atlix/trip?v=1&lat=1&lng=2',
        'https://markcwatson.dev/atlix/pin?v=1&lat=1&lng=2',
        'https://markcwatson.dev/atlix/trip?lat=1&lng=2',
        'https://markcwatson.dev/atlix/trip?v=2&lat=1&lng=2',
        'https://markcwatson.dev/atlix/trip?v=1&lat=1',
        'https://markcwatson.dev/atlix/trip?v=1&lat=abc&lng=2',
        'https://markcwatson.dev/atlix/trip?v=1&lat=95&lng=2',
        'https://markcwatson.dev/atlix/trip?v=1&lat=1&lng=-181',
        'https://markcwatson.dev/atlix/trip?v=1&lat=1&lng=2&ret=tomorrow',
      ]) {
        expect(TripPlanLink.tryDecode(bad), isNull, reason: bad);
      }
    });

    test('decode throws FormatException for a bad version', () {
      expect(
        () => TripPlanLink.decode(
          Uri.parse('https://markcwatson.dev/atlix/trip?v=9&lat=1&lng=2'),
        ),
        throwsFormatException,
      );
    });
  });

  test('share text has title, trailhead, return and the link', () {
    final link = TripPlanLink.encode(full);
    final text = TripPlanSheet.shareText(
      full,
      link,
      returnLabel: 'Dec 12, 6:30 PM',
    );
    expect(text, contains('Trip plan: Cape Split loop'));
    expect(text, contains('44.64876, -63.57524'));
    expect(text, contains('Expected back: Dec 12, 6:30 PM'));
    expect(text.trim().split('\n').last, link.toString());
  });
}
