import 'dart:async';

import 'package:atlix/models/poi.dart';
import 'package:atlix/models/waypoint_types.dart';
import 'package:atlix/services/waypoint_link_service.dart';
import 'package:atlix/services/waypoint_share_codec.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('encode', () {
    test('builds a markcwatson.dev/atlix/pin link with all fields', () {
      final uri = WaypointShareCodec.encode(
        latitude: 44.6488,
        longitude: -63.5752,
        name: 'North Stand',
        typeId: 'tree_stand',
        note: 'By the creek',
      );
      expect(uri.scheme, 'https');
      expect(uri.host, 'markcwatson.dev');
      expect(uri.path, '/atlix/pin');
      expect(uri.queryParameters, {
        'v': '1',
        'lat': '44.6488',
        'lng': '-63.5752',
        'name': 'North Stand',
        'icon': 'tree_stand',
        'notes': 'By the creek',
      });
    });

    test('rounds coordinates to 6 decimals', () {
      final uri = WaypointShareCodec.encode(
        latitude: 44.123456789,
        longitude: -63.987654321,
      );
      expect(uri.queryParameters['lat'], '44.123457');
      expect(uri.queryParameters['lng'], '-63.987654');
    });

    test('formats whole numbers and negative zero cleanly', () {
      expect(WaypointShareCodec.formatCoordinate(45), '45');
      expect(WaypointShareCodec.formatCoordinate(-0.0000001), '0');
      expect(WaypointShareCodec.formatCoordinate(-180), '-180');
    });

    test('omits empty name and notes, keeps the icon', () {
      final uri = WaypointShareCodec.encode(
        latitude: 1,
        longitude: 2,
        name: '   ',
        note: '',
      );
      expect(uri.queryParameters.containsKey('name'), isFalse);
      expect(uri.queryParameters.containsKey('notes'), isFalse);
      expect(uri.queryParameters['icon'], WaypointTypes.defaultId);
    });

    test('unknown icon encodes as the default icon', () {
      final uri = WaypointShareCodec.encode(
        latitude: 1,
        longitude: 2,
        typeId: 'unicorn',
      );
      expect(uri.queryParameters['icon'], WaypointTypes.defaultId);
    });

    test('rejects out-of-range coordinates', () {
      expect(
        () => WaypointShareCodec.encode(latitude: 91, longitude: 0),
        throwsArgumentError,
      );
      expect(
        () => WaypointShareCodec.encode(latitude: 0, longitude: -180.5),
        throwsArgumentError,
      );
      expect(
        () => WaypointShareCodec.encode(latitude: double.nan, longitude: 0),
        throwsArgumentError,
      );
    });

    test('long notes are shortened so the link stays under the limit', () {
      final note = List.filled(
        400,
        'Big buck 🦌 & does — "trail" #3',
      ).join(' ');
      final uri = WaypointShareCodec.encode(
        latitude: 44.5,
        longitude: -63.5,
        name: 'Ridge',
        typeId: 'buck',
        note: note,
      );
      expect(uri.toString().length, lessThanOrEqualTo(1800));
      final notes = uri.queryParameters['notes']!;
      expect(notes.endsWith('…'), isTrue);
      expect(note.startsWith(notes.substring(0, notes.length - 1)), isTrue);
      // No broken surrogate pairs from cutting through an emoji.
      expect(notes.runes.every((r) => r < 0xD800 || r > 0xDFFF), isTrue);
    });

    test('very long names are capped', () {
      final uri = WaypointShareCodec.encode(
        latitude: 0,
        longitude: 0,
        name: 'x' * 300,
      );
      final name = uri.queryParameters['name']!;
      expect(name.runes.length, WaypointShareCodec.maxNameLength);
      expect(name.endsWith('…'), isTrue);
    });

    test('encodePoi uses the display name, type and note', () {
      final poi = Poi(
        id: '1',
        typeId: 'trail_camera',
        latitude: 45.1,
        longitude: -64.2,
        timestamp: DateTime(2026, 12, 11),
        note: 'Cam 2',
      );
      final parsed = WaypointShareCodec.parse(
        WaypointShareCodec.encodePoi(poi),
      )!;
      expect(parsed.name, 'Cam 2'); // displayName falls back to the note
      expect(parsed.typeId, 'trail_camera');
      expect(parsed.note, 'Cam 2');
    });
  });

  group('parse', () {
    test('round-trips special characters and emoji', () {
      const name = 'Élan\'s "Big" Stand & Co. <script>alert(1)</script> 🦌';
      const note = 'Line 1\nLine 2 — 50% chance? #tag +plus /slash =eq';
      final uri = WaypointShareCodec.encode(
        latitude: -33.865143,
        longitude: 151.2099,
        name: name,
        typeId: 'whitetail',
        note: note,
      );
      final w = WaypointShareCodec.parse(Uri.parse(uri.toString()))!;
      expect(w.latitude, -33.865143);
      expect(w.longitude, 151.2099);
      expect(w.name, name);
      expect(w.note, note);
      expect(w.typeId, 'whitetail');
      expect(w.displayName, name);
    });

    test('accepts trailing slash, www and http', () {
      for (final s in [
        'https://markcwatson.dev/atlix/pin/?lat=1&lng=2',
        'https://www.markcwatson.dev/atlix/pin?lat=1&lng=2',
        'http://markcwatson.dev/atlix/pin?lat=1&lng=2',
        'HTTPS://MarkCWatson.dev/atlix/pin?lat=1&lng=2',
      ]) {
        final w = WaypointShareCodec.parse(Uri.parse(s));
        expect(w, isNotNull, reason: s);
        expect(w!.latitude, 1);
        expect(w.longitude, 2);
      }
    });

    test('parses the atlix:// custom scheme', () {
      final w = WaypointShareCodec.parse(
        Uri.parse(
          'atlix://pin?v=1&lat=44.5&lng=-63.25&name=Camp+One&icon=camp',
        ),
      )!;
      expect(w.latitude, 44.5);
      expect(w.longitude, -63.25);
      expect(w.name, 'Camp One');
      expect(w.typeId, 'camp');
      expect(
        WaypointShareCodec.parse(Uri.parse('atlix:///pin?lat=1&lng=2')),
        isNotNull,
      );
    });

    test('toAppSchemeUri keeps the payload', () {
      final https = WaypointShareCodec.encode(
        latitude: 10,
        longitude: 20,
        name: 'A & B',
        typeId: 'bear',
      );
      final app = WaypointShareCodec.toAppSchemeUri(https);
      expect(app.toString(), startsWith('atlix://pin?'));
      final w = WaypointShareCodec.parse(app)!;
      expect(w.name, 'A & B');
      expect(w.typeId, 'bear');
    });

    test('accepts short aliases and the fragment fallback', () {
      final w = WaypointShareCodec.parse(
        Uri.parse(
          'https://markcwatson.dev/atlix/pin#lat=5&lon=6&n=Spot&i=duck&d=Pond',
        ),
      )!;
      expect(w.latitude, 5);
      expect(w.longitude, 6);
      expect(w.name, 'Spot');
      expect(w.typeId, 'duck');
      expect(w.note, 'Pond');
    });

    test('unknown or missing icon falls back to the default', () {
      final a = WaypointShareCodec.parse(
        Uri.parse('https://markcwatson.dev/atlix/pin?lat=1&lng=2&icon=dragon'),
      )!;
      final b = WaypointShareCodec.parse(
        Uri.parse('https://markcwatson.dev/atlix/pin?lat=1&lng=2'),
      )!;
      expect(a.typeId, WaypointTypes.defaultId);
      expect(b.typeId, WaypointTypes.defaultId);
      expect(b.name, isNull);
      expect(b.note, isNull);
      expect(b.displayName, 'Shared Location');
    });

    test('rejects missing or invalid coordinates', () {
      for (final s in [
        'https://markcwatson.dev/atlix/pin',
        'https://markcwatson.dev/atlix/pin?lat=45',
        'https://markcwatson.dev/atlix/pin?lng=45',
        'https://markcwatson.dev/atlix/pin?lat=abc&lng=1',
        'https://markcwatson.dev/atlix/pin?lat=90.1&lng=1',
        'https://markcwatson.dev/atlix/pin?lat=-91&lng=1',
        'https://markcwatson.dev/atlix/pin?lat=1&lng=181',
        'https://markcwatson.dev/atlix/pin?lat=NaN&lng=1',
        'https://markcwatson.dev/atlix/pin?lat=Infinity&lng=1',
        'https://markcwatson.dev/atlix/pin?lat=&lng=',
      ]) {
        expect(WaypointShareCodec.parse(Uri.parse(s)), isNull, reason: s);
      }
    });

    test('accepts boundary coordinates', () {
      final w = WaypointShareCodec.parse(
        Uri.parse('https://markcwatson.dev/atlix/pin?lat=-90&lng=180'),
      )!;
      expect(w.latitude, -90);
      expect(w.longitude, 180);
    });

    test('ignores links that are not waypoint share links', () {
      for (final s in [
        'https://markcwatson.dev/atlix/?lat=1&lng=2',
        'https://markcwatson.dev/atlix/pinx?lat=1&lng=2',
        'https://evil.example/atlix/pin?lat=1&lng=2',
        'https://markcwatson.dev.evil.example/atlix/pin?lat=1&lng=2',
        'atlix://other?lat=1&lng=2',
        'mailto:someone@example.com',
      ]) {
        expect(WaypointShareCodec.parse(Uri.parse(s)), isNull, reason: s);
      }
    });

    test('strips control characters and caps long incoming notes', () {
      final w = WaypointShareCodec.parse(
        Uri(
          scheme: 'https',
          host: 'markcwatson.dev',
          path: '/atlix/pin',
          queryParameters: {
            'lat': '1',
            'lng': '2',
            'name': '  Tab\there\u0000  ',
            'notes': 'n' * 2000,
          },
        ),
      )!;
      expect(w.name, 'Tab here');
      expect(w.note!.runes.length, WaypointShareCodec.maxNoteLength);
    });
  });

  group('shareMessage', () {
    test('includes name, note excerpt, coordinates and link', () {
      final link = WaypointShareCodec.encode(
        latitude: 44.6488,
        longitude: -63.5752,
        name: 'North Stand',
      );
      final msg = WaypointShareCodec.shareMessage(
        name: 'North Stand',
        latitude: 44.6488,
        longitude: -63.5752,
        note: 'By the creek',
        link: link,
      );
      expect(msg, 'North Stand\nBy the creek\n44.6488, -63.5752\n$link');
    });

    test('shortens the note excerpt and skips an empty note', () {
      final link = WaypointShareCodec.encode(latitude: 0, longitude: 0);
      final long = WaypointShareCodec.shareMessage(
        name: 'A',
        latitude: 0,
        longitude: 0,
        note: 'z' * 500,
        link: link,
      );
      final excerpt = long.split('\n')[1];
      expect(excerpt.runes.length, WaypointShareCodec.messageNoteLength);
      final none = WaypointShareCodec.shareMessage(
        name: 'A',
        latitude: 0,
        longitude: 0,
        note: '  ',
        link: link,
      );
      expect(none.split('\n'), ['A', '0, 0', link.toString()]);
    });
  });

  group('WaypointLinkService', () {
    test('emits only valid waypoint share links', () async {
      final controller = StreamController<Uri>();
      final service = WaypointLinkService(uriStream: controller.stream);
      final future = service.waypoints.toList();
      controller
        ..add(Uri.parse('https://markcwatson.dev/atlix/pin?lat=1&lng=2'))
        ..add(Uri.parse('https://markcwatson.dev/other'))
        ..add(Uri.parse('https://markcwatson.dev/atlix/pin?lat=999&lng=2'))
        ..add(Uri.parse('atlix://pin?lat=3&lng=4&name=X'));
      unawaited(controller.close());
      final received = await future;
      expect(received.map((w) => w.latitude), [1, 3]);
      expect(received.last.name, 'X');
    });
  });
}
