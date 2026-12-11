import 'package:xml/xml.dart';

import '../../models/gpx_route.dart';
import '../../models/hike_track.dart';

/// Writes GPX 1.1 documents for imported routes and recorded hikes.
class GpxWriter {
  static const _ns = 'http://www.topografix.com/GPX/1/1';
  static const _schema =
      'http://www.topografix.com/GPX/1/1 '
      'http://www.topografix.com/GPX/1/1/gpx.xsd';

  const GpxWriter._();

  /// An imported route as a `<trk>` with one `<trkseg>` per segment, plus
  /// its waypoints.
  static String route(GpxRoute route) => _document(
    name: route.name,
    description: route.description,
    time: route.importedAt,
    waypoints: route.waypoints,
    trackName: route.name,
    segments: [
      for (final s in route.segments)
        [for (final p in s) (p.lat, p.lon, p.elevationMeters, p.time)],
    ],
  );

  /// A recorded hike as a single-segment `<trk>` with elevation and time.
  static String hike(HikeTrack track) => _document(
    name: track.name,
    description: null,
    time: track.startTime,
    waypoints: const [],
    trackName: track.name,
    segments: [
      [
        for (final p in track.points)
          (p.lat, p.lon, p.altitudeMeters, p.timestamp),
      ],
    ],
  );

  /// A safe `.gpx` file name for [name] (letters, digits, `-`, `_`, `.`).
  static String fileNameFor(String name) {
    var base = name
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^[._]+|[._]+$'), '');
    if (base.length > 60) base = base.substring(0, 60);
    if (base.isEmpty) base = 'route';
    return '$base.gpx';
  }

  static String _document({
    required String name,
    required String? description,
    required DateTime time,
    required List<GpxWaypoint> waypoints,
    required String trackName,
    required List<List<(double, double, double?, DateTime?)>> segments,
  }) {
    final b = XmlBuilder();
    b.processing('xml', 'version="1.0" encoding="UTF-8"');
    b.element(
      'gpx',
      attributes: {
        'version': '1.1',
        'creator': 'Atlix',
        'xmlns': _ns,
        'xmlns:xsi': 'http://www.w3.org/2001/XMLSchema-instance',
        'xsi:schemaLocation': _schema,
      },
      nest: () {
        b.element(
          'metadata',
          nest: () {
            b.element('name', nest: name);
            if (description != null) b.element('desc', nest: description);
            b.element('time', nest: _iso(time));
          },
        );
        // GPX 1.1 schema order: metadata, wpt*, rte*, trk*.
        for (final w in waypoints) {
          b.element(
            'wpt',
            attributes: _latLonAttrs(w.lat, w.lon),
            nest: () {
              if (w.elevationMeters != null) {
                b.element('ele', nest: _num(w.elevationMeters!, 2));
              }
              if (w.time != null) b.element('time', nest: _iso(w.time!));
              if (w.name != null) b.element('name', nest: w.name!);
              if (w.description != null) {
                b.element('desc', nest: w.description!);
              }
            },
          );
        }
        b.element(
          'trk',
          nest: () {
            b.element('name', nest: trackName);
            for (final seg in segments) {
              b.element(
                'trkseg',
                nest: () {
                  for (final (lat, lon, ele, t) in seg) {
                    b.element(
                      'trkpt',
                      attributes: _latLonAttrs(lat, lon),
                      nest: () {
                        if (ele != null) b.element('ele', nest: _num(ele, 2));
                        if (t != null) b.element('time', nest: _iso(t));
                      },
                    );
                  }
                },
              );
            }
          },
        );
      },
    );
    return b.buildDocument().toXmlString(pretty: true, indent: '  ');
  }

  static Map<String, String> _latLonAttrs(double lat, double lon) => {
    'lat': _num(lat, 7),
    'lon': _num(lon, 7),
  };

  /// Fixed-point decimal (never exponent form, which xsd:decimal rejects),
  /// with trailing zeros trimmed.
  static String _num(double v, int digits) {
    var s = v.toStringAsFixed(digits);
    if (s.contains('.')) {
      s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    }
    return s == '-0' ? '0' : s;
  }

  static String _iso(DateTime t) => t.toUtc().toIso8601String();
}
