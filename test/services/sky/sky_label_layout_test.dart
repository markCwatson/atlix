import 'dart:ui';

import 'package:atlix/services/sky/sky_label_layout.dart';
import 'package:flutter_test/flutter_test.dart';

const screen = Size(393, 852);

SkyLabelRequest star(
  String id,
  Offset a, {
  double mag = 1.0,
  Size size = const Size(48, 13),
}) => SkyLabelRequest(
  id: id,
  kind: SkyLabelKind.star,
  anchor: a,
  size: size,
  markerRadius: 3,
  magnitude: mag,
);

SkyLabelRequest body(String id, Offset a, {Size size = const Size(50, 15)}) =>
    SkyLabelRequest(
      id: id,
      kind: SkyLabelKind.body,
      anchor: a,
      size: size,
      markerRadius: 5,
    );

SkyLabelRequest constellation(
  String id,
  Offset a, {
  Size size = const Size(70, 12),
}) => SkyLabelRequest(
  id: id,
  kind: SkyLabelKind.constellation,
  anchor: a,
  size: size,
  markerRadius: 0,
);

Map<Object, Rect> byId(List<PlacedSkyLabel> placed) => {
  for (final p in placed) p.request.id: p.rect,
};

void expectNoOverlaps(List<PlacedSkyLabel> placed) {
  for (var i = 0; i < placed.length; i++) {
    for (var j = i + 1; j < placed.length; j++) {
      expect(
        placed[i].rect.overlaps(placed[j].rect),
        isFalse,
        reason: '${placed[i].request.id} overlaps ${placed[j].request.id}',
      );
    }
  }
}

void expectInside(List<PlacedSkyLabel> placed, Size size) {
  for (final p in placed) {
    expect(p.rect.left, greaterThanOrEqualTo(0), reason: '${p.request.id}');
    expect(p.rect.top, greaterThanOrEqualTo(0), reason: '${p.request.id}');
    expect(
      p.rect.right,
      lessThanOrEqualTo(size.width),
      reason: '${p.request.id}',
    );
    expect(
      p.rect.bottom,
      lessThanOrEqualTo(size.height),
      reason: '${p.request.id}',
    );
  }
}

