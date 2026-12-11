import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/services/gpx/gpx_parser.dart';

const _gpx11 = '''<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="Test" xmlns="http://www.topografix.com/GPX/1/1">
  <metadata><name>Ridge Loop</name><desc>Nice loop</desc></metadata>
  <wpt lat="45.10" lon="-63.10"><ele>120.5</ele><name>Spring</name><desc>Water</desc></wpt>
  <trk>
    <name>Track name</name>
    <trkseg>
      <trkpt lat="45.0" lon="-63.0"><ele>100</ele><time>2024-06-01T10:00:00Z</time></trkpt>
      <trkpt lat="45.001" lon="-63.0"><ele>110</ele><time>2024-06-01T10:01:00Z</time></trkpt>
    </trkseg>
    <trkseg>
      <trkpt lat="45.002" lon="-63.0"><ele>105</ele></trkpt>
      <trkpt lat="45.003" lon="-63.0"/>
    </trkseg>
  </trk>
</gpx>''';

void main() {
  group('GpxParser', () {
    test('parses GPX 1.1 tracks, segments, waypoints and metadata', () {
      final r = GpxParser.parse(_gpx11, id: 'x');
      expect(r.id, 'x');
      expect(r.name, 'Ridge Loop');
      expect(r.description, 'Nice loop');
      expect(r.segments, hasLength(2));
      expect(r.segments[0], hasLength(2));
      expect(r.segments[0][0].elevationMeters, 100);
      expect(r.segments[0][0].time, DateTime.utc(2024, 6, 1, 10));
      expect(r.segments[1][1].elevationMeters, isNull);
      expect(r.segments[1][1].time, isNull);
      expect(r.pointCount, 4);
      expect(r.waypoints.single.name, 'Spring');
      expect(r.waypoints.single.description, 'Water');
      expect(r.waypoints.single.elevationMeters, 120.5);
    });

    test('parses GPX 1.0 routes with the name on <gpx>', () {
      const src =
          '''<gpx version="1.0" xmlns="http://www.topografix.com/GPX/1/0">
        <name>Old file</name>
        <rte><name>Rte</name>
          <rtept lat="10" lon="20"><ele>5</ele></rtept>
          <rtept lat="10.01" lon="20.01"><ele>7</ele></rtept>
        </rte></gpx>''';
      final r = GpxParser.parse(src);
      expect(r.name, 'Old file');
      expect(r.segments.single.map((p) => p.lat), [10, 10.01]);
    });

    test('works with prefixed and missing namespaces', () {
      const prefixed = '''<g:gpx xmlns:g="http://www.topografix.com/GPX/1/1">
        <g:trk><g:trkseg><g:trkpt lat="1" lon="2"/><g:trkpt lat="1.1" lon="2"/></g:trkseg></g:trk>
        </g:gpx>''';
      const bare =
          '<gpx><trk><trkseg><trkpt lat="1" lon="2"/></trkseg></trk></gpx>';
      expect(GpxParser.parse(prefixed).pointCount, 2);
      expect(GpxParser.parse(bare).pointCount, 1);
    });

    test('name falls back to track name, then file name, then default', () {
      const noMeta =
          '<gpx><trk><name>T1</name><trkseg><trkpt lat="1" lon="2"/></trkseg></trk></gpx>';
      const noNames =
          '<gpx><trk><trkseg><trkpt lat="1" lon="2"/></trkseg></trk></gpx>';
      expect(GpxParser.parse(noMeta, fallbackName: 'file').name, 'T1');
      expect(GpxParser.parse(noNames, fallbackName: 'file').name, 'file');
      expect(
        GpxParser.parse(noNames, fallbackName: '  ').name,
        'Imported route',
      );
    });

    test('skips points with bad coordinates and ignores bad ele/time', () {
      const src = '''<gpx><trk><trkseg>
        <trkpt lat="abc" lon="2"/>
        <trkpt lon="2"/>
        <trkpt lat="91" lon="2"/>
        <trkpt lat="1" lon="2"><ele>high</ele><time>yesterday</time></trkpt>
        </trkseg><trkseg/></trk></gpx>''';
      final r = GpxParser.parse(src);
      expect(r.segments, hasLength(1));
      expect(r.segments.single.single.elevationMeters, isNull);
      expect(r.segments.single.single.time, isNull);
    });

    test('handles a BOM and surrounding whitespace', () {
      final r = GpxParser.parse(
        '\uFEFF  <gpx><rte><rtept lat="1" lon="2"/></rte></gpx>\n',
      );
      expect(r.pointCount, 1);
    });

    test('rejects empty, invalid, non-GPX and line-less files', () {
      Matcher msg(String s) => isA<GpxFormatException>().having(
        (e) => e.message,
        'message',
        contains(s),
      );
      expect(() => GpxParser.parse(''), throwsA(msg('empty')));
      expect(() => GpxParser.parse('  \n'), throwsA(msg('empty')));
      expect(
        () => GpxParser.parse('<gpx><trk>'),
        throwsA(msg('not valid GPX')),
      );
      expect(() => GpxParser.parse('<kml/>'), throwsA(msg('not a GPX')));
      expect(() => GpxParser.parse('<gpx></gpx>'), throwsA(msg('No track')));
      expect(
        () => GpxParser.parse('<gpx><wpt lat="1" lon="2"/></gpx>'),
        throwsA(msg('only has waypoints')),
      );
    });
  });
}
