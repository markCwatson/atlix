import 'package:uuid/uuid.dart';
import 'package:xml/xml.dart';

import '../../models/gpx_route.dart';

/// Thrown when a file can't be read as a usable GPX route. [message] is
/// short and safe to show to the user.
class GpxFormatException implements Exception {
  final String message;
  const GpxFormatException(this.message);

  @override
  String toString() => 'GpxFormatException: $message';
}

/// Parses GPX 1.0 and 1.1 files into a [GpxRoute].
///
/// Elements are matched by local name, so the default GPX 1.0/1.1
/// namespaces, prefixed elements and files with no namespace all work.
/// Extensions and unknown elements are ignored. Points with a missing or
/// out-of-range lat/lon are skipped; missing `<ele>`/`<time>`/`<name>` are
/// simply left null.
class GpxParser {
  static const _uuid = Uuid();

  const GpxParser._();

  /// Parse [source] (the file's text). [fallbackName] (usually the file
  /// name without extension) is used when the file names nothing.
  static GpxRoute parse(
    String source, {
    String? fallbackName,
    String? id,
    DateTime? importedAt,
  }) {
    // Strip a UTF-8 byte-order mark and surrounding whitespace.
    final text = source.replaceFirst('\uFEFF', '').trim();
    if (text.isEmpty) {
      throw const GpxFormatException('The file is empty.');
    }

    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(text);
    } on XmlException {
      throw const GpxFormatException(
        'This file is not valid GPX (it could not be read as XML).',
      );
    }

    final root = doc.rootElement;
    if (root.name.local != 'gpx') {
      throw const GpxFormatException('This file is not a GPX file.');
    }

    final segments = <List<GpxPoint>>[];
    String? firstLineName;
    String? firstLineDesc;

    for (final trk in _children(root, 'trk')) {
      firstLineName ??= _text(trk, 'name');
      firstLineDesc ??= _text(trk, 'desc');
      for (final seg in _children(trk, 'trkseg')) {
        final pts = _points(seg, 'trkpt');
        if (pts.isNotEmpty) segments.add(pts);
      }
    }
    for (final rte in _children(root, 'rte')) {
      firstLineName ??= _text(rte, 'name');
      firstLineDesc ??= _text(rte, 'desc');
      final pts = _points(rte, 'rtept');
      if (pts.isNotEmpty) segments.add(pts);
    }

    final waypoints = <GpxWaypoint>[];
    for (final w in _children(root, 'wpt')) {
      final ll = _latLon(w);
      if (ll == null) continue;
      waypoints.add(
        GpxWaypoint(
          lat: ll.$1,
          lon: ll.$2,
          elevationMeters: _double(_text(w, 'ele')),
          time: _time(_text(w, 'time')),
          name: _text(w, 'name'),
          description: _text(w, 'desc'),
        ),
      );
    }

    if (segments.isEmpty) {
      throw GpxFormatException(
        waypoints.isEmpty
            ? 'No track or route was found in this GPX file.'
            : 'This GPX file only has waypoints. Import a file with a '
                  'track or route.',
      );
    }

    // GPX 1.1 keeps the file name in <metadata>; GPX 1.0 puts it on <gpx>.
    final metadata = _children(root, 'metadata').firstOrNull;
    final fileName =
        (metadata != null ? _text(metadata, 'name') : null) ??
        _text(root, 'name');
    final fileDesc =
        (metadata != null ? _text(metadata, 'desc') : null) ??
        _text(root, 'desc');

    final fallback = fallbackName?.trim();
    return GpxRoute(
      id: id ?? _uuid.v4(),
      name:
          fileName ??
          firstLineName ??
          ((fallback != null && fallback.isNotEmpty)
              ? fallback
              : 'Imported route'),
      description: fileDesc ?? firstLineDesc,
      segments: segments,
      waypoints: waypoints,
      importedAt: importedAt ?? DateTime.now(),
    );
  }

  static Iterable<XmlElement> _children(XmlElement parent, String local) =>
      parent.childElements.where((e) => e.name.local == local);

  static String? _text(XmlElement parent, String local) {
    final el = _children(parent, local).firstOrNull;
    if (el == null) return null;
    final t = el.innerText.trim();
    return t.isEmpty ? null : t;
  }

  static List<GpxPoint> _points(XmlElement parent, String local) {
    final out = <GpxPoint>[];
    for (final el in _children(parent, local)) {
      final ll = _latLon(el);
      if (ll == null) continue;
      out.add(
        GpxPoint(
          lat: ll.$1,
          lon: ll.$2,
          elevationMeters: _double(_text(el, 'ele')),
          time: _time(_text(el, 'time')),
        ),
      );
    }
    return out;
  }

  static (double, double)? _latLon(XmlElement el) {
    final lat = _double(el.getAttribute('lat'));
    final lon = _double(el.getAttribute('lon'));
    if (lat == null || lon == null) return null;
    if (lat < -90 || lat > 90 || lon < -180 || lon > 180) return null;
    return (lat, lon);
  }

  static double? _double(String? s) {
    if (s == null) return null;
    final v = double.tryParse(s.trim());
    return (v == null || v.isNaN || v.isInfinite) ? null : v;
  }

  static DateTime? _time(String? s) => s == null ? null : DateTime.tryParse(s);
}