void main() {
  final zones = starFinderExclusionZones(
    screenSize: screen,
    topInset: 59,
    bottomInset: 34,
  );

  group('Star Finder label placement', () {
    test('a lone star label goes to the right of its marker', () {
      final placed = placeSkyLabels(
        labels: [star('Procyon', const Offset(200, 400))],
        screenSize: screen,
      );
      expect(placed, hasLength(1));
      expect(placed.single.rect.left, greaterThan(200));
      expect(placed.single.rect.center.dy, closeTo(400, 0.01));
    });

    test('Procyon no longer overlaps the CANIS MINOR constellation name', () {
      // Procyon sits just right of the Canis Minor centre in the reported view.
      final placed = placeSkyLabels(
        labels: [
          constellation(
            'CANIS MINOR',
            const Offset(200, 400),
            size: const Size(62, 12),
          ),
          star(
            'Procyon',
            const Offset(196, 400),
            mag: 0.4,
            size: const Size(44, 13),
          ),
        ],
        screenSize: screen,
        exclusionZones: zones,
      );
      expect(placed, hasLength(2));
      expectNoOverlaps(placed);
      // The star keeps its preferred spot; the constellation name moves.
      final m = byId(placed);
      expect(m['Procyon']!.left, greaterThan(196));
    });

    test(
      'Alnilam / Mintaka and Betelgeuse / Bellatrix pairs do not overlap',
      () {
        final placed = placeSkyLabels(
          labels: [
            star(
              'Alnilam',
              const Offset(180, 420),
              mag: 1.7,
              size: const Size(42, 13),
            ),
            star(
              'Mintaka',
              const Offset(196, 426),
              mag: 2.2,
              size: const Size(44, 13),
            ),
            star(
              'Betelgeuse',
              const Offset(150, 360),
              mag: 0.5,
              size: const Size(58, 13),
            ),
            star(
              'Bellatrix',
              const Offset(205, 362),
              mag: 1.6,
              size: const Size(46, 13),
            ),
            constellation(
              'ORION',
              const Offset(185, 400),
              size: const Size(36, 12),
            ),
          ],
          screenSize: screen,
          exclusionZones: zones,
        );
        expect(placed.length, greaterThanOrEqualTo(4));
        expectNoOverlaps(placed);
        expectInside(placed, screen);
      },
    );

    test(
      'dense cluster: no overlaps, all inside bounds, exclusions respected',
      () {
        final labels = <SkyLabelRequest>[
          body('Jupiter', const Offset(120, 300)),
          body('Moon', const Offset(150, 310)),
          for (var i = 0; i < 30; i++)
            star(
              's$i',
              Offset(60.0 + (i * 37) % 300, 40.0 + (i * 53) % 780),
              mag: i * 0.1,
            ),
          for (var i = 0; i < 12; i++)
            constellation(
              'c$i',
              Offset(30.0 + (i * 71) % 340, 20.0 + (i * 97) % 820),
            ),
        ];
        final placed = placeSkyLabels(
          labels: labels,
          screenSize: screen,
          exclusionZones: zones,
        );
        expect(placed, isNotEmpty);
        expectNoOverlaps(placed);
        expectInside(placed, screen);
        for (final p in placed) {
          for (final z in zones) {
            expect(
              p.rect.overlaps(z),
              isFalse,
              reason: '${p.request.id} in exclusion zone',
            );
          }
        }
      },
    );

    test(
      'constellation names near the left/right edges are fully on screen',
      () {
        final placed = placeSkyLabels(
          labels: [
            constellation(
              'CANCER',
              const Offset(14, 300),
              size: const Size(44, 12),
            ),
            constellation(
              'ERIDANUS',
              const Offset(380, 500),
              size: const Size(56, 12),
            ),
          ],
          screenSize: screen,
          exclusionZones: zones,
        );
        // Anchors close to an edge: the name is shifted inward, never clipped.
        expect(placed, hasLength(2));
        expectInside(placed, screen);
        final edge = byId(placed);
        expect(edge['CANCER']!.left, greaterThanOrEqualTo(4));
        expect(edge['ERIDANUS']!.right, lessThanOrEqualTo(screen.width - 4));

        // Anchors within 10 px of (or beyond) an edge are hidden.
        final hidden = placeSkyLabels(
          labels: [
            constellation(
              'CANCER',
              const Offset(6, 300),
              size: const Size(44, 12),
            ),
            constellation(
              'ERIDANUS',
              const Offset(400, 500),
              size: const Size(56, 12),
            ),
          ],
          screenSize: screen,
        );
        expect(hidden, isEmpty);

        final shifted = placeSkyLabels(
          labels: [
            constellation(
              'CANCER',
              const Offset(22, 300),
              size: const Size(44, 12),
            ),
            constellation(
              'ERIDANUS',
              const Offset(372, 500),
              size: const Size(56, 12),
            ),
            constellation(
              'PYXIS',
              const Offset(200, 838),
              size: const Size(34, 12),
            ),
          ],
          screenSize: screen,
        );
        expect(shifted, hasLength(3));
        expectInside(shifted, screen);
        final m = byId(shifted);
        expect(m['CANCER']!.left, greaterThanOrEqualTo(4));
        expect(m['ERIDANUS']!.right, lessThanOrEqualTo(screen.width - 4));
      },
    );

    test(
      'LYNX behind the back button and PERSEUS under the header are hidden',
      () {
        final placed = placeSkyLabels(
          labels: [
            constellation('LYNX', const Offset(30, 80)),
            constellation('PERSEUS', const Offset(200, 75)),
            constellation('ORION', const Offset(200, 400)),
          ],
          screenSize: screen,
          exclusionZones: zones,
        );
        expect(placed.map((p) => p.request.id), ['ORION']);
      },
    );

    test('a constellation name just below the header is pushed out of it', () {
      final top = zones.first;
      final placed = placeSkyLabels(
        labels: [
          constellation(
            'TAURUS',
            Offset(200, top.bottom + 3),
            size: const Size(44, 12),
          ),
        ],
        screenSize: screen,
        exclusionZones: zones,
      );
      expect(placed, hasLength(1));
      expect(placed.single.rect.overlaps(top), isFalse);
    });

    test('star labels never enter the top header or bottom toolbar zones', () {
      final placed = placeSkyLabels(
        labels: [
          star('Top', Offset(200, zones.first.bottom + 2)),
          star('Bottom', Offset(200, zones.last.top - 2)),
        ],
        screenSize: screen,
        exclusionZones: zones,
      );
      for (final p in placed) {
        for (final z in zones) {
          expect(p.rect.overlaps(z), isFalse);
        }
      }
      // Each still finds a spot (below / above its marker).
      expect(placed, hasLength(2));
    });

    test('star labels that would run off the screen edge use another side', () {
      final placed = placeSkyLabels(
        labels: [
          star('Edge', const Offset(388, 400), size: const Size(50, 13)),
        ],
        screenSize: screen,
      );
      expect(placed, hasLength(1));
      expect(placed.single.rect.right, lessThan(388));
      expectInside(placed, screen);
    });

    test(
      'priority: bodies/ISS first, then stars by brightness, then constellations',
      () {
        final sorted = sortSkyLabelsByPriority([
          constellation('ORION', const Offset(1, 1)),
          star('Dim', const Offset(1, 1), mag: 2.2),
          star('Bright', const Offset(1, 1), mag: 0.1),
          body('Jupiter', const Offset(1, 1)),
        ]);
        expect(sorted.map((l) => l.id), ['Jupiter', 'Bright', 'Dim', 'ORION']);
      },
    );

    test('priority decides who keeps the preferred position', () {
      // Planet and bright star at the same point: the planet gets the right side.
      final placed = placeSkyLabels(
        labels: [
          star('Star', const Offset(200, 400), mag: -1.4),
          body('Venus', const Offset(200, 400)),
        ],
        screenSize: screen,
      );
      final m = byId(placed);
      expect(m['Venus']!.left, greaterThan(200));
      expect(m['Star']!.overlaps(m['Venus']!), isFalse);

      // Brighter star wins over a dimmer one.
      final two = byId(
        placeSkyLabels(
          labels: [
            star('Dim', const Offset(200, 400), mag: 2.1),
            star('Bright', const Offset(200, 400), mag: 0.2),
          ],
          screenSize: screen,
        ),
      );
      expect(two['Bright']!.left, greaterThan(200));
      expect(two['Dim']!.overlaps(two['Bright']!), isFalse);
    });

    test('a label with no free position is skipped', () {
      // Box the anchor in: tiny screen area fully covered by exclusion zones
      // except a sliver too small for the label.
      final placed = placeSkyLabels(
        labels: [star('Boxed', const Offset(50, 50))],
        screenSize: const Size(100, 100),
        exclusionZones: [const Rect.fromLTWH(0, 0, 100, 100)],
      );
      expect(placed, isEmpty);
    });

    test('exclusion zones cover the header row and bottom toolbar', () {
      expect(zones, hasLength(2));
      expect(zones.first.bottom, greaterThanOrEqualTo(59 + 8 + 38));
      expect(zones.last.top, lessThanOrEqualTo(852 - (34 + 12 + 56)));
      final withCard = starFinderExclusionZones(
        screenSize: screen,
        topInset: 59,
        bottomInset: 34,
        selectionCardVisible: true,
      );
      expect(withCard.last.top, lessThan(zones.last.top));
    });
  });
}
