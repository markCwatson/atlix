import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:atlix/services/gpx/kmz_writer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

const _stand = KmzWaypoint(
  name: 'North <stand> & ridge',
  lat: 44.6488,
  lon: -63.5752,
  typeId: 'stand',
  typeLabel: 'Stand',
  colorRgb: 0xEF6C00,
  note: 'Good evening spot',
  folder: 'North woods',
  tags: ['rut', 'oak'],
);

const _cam = KmzWaypoint(
  name: 'Cam 1',
  lat: 44.65,
  lon: -63.58,
  typeId: 'trail_camera',
  typeLabel: 'Trail Camera',
  colorRgb: 0x2E7D32,
);

void main() {
  test('KML has placemarks with names, descriptions, styles and points', () {
    final kml = KmzWriter.kml(
      name: 'Atlix export',
      waypoints: const [_stand, _cam],
      icons: const {'stand_ef6c00': 'files/stand_ef6c00.png'},
    );
    final doc = XmlDocument.parse(kml);
    expect(doc.rootElement.name.local, 'kml');
    final placemarks = doc.findAllElements('Placemark').toList();
    expect(placemarks, hasLength(2));
    final stand = placemarks.first;
    expect(stand.getElement('name')!.innerText, 'North <stand> & ridge');
    // Names are escaped (the document parses and decodes back correctly).
    final desc = stand.getElement('description')!.innerText;
    expect(desc, contains('Type: Stand'));
    expect(desc, contains('Good evening spot'));
    expect(desc, contains('Folder: North woods'));
    expect(desc, contains('Tags: rut, oak'));
    expect(stand.getElement('styleUrl')!.innerText, '#wp_stand_ef6c00');
    expect(
      stand.findAllElements('coordinates').first.innerText.trim(),
      '-63.5752,44.6488,0',
    );

    final styles = {
      for (final s in doc.findAllElements('Style')) s.getAttribute('id'): s,
    };
    expect(
      styles['wp_stand_ef6c00']!.findAllElements('href').first.innerText,
      'files/stand_ef6c00.png',
    );
    // No PNG for the camera: plain pin tinted with its colour (aabbggrr).
    final camStyle = styles['wp_trail_camera_2e7d32']!;
    expect(
      camStyle.findAllElements('href').first.innerText,
      contains('maps.google.com'),
    );
    expect(
      camStyle.findAllElements('color').first.innerText,
      'ff327d2e',
    );

    // Folder grouping.
    final folders = doc.findAllElements('Folder').toList();
    expect(
      folders.map((f) => f.getElement('name')!.innerText),
      containsAll(['Waypoints', 'North woods']),
    );
  });

  test('tracks and routes become line placemarks, multi-segment too', () {
    final kml = KmzWriter.kml(
      name: 'Lines',
      tracks: const [
        KmzLine(
          name: 'Morning hike',
          colorRgb: 0x00B8D4,
          segments: [
            [(-63.5, 44.6, 10.0), (-63.51, 44.61, 12.0)],
          ],
        ),
      ],
      routes: const [
        KmzLine(
          name: 'Walk in',
          segments: [
            [(-63.5, 44.6, null), (-63.51, 44.61, null)],
            [(-63.52, 44.62, null), (-63.53, 44.63, null)],
          ],
          waypoints: [_cam],
        ),
      ],
    );
    final doc = XmlDocument.parse(kml);
    final folders = {
      for (final f in doc.findAllElements('Folder'))
        f.getElement('name')!.innerText: f,
    };
    expect(folders.keys, containsAll(['Tracks', 'Routes']));
    final track = folders['Tracks']!.findAllElements('Placemark').first;
    expect(track.getElement('name')!.innerText, 'Morning hike');
    expect(track.findAllElements('LineString'), hasLength(1));
    expect(
      track.findAllElements('coordinates').first.innerText.trim(),
      '-63.5,44.6,10 -63.51,44.61,12',
    );
    final routeFolder = folders['Routes']!;
    final route = routeFolder.findAllElements('Placemark').first;
    expect(route.findAllElements('MultiGeometry'), hasLength(1));
    expect(route.findAllElements('LineString'), hasLength(2));
    // Route waypoints are written as placemarks too.
    expect(
      routeFolder
          .findAllElements('Placemark')
          .map((p) => p.getElement('name')!.innerText),
      contains('Cam 1'),
    );
    final lineStyles = doc
        .findAllElements('Style')
        .where((s) => s.getAttribute('id')!.startsWith('line'))
        .toList();
    expect(lineStyles, hasLength(2));
    expect(
      lineStyles.first.findAllElements('color').first.innerText,
      'ffd4b800',
    );
  });

  test('KMZ is a zip with doc.kml and icon PNGs', () {
    final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]);
    final bytes = KmzWriter.kmz(
      name: 'Atlix export',
      waypoints: const [_stand, _cam],
      iconPngs: {'stand_ef6c00': png},
    );
    expect(bytes.sublist(0, 2), [0x50, 0x4B]);
    final zip = ZipDecoder().decodeBytes(bytes);
    final names = zip.files.map((f) => f.name).toList();
    expect(names, containsAll(['doc.kml', 'files/stand_ef6c00.png']));
    final doc = zip.files.firstWhere((f) => f.name == 'doc.kml');
    final text = utf8.decode(doc.content as List<int>);
    expect(text, contains('<kml'));
    expect(text, contains('files/stand_ef6c00.png'));
    final icon = zip.files.firstWhere(
      (f) => f.name == 'files/stand_ef6c00.png',
    );
    expect(icon.content, png);
  });

  test('file names are safe', () {
    expect(KmzWriter.fileNameFor('North stand / ridge'), 'North_stand_ridge.kmz');
    expect(KmzWriter.fileNameFor('   '), 'atlix.kmz');
  });

  test('names and notes are XML escaped and invalid characters dropped', () {
    final kml = KmzWriter.kml(
      name: 'Tom & Jerry <trip>',
      waypoints: const [
        KmzWaypoint(
          name: 'A & B <c> "d" \u0001\u0000',
          lat: 44.6,
          lon: -63.5,
          typeId: 'stand',
          typeLabel: 'Stand',
          colorRgb: 0xEF6C00,
          note: 'line1\nline2 \u0008 end \uFFFE',
          folder: 'F<&>',
        ),
      ],
      routes: const [
        KmzLine(
          name: 'R & R',
          description: 'desc <x>',
          segments: [
            [(-63.5, 44.6, null), (-63.51, 44.61, null)],
          ],
        ),
      ],
    );
    expect(kml, contains('Tom &amp; Jerry &lt;trip>'));
    expect(kml, contains('A &amp; B &lt;c> "d"'));
    expect(kml, contains('F&lt;&amp;>'));
    expect(kml, contains('R &amp; R'));
    expect(kml, contains('desc &lt;x>'));
    expect(kml.contains('\u0000'), isFalse);
    expect(kml.contains('\u0001'), isFalse);
    expect(kml.contains('\u0008'), isFalse);
    expect(kml.contains('\uFFFE'), isFalse);
    // Parses as well-formed XML.
    final doc = XmlDocument.parse(kml);
    expect(doc.findAllElements('Placemark'), hasLength(2));
  });

  test('xmlSafe keeps emoji and whitespace', () {
    expect(KmzWriter.xmlSafe('🦌 a\tb\nc'), '🦌 a\tb\nc');
    expect(KmzWriter.xmlSafe('x\uD83Dy'), 'xy');
  });
}
