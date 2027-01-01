import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// A waypoint to write to KML.
class KmzWaypoint {
  final String name;
  final double lat;
  final double lon;
  final String typeId;
  final String typeLabel;

  /// Pin colour as 0xRRGGBB.
  final int colorRgb;
  final String? note;
  final String? folder;
  final List<String> tags;
  final DateTime? time;

  const KmzWaypoint({
    required this.name,
    required this.lat,
    required this.lon,
    required this.typeId,
    required this.typeLabel,
    required this.colorRgb,
    this.note,
    this.folder,
    this.tags = const [],
    this.time,
  });

  /// Key of the icon for this waypoint's type and colour.
  String get iconKey => '${typeId}_${colorRgb.toRadixString(16).padLeft(6, '0')}';
}

/// A track or route line: one or more segments of (lon, lat, elevation?).
class KmzLine {
  final String name;
  final String? description;

  /// 0xRRGGBB line colour.
  final int colorRgb;
  final List<List<(double, double, double?)>> segments;
  final List<KmzWaypoint> waypoints;
  final DateTime? time;

  const KmzLine({
    required this.name,
    required this.segments,
    this.description,
    this.colorRgb = 0xFF6D00,
    this.waypoints = const [],
    this.time,
  });
}

/// Writes KMZ files (zipped KML) for Google Earth.
class KmzWriter {
  const KmzWriter._();

  static const _ns = 'http://www.opengis.net/kml/2.2';

  /// Builds `doc.kml`. [icons] maps [KmzWaypoint.iconKey] to a PNG path
  /// inside the KMZ; waypoints without an icon use a plain Google Earth pin
  /// tinted with their colour.
  static String kml({
    required String name,
    List<KmzWaypoint> waypoints = const [],
    List<KmzLine> tracks = const [],
    List<KmzLine> routes = const [],
    Map<String, String> icons = const {},
  }) {
    final allWaypoints = [
      ...waypoints,
      for (final l in [...tracks, ...routes]) ...l.waypoints,
    ];
    final iconKeys = <String, KmzWaypoint>{};
    for (final w in allWaypoints) {
      iconKeys.putIfAbsent(w.iconKey, () => w);
    }

    final b = XmlBuilder();
    b.processing('xml', 'version="1.0" encoding="UTF-8"');
    b.element(
      'kml',
      attributes: {'xmlns': _ns},
      nest: () {
        b.element(
          'Document',
          nest: () {
            b.element('name', nest: xmlSafe(name));
            for (final e in iconKeys.entries) {
              _iconStyle(b, e.key, e.value, icons[e.key]);
            }
            var lineIndex = 0;
            final lineStyles = <KmzLine, String>{};
            for (final l in [...tracks, ...routes]) {
              final id = 'line${lineIndex++}';
              lineStyles[l] = id;
              b.element(
                'Style',
                attributes: {'id': id},
                nest: () {
                  b.element(
                    'LineStyle',
                    nest: () {
                      b.element('color', nest: _kmlColor(l.colorRgb));
                      b.element('width', nest: '4');
                    },
                  );
                },
              );
            }

            if (waypoints.isNotEmpty) {
              // Group by folder, keeping folder order of first appearance.
              final groups = <String, List<KmzWaypoint>>{};
              for (final w in waypoints) {
                groups.putIfAbsent(w.folder ?? '', () => []).add(w);
              }
              b.element(
                'Folder',
                nest: () {
                  b.element('name', nest: 'Waypoints');
                  for (final e in groups.entries) {
                    if (e.key.isEmpty) {
                      for (final w in e.value) {
                        _waypoint(b, w);
                      }
                    } else {
                      b.element(
                        'Folder',
                        nest: () {
                          b.element('name', nest: xmlSafe(e.key));
                          for (final w in e.value) {
                            _waypoint(b, w);
                          }
                        },
                      );
                    }
                  }
                },
              );
            }

            void lineFolder(String title, List<KmzLine> lines) {
              if (lines.isEmpty) return;
              b.element(
                'Folder',
                nest: () {
                  b.element('name', nest: xmlSafe(title));
                  for (final l in lines) {
                    _line(b, l, lineStyles[l]!);
                  }
                },
              );
            }

            lineFolder('Tracks', tracks);
            lineFolder('Routes', routes);
          },
        );
      },
    );
    return b.buildDocument().toXmlString(pretty: true, indent: '  ');
  }

