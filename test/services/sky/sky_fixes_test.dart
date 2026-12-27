import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atlix/screens/sky/ar_compass_screen.dart';
import 'package:atlix/screens/sky/star_finder_screen.dart';
import 'package:atlix/services/sky/star_catalog_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

SkyCatalog _loadCatalog() {
  final gzBytes = File('assets/sky/sky_catalog.json.gz').readAsBytesSync();
  final raw = utf8.decode(gzip.decode(gzBytes));
  return StarCatalogService.parseJson(jsonDecode(raw) as Map<String, dynamic>);
}

void main() {
  const size = Size(393, 852);

  group('AR compass horizon ring', () {
    test('heading 90 puts E at the front centre of the ring', () {
      final layout = ArCompassRingLayout(size: size, headingDeg: 90);
      final labels = {for (final l in layout.cardinalLabelPositions()) l.text: l};
      final e = labels['E']!.position;
      expect(e.dx, closeTo(layout.center.dx, 0.01));
      expect(e.dy, lessThan(layout.center.dy));
      // S is 90 clockwise from E, so it is on the right; N on the left.
      expect(labels['S']!.position.dx, greaterThan(layout.center.dx));
      expect(labels['N']!.position.dx, lessThan(layout.center.dx));
      // W is behind the viewer, at the bottom (near side).
      final w = labels['W']!.position;
      expect(w.dx, closeTo(layout.center.dx, 0.01));
      expect(w.dy, greaterThan(layout.center.dy));
    });

    test('heading 0 puts N at the front and E to the right', () {
      final layout = ArCompassRingLayout(size: size, headingDeg: 0);
      final labels = {for (final l in layout.cardinalLabelPositions()) l.text: l};
      expect(labels['N']!.position.dx, closeTo(layout.center.dx, 0.01));
      expect(labels['N']!.position.dy, lessThan(layout.center.dy));
      expect(labels['E']!.position.dx, greaterThan(layout.center.dx));
      expect(labels['W']!.position.dx, lessThan(layout.center.dx));
    });

    test('all 8 compass-point labels are placed around the ring', () {
      for (final heading in [0.0, 37.0, 90.0, 212.5, 359.0]) {
        final layout = ArCompassRingLayout(size: size, headingDeg: heading);
        final labels = layout.cardinalLabelPositions();
        expect(labels.map((l) => l.text).toSet(),
            {'N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'});
        for (final l in labels) {
          final d = (l.position - layout.center);
          expect(d.distance, greaterThan(10));
          expect(l.position.dx, inInclusiveRange(0, size.width));
          expect(l.position.dy, inInclusiveRange(0, size.height));
        }
      }
    });

    test('ring rotates with heading', () {
      final a = ArCompassRingLayout(size: size, headingDeg: 0);
      final b = ArCompassRingLayout(size: size, headingDeg: 45);
      final neA = a.cardinalLabelPositions().firstWhere((l) => l.text == 'NE');
      final neB = b.cardinalLabelPositions().firstWhere((l) => l.text == 'NE');
      expect(neA.position.dx, greaterThan(a.center.dx));
      expect(neB.position.dx, closeTo(b.center.dx, 0.01));
      expect(neB.position.dy, lessThan(b.center.dy));
    });

    test('tilting down opens the ring ellipse', () {
      final level = ArCompassRingLayout(size: size, headingDeg: 0, pitchDeg: 0);
      final down = ArCompassRingLayout(size: size, headingDeg: 0, pitchDeg: -60);
      expect(down.radiusY / down.radiusX, greaterThan(level.radiusY / level.radiusX));
    });

    test('arc-minute readout formatting', () {
      expect(formatDegreesArcminutes(90), '090°00′');
      expect(formatDegreesArcminutes(90.5), '090°30′');
      expect(formatDegreesArcminutes(247.31), '247°19′');
      expect(formatDegreesArcminutes(12.999), '013°00′');
      expect(formatDegreesArcminutes(360), '000°00′');
    });

    test('ring painter draws the ring on a dark background (no camera)', () async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF0A0D12));
      ArCompassRingPainter(headingDeg: 90).paint(canvas, size);
      final img = await recorder.endRecording().toImage(393, 852);
      final bytes = (await img.toByteData())!;
      var lit = 0;
      for (var i = 0; i < bytes.lengthInBytes; i += 4) {
        // Count pixels brighter than the dark background.
        if (bytes.getUint8(i) + bytes.getUint8(i + 1) + bytes.getUint8(i + 2) > 120) lit++;
      }
      expect(lit, greaterThan(2000));

    });
  });

  group('Constellation names', () {
    test('use the standard IAU names', () {
      final cat = _loadCatalog();
      String nameOf(String id) =>
          cat.constellations.firstWhere((c) => c.id == id).name;
      expect(nameOf('Tau'), 'Taurus');
      expect(nameOf('Ari'), 'Aries');
      expect(nameOf('Aur'), 'Auriga');
      expect(nameOf('Ori'), 'Orion');
      expect(nameOf('Cet'), 'Cetus');
      expect(nameOf('Lep'), 'Lepus');
      expect(nameOf('Col'), 'Columba');
      expect(nameOf('Cae'), 'Caelum');
      expect(nameOf('Pic'), 'Pictor');
      expect(nameOf('UMa'), 'Ursa Major');
      final names = cat.constellations.map((c) => c.name).toSet();
      expect(names.length, 88);
      for (final english in ['Bull', 'Ram', 'Whale', 'Hare', 'Dove', 'Charioteer', 'Painter', 'Big Dipper']) {
        expect(names.contains(english), isFalse, reason: english);
      }
      expect(cat.constellations.every((c) => iauConstellationNames[c.id] == c.name), isTrue);
    });
  });

  group('Star Finder tap hit-testing', () {
    const aldebaran = SkyHitTarget(
      screenPos: Offset(200, 300),
      name: 'Aldebaran',
      subtitle: 'Star',
      magnitude: 0.85,
      azDeg: 0,
      altDeg: 0,
      labelRect: Rect.fromLTWH(208, 290, 52, 13),
    );
    const mintaka = SkyHitTarget(
      screenPos: Offset(262, 296),
      name: 'Mintaka',
      subtitle: 'Star',
      magnitude: 2.2,
      azDeg: 0,
      altDeg: 0,
      labelRect: Rect.fromLTWH(270, 286, 40, 13),
    );
    const faint = SkyHitTarget(
      screenPos: Offset(100, 100),
      name: 'HR 1',
      subtitle: 'Star',
      magnitude: 5.0,
      azDeg: 0,
      altDeg: 0,
    );
    const bright = SkyHitTarget(
      screenPos: Offset(107, 100),
      name: 'Bright',
      subtitle: 'Star',
      magnitude: 0.5,
      azDeg: 0,
      altDeg: 0,
      labelRect: Rect.fromLTWH(114, 92, 30, 12),
    );

    test('tap on the Aldebaran label selects Aldebaran, not nearby Mintaka', () {
      // Tap in the middle of the Aldebaran label text, which is closer to Mintaka's dot.
      const tap = Offset(234, 296);
      expect((mintaka.screenPos - tap).distance,
          lessThan((aldebaran.screenPos - tap).distance));
      expect(pickSkyHitTarget(tap, [aldebaran, mintaka])!.name, 'Aldebaran');
    });

    test('tap on a planet or ISS label selects that object', () {
      const jupiter = SkyHitTarget(
        screenPos: Offset(50, 400),
        name: 'Jupiter',
        subtitle: 'Planet',
        magnitude: -2.1,
        azDeg: 0,
        altDeg: 0,
        labelRect: Rect.fromLTWH(60, 393, 42, 14),
      );
      const iss = SkyHitTarget(
        screenPos: Offset(300, 500),
        name: 'ISS (ZARYA)',
        subtitle: 'Space Station',
        azDeg: 0,
        altDeg: 0,
        isIss: true,
        labelRect: Rect.fromLTWH(308, 493, 18, 13),
      );
      expect(pickSkyHitTarget(const Offset(95, 400), [jupiter, faint])!.name, 'Jupiter');
      expect(pickSkyHitTarget(const Offset(317, 499), [iss, faint])!.name, 'ISS (ZARYA)');
    });

    test('tap on a star dot selects the nearest star', () {
      expect(pickSkyHitTarget(const Offset(201, 301), [aldebaran, mintaka])!.name, 'Aldebaran');
    });

    test('when distances are close, the brighter labelled object wins', () {
      // Tap is 2 pt from the faint star and 5 pt from the bright one.
      expect(pickSkyHitTarget(const Offset(102, 100), [faint, bright])!.name, 'Bright');
    });

    test('a clearly closer faint star still wins over a distant bright one', () {
      const far = SkyHitTarget(
        screenPos: Offset(124, 100),
        name: 'Bright',
        subtitle: 'Star',
        magnitude: 0.1,
        azDeg: 0,
        altDeg: 0,
      );
      expect(pickSkyHitTarget(const Offset(100, 100), [faint, far])!.name, 'HR 1');
    });

    test('tap far from everything selects nothing', () {
      expect(pickSkyHitTarget(const Offset(380, 800), [aldebaran, mintaka, faint]), isNull);
    });
  });
}
