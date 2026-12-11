import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

import 'package:atlix/models/gpx_route.dart';
import 'package:atlix/models/hike_track.dart';
import 'package:atlix/services/gpx/gpx_parser.dart';
import 'package:atlix/services/gpx/gpx_writer.dart';

void main() {
  final route = GpxRoute(
    id: 'r1',
    name: 'Ridge & "Falls" <Loop>',
    description: 'desc',
    importedAt: DateTime.utc(2024, 6, 1),
    segments: [
      [
        GpxPoint(
          lat: 45.1234567,
          lon: -63.7654321,
          elevationMeters: 101.25,
          time: DateTime.utc(2024, 6, 1, 10),
        ),
        const GpxPoint(lat: 45.2, lon: -63.8),
      ],
      [const GpxPoint(lat: 0.00000001, lon: 179.9999999, elevationMeters: -3)],
    ],
    waypoints: const [
      GpxWaypoint(lat: 45.3, lon: -63.9, name: 'Camp', description: 'Site 4'),
    ],
  );

  group('GpxWriter', () {
    test('writes valid GPX 1.1 in schema order', () {
      final xml = GpxWriter.route(route);
      final doc = XmlDocument.parse(xml);
      final root = doc.rootElement;
      expect(root.name.local, 'gpx');
      expect(root.getAttribute('version'), '1.1');
      expect(root.getAttribute('xmlns'), 'http://www.topografix.com/GPX/1/1');
      expect(root.childElements.map((e) => e.name.local).toList(), [
        'metadata',
        'wpt',
        'trk',
      ]);
      expect(xml, isNot(contains('e-'))); // no exponent numbers
    });

    test('imported route round-trips through export and parse', () {
      final back = GpxParser.parse(GpxWriter.route(route));
      expect(back.name, route.name);
      expect(back.description, 'desc');
      expect(back.segments, hasLength(2));
      final a = back.segments[0][0];
      expect(a.lat, closeTo(45.1234567, 1e-9));
      expect(a.lon, closeTo(-63.7654321, 1e-9));
      expect(a.elevationMeters, 101.25);
      expect(a.time, DateTime.utc(2024, 6, 1, 10));
      expect(back.segments[0][1].elevationMeters, isNull);
      expect(back.segments[1][0].lat, closeTo(0, 1e-7));
      expect(back.segments[1][0].elevationMeters, -3);
      expect(back.waypoints.single.name, 'Camp');
      expect(back.waypoints.single.description, 'Site 4');
    });

    test('saved hike exports as one track segment with ele and time', () {
      final t0 = DateTime.utc(2024, 7, 4, 8);
      final hike = HikeTrack(
        id: 'h1',
        name: 'Morning hike',
        startTime: t0,
        totalDistanceMeters: 100,
        activeDurationSeconds: 60,
        elevationGainMeters: 5,
        elevationLossMeters: 0,
        points: [
          HikePoint(lat: 44.5, lon: -64.1, altitudeMeters: 50, timestamp: t0),
          HikePoint(
            lat: 44.501,
            lon: -64.1,
            altitudeMeters: 55.5,
            timestamp: t0.add(const Duration(seconds: 30)),
          ),
        ],
      );
      final back = GpxParser.parse(GpxWriter.hike(hike));
      expect(back.name, 'Morning hike');
      expect(back.segments.single, hasLength(2));
      expect(back.segments.single[1].elevationMeters, 55.5);
      expect(back.segments.single[1].time, t0.add(const Duration(seconds: 30)));
      expect(back.segments.single[1].lat, closeTo(44.501, 1e-9));
    });

    test('file names are safe', () {
      expect(GpxWriter.fileNameFor('Ridge Loop #2'), 'Ridge_Loop_2.gpx');
      expect(GpxWriter.fileNameFor('../../etc'), 'etc.gpx');
      expect(GpxWriter.fileNameFor('   '), 'route.gpx');
      expect(GpxWriter.fileNameFor('a' * 100).length, 64);
    });
  });
}