  /// Zips `doc.kml` and the icon PNGs into KMZ bytes.
  static Uint8List kmz({
    required String name,
    List<KmzWaypoint> waypoints = const [],
    List<KmzLine> tracks = const [],
    List<KmzLine> routes = const [],
    Map<String, Uint8List> iconPngs = const {},
  }) {
    final icons = {
      for (final k in iconPngs.keys) k: 'files/$k.png',
    };
    final doc = kml(
      name: name,
      waypoints: waypoints,
      tracks: tracks,
      routes: routes,
      icons: icons,
    );
    final archive = Archive()
      ..addFile(ArchiveFile.bytes('doc.kml', utf8.encode(doc)));
    for (final e in iconPngs.entries) {
      archive.addFile(ArchiveFile.bytes('files/${e.key}.png', e.value));
    }
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  /// A safe `.kmz` file name for [name].
  static String fileNameFor(String name) {
    var base = name
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^[._]+|[._]+$'), '');
    if (base.length > 60) base = base.substring(0, 60);
    if (base.isEmpty) base = 'atlix';
    return '$base.kmz';
  }

  static void _iconStyle(
    XmlBuilder b,
    String key,
    KmzWaypoint w,
    String? href,
  ) {
    b.element(
      'Style',
      attributes: {'id': 'wp_$key'},
      nest: () {
        b.element(
          'IconStyle',
          nest: () {
            if (href == null) {
              b.element('color', nest: _kmlColor(w.colorRgb));
            }
            b.element('scale', nest: '1.1');
            b.element(
              'Icon',
              nest: () {
                b.element(
                  'href',
                  nest:
                      href ??
                      'http://maps.google.com/mapfiles/kml/paddle/wht-blank.png',
                );
              },
            );
            if (href != null) {
              // Pin tip sits at the bottom centre of the pin image.
              b.element(
                'hotSpot',
                attributes: {
                  'x': '0.5',
                  'y': '0',
                  'xunits': 'fraction',
                  'yunits': 'fraction',
                },
              );
            }
          },
        );
      },
    );
  }

  static void _waypoint(XmlBuilder b, KmzWaypoint w) {
    b.element(
      'Placemark',
      nest: () {
        b.element('name', nest: xmlSafe(w.name));
        final desc = descriptionFor(w);
        if (desc.isNotEmpty) b.element('description', nest: xmlSafe(desc));
        if (w.time != null) {
          b.element(
            'TimeStamp',
            nest: () {
              b.element('when', nest: w.time!.toUtc().toIso8601String());
            },
          );
        }
        b.element('styleUrl', nest: '#wp_${w.iconKey}');
        b.element(
          'Point',
          nest: () {
            b.element(
              'coordinates',
              nest: '${_num(w.lon)},${_num(w.lat)},0',
            );
          },
        );
      },
    );
  }

  /// Description text: type, note, folder and tags.
  static String descriptionFor(KmzWaypoint w) {
    final lines = <String>['Type: ${w.typeLabel}'];
    final note = w.note?.trim();
    if (note != null && note.isNotEmpty) lines.add(note);
    if (w.folder != null && w.folder!.isNotEmpty) {
      lines.add('Folder: ${w.folder}');
    }
    if (w.tags.isNotEmpty) lines.add('Tags: ${w.tags.join(', ')}');
    return lines.join('\n');
  }

  static void _line(XmlBuilder b, KmzLine l, String styleId) {
    b.element(
      'Placemark',
      nest: () {
        b.element('name', nest: xmlSafe(l.name));
        if (l.description != null && l.description!.isNotEmpty) {
          b.element('description', nest: xmlSafe(l.description!));
        }
        if (l.time != null) {
          b.element(
            'TimeStamp',
            nest: () {
              b.element('when', nest: l.time!.toUtc().toIso8601String());
            },
          );
        }
        b.element('styleUrl', nest: '#$styleId');
        final segs = l.segments.where((s) => s.isNotEmpty).toList();
        final hasEle = segs.any((s) => s.any((p) => p.$3 != null));
        void lineString(List<(double, double, double?)> s) {
          b.element(
            'LineString',
            nest: () {
              b.element('tessellate', nest: '1');
              if (hasEle) b.element('altitudeMode', nest: 'clampToGround');
              b.element(
                'coordinates',
                nest: s
                    .map((p) => '${_num(p.$1)},${_num(p.$2)},${_num(p.$3 ?? 0)}')
                    .join(' '),
              );
            },
          );
        }

        if (segs.length == 1) {
          lineString(segs.first);
        } else {
          b.element(
            'MultiGeometry',
            nest: () {
              for (final s in segs) {
                lineString(s);
              }
            },
          );
        }
      },
    );
    for (final w in l.waypoints) {
      _waypoint(b, w);
    }
  }

  /// KML colour: aabbggrr, fully opaque.
  static String _kmlColor(int rgb) {
    String h(int v) => v.toRadixString(16).padLeft(2, '0');
    final r = (rgb >> 16) & 0xff;
    final g = (rgb >> 8) & 0xff;
    final bl = rgb & 0xff;
    return 'ff${h(bl)}${h(g)}${h(r)}';
  }

  /// Drops characters that XML 1.0 does not allow (control characters
  /// other than tab, newline and carriage return, U+FFFE, U+FFFF and lone
  /// surrogates), so names or notes pasted from elsewhere can't make an
  /// invalid KML file.
  static String xmlSafe(String s) {
    final out = StringBuffer();
    final units = s.codeUnits;
    for (var i = 0; i < units.length; i++) {
      final c = units[i];
      if (c < 0x20 && c != 0x9 && c != 0xA && c != 0xD) continue;
      if (c == 0xFFFE || c == 0xFFFF) continue;
      if (c >= 0xD800 && c <= 0xDBFF) {
        final next = i + 1 < units.length ? units[i + 1] : 0;
        if (next >= 0xDC00 && next <= 0xDFFF) {
          out.writeCharCode(c);
          out.writeCharCode(next);
          i++;
        }
        continue;
      }
      if (c >= 0xDC00 && c <= 0xDFFF) continue;
      out.writeCharCode(c);
    }
    return out.toString();
  }

  static String _num(double v) {
    var s = v.toStringAsFixed(7);
    if (s.contains('.')) {
      s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    }
    return s == '-0' ? '0' : s;
  }
}
