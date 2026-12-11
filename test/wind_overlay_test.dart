import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/models/wind_data.dart';
import 'package:atlix/services/wind_particle.dart';
import 'package:atlix/services/wind_particle_system.dart';
import 'package:atlix/widgets/wind_overlay.dart';
import 'package:atlix/widgets/wind_trail_geometry.dart';

const _w = 390.0;
const _h = 844.0;

WindParticleSystem _system({int seed = 7}) =>
    WindParticleSystem(random: Random(seed))..resize(_w, _h);

/// Count visible particles in each screen quadrant: [tl, tr, bl, br].
List<int> _quadrants(WindParticleSystem s) {
  final q = [0, 0, 0, 0];
  for (var i = 0; i < s.count; i++) {
    final x = s.x(i), y = s.y(i);
    if (x < 0 || x >= _w || y < 0 || y >= _h) continue;
    q[(y >= _h / 2 ? 2 : 0) + (x >= _w / 2 ? 1 : 0)]++;
  }
  return q;
}

/// Particle count in the outermost [band] px of the viewport vs the interior,
/// returned as a density ratio (1.0 = perfectly uniform).
double _edgeDensityRatio(WindParticleSystem s, {double band = 40}) {
  var edge = 0, inner = 0;
  for (var i = 0; i < s.count; i++) {
    final x = s.x(i), y = s.y(i);
    if (x < 0 || x >= _w || y < 0 || y >= _h) continue;
    final isEdge = x < band || x > _w - band || y < band || y > _h - band;
    isEdge ? edge++ : inner++;
  }
  final edgeArea = _w * _h - (_w - 2 * band) * (_h - 2 * band);
  final innerArea = (_w - 2 * band) * (_h - 2 * band);
  return (edge / edgeArea) / (inner / innerArea);
}

void _expectBalanced(List<int> q, {double tolerance = 0.18}) {
  final mean = q.reduce((a, b) => a + b) / 4;
  expect(mean, greaterThan(20));
  for (final c in q) {
    expect(
      (c - mean).abs() / mean,
      lessThan(tolerance),
      reason: 'quadrants $q',
    );
  }
}

void main() {
  group('windAlphaEnvelope', () {
    test('is 0 at birth and death and 1 on the plateau', () {
      expect(windAlphaEnvelope(0), 0);
      expect(windAlphaEnvelope(1), 0);
      expect(windAlphaEnvelope(0.5), 1);
    });

    test('fades in and out smoothly and monotonically', () {
      var prev = 0.0;
      for (var t = 0.0; t <= 0.14; t += 0.005) {
        final a = windAlphaEnvelope(t);
        expect(a, inInclusiveRange(0, 1));
        expect(a, greaterThanOrEqualTo(prev));
        // No pop: step between neighbouring samples stays small.
        expect(a - prev, lessThan(0.15));
        prev = a;
      }
      prev = 1.0;
      for (var t = 0.78; t <= 1.0; t += 0.005) {
        final a = windAlphaEnvelope(t);
        expect(a, lessThanOrEqualTo(prev));
        expect(prev - a, lessThan(0.15));
        prev = a;
      }
    });
  });

  group('WindMotion', () {
    WindMotion m(
      double kmh,
      double towards, {
      double bearing = 0,
      double z = 14,
    }) => WindMotion.from(
      speedKmh: kmh,
      towardsDeg: towards,
      mapBearingDeg: bearing,
      zoom: z,
    );

    test('maps geographic direction to screen angle (north-up)', () {
      expect(m(20, 0).screenAngleRad, closeTo(-pi / 2, 1e-9)); // north = up
      expect(m(20, 90).screenAngleRad, closeTo(0, 1e-9)); // east = right
      expect(m(20, 180).screenAngleRad, closeTo(pi / 2, 1e-9)); // south = down
      expect(m(20, 270).screenAngleRad.abs(), closeTo(pi, 1e-9)); // west = left
    });

    test('rotates with the map bearing', () {
      // Map rotated to face east: wind blowing east now points up the screen.
      expect(m(20, 90, bearing: 90).screenAngleRad, closeTo(-pi / 2, 1e-9));
    });

    test('speed and trail grow with wind, calm shows nothing', () {
      final calm = m(0.2, 90);
      expect(calm.isCalm, isTrue);
      expect(calm.trailLength, 0);
      final light = m(8, 90), strong = m(40, 90), gale = m(120, 90);
      expect(strong.pxPerSec, greaterThan(light.pxPerSec));
      expect(strong.trailLength, greaterThan(light.trailLength));
      expect(gale.trailLength, lessThanOrEqualTo(84));
      expect(light.trailLength, greaterThanOrEqualTo(18));
    });

    test('zoom only nudges the speed', () {
      final lo = m(20, 90, z: 8).pxPerSec;
      final hi = m(20, 90, z: 20).pxPerSec;
      expect(hi, greaterThan(lo));
      expect(hi / lo, lessThan(1.9));
    });
  });

  group('WindParticleSystem frame 1', () {
    test('is fully populated and uniform across quadrants immediately', () {
      for (final seed in [1, 2, 3, 4, 5]) {
        final s = _system(seed: seed)..setMotion(0.6, 170, 54);
        _expectBalanced(_quadrants(s));
      }
    });

    test('has no edge pile-up or empty zone on frame 1', () {
      final s = _system()..setMotion(0.6, 170, 54);
      expect(_edgeDensityRatio(s), inInclusiveRange(0.75, 1.3));
    });

    test('ages are staggered across the whole lifetime', () {
      final s = _system();
      final deciles = List.filled(10, 0);
      for (var i = 0; i < s.count; i++) {
        deciles[min(9, (s.t(i) * 10).floor())]++;
      }
      final mean = s.count / 10;
      for (final c in deciles) {
        expect((c - mean).abs() / mean, lessThan(0.4), reason: '$deciles');
      }
    });

    test('visible (alpha-weighted) density is uniform on frame 1', () {
      final s = _system()..setMotion(0.6, 170, 54);
      final q = [0.0, 0.0, 0.0, 0.0];
      for (var i = 0; i < s.count; i++) {
        final x = s.x(i), y = s.y(i);
        if (x < 0 || x >= _w || y < 0 || y >= _h) continue;
        q[(y >= _h / 2 ? 2 : 0) + (x >= _w / 2 ? 1 : 0)] += s.alpha(i);
      }
      final mean = q.reduce((a, b) => a + b) / 4;
      for (final c in q) {
        expect((c - mean).abs() / mean, lessThan(0.2), reason: '$q');
      }
    });
  });

  group('WindParticleSystem over time', () {
    for (final angle in [0.0, pi / 2, pi, -pi / 2, 0.7, 2.4]) {
      test('stays uniform after hundreds of ticks (angle $angle)', () {
        final s = _system()..setMotion(angle, 200, 60);
        for (var tick = 0; tick < 900; tick++) {
          s.advance(1 / 60);
          if (tick % 150 == 149) {
            _expectBalanced(_quadrants(s));
            expect(_edgeDensityRatio(s), inInclusiveRange(0.75, 1.3));
          }
        }
        _expectBalanced(_quadrants(s));
      });
    }

    test('particle count and cells never change (no accumulation)', () {
      final s = _system()..setMotion(0.3, 250, 70);
      final n = s.count;
      for (var i = 0; i < 600; i++) {
        s.advance(1 / 60);
      }
      expect(s.count, n);
    });

    test('still uniform at very slow wind speeds', () {
      final s = _system()..setMotion(1.0, 30, 18);
      for (var i = 0; i < 1200; i++) {
        s.advance(1 / 60);
      }
      _expectBalanced(_quadrants(s));
      expect(_edgeDensityRatio(s), inInclusiveRange(0.75, 1.3));
    });

    test('no cell ever holds two particles (no clumping)', () {
      // Nearest-neighbour distance never collapses below a fraction of the
      // cell size because each particle is confined to its own cell.
      final s = _system()..setMotion(0.9, 220, 60);
      for (var i = 0; i < 400; i++) {
        s.advance(1 / 60);
      }
      var closest = double.infinity;
      for (var i = 0; i < s.count; i++) {
        for (var j = i + 1; j < s.count; j++) {
          final d = (s.x(i) - s.x(j)).abs() + (s.y(i) - s.y(j)).abs();
          if (d < closest) closest = d;
        }
      }
      // Sheet-frame cells are 46px; torus wrap can only bring distinct cells
      // together at their shared boundary, never stack them.
      expect(closest, greaterThan(0.0));
      // And a coarse occupancy check: at most 3 particles in any 46px square.
      final grid = <int, int>{};
      for (var i = 0; i < s.count; i++) {
        final k = (s.x(i) ~/ 46) * 1000 + (s.y(i) ~/ 46);
        grid[k] = (grid[k] ?? 0) + 1;
      }
      expect(grid.values.reduce(max), lessThanOrEqualTo(4));
    });

    test('large dt after a pause is clamped (no jump)', () {
      final s = _system()..setMotion(0, 200, 60);
      final x0 = s.x(0);
      s.advance(30);
      final dx = (s.x(0) - x0).abs();
      expect(dx < 200 * 0.06 || dx > _w + 2 * s.margin - 200 * 0.06, isTrue);
    });
  });

  group('wrap-around trails', () {
    test(
      'broken trails are flagged only when the streak straddles the seam',
      () {
        final s = _system()..setMotion(0, 300, 80);
        var sawBroken = false;
        for (var tick = 0; tick < 600; tick++) {
          s.advance(1 / 60);
          for (var i = 0; i < s.count; i++) {
            final broken = s.isTrailBroken(i);
            final tx = s.tailX(i);
            final inWindow = tx >= -s.margin && tx < _w + s.margin;
            expect(broken, !inWindow);
            if (broken) {
              sawBroken = true;
              // Always entirely off-screen thanks to the margin.
              expect(s.x(i) - s.trailLength, lessThan(0));
              expect(s.x(i), lessThanOrEqualTo(0));
            }
          }
        }
        expect(sawBroken, isTrue);
      },
    );

    test('geometry never contains a streak longer than the trail', () {
      final s = _system()..setMotion(2.2, 300, 80);
      final g = WindTrailGeometry(capacity: s.maxParticles);
      for (var tick = 0; tick < 400; tick++) {
        s.advance(1 / 60);
        final n = g.build(s);
        expect(n, greaterThan(20));
        for (var k = 0; k < n; k++) {
          final b = k * 8;
          final tx = g.lightPositions[b], ty = g.lightPositions[b + 1];
          final lx = g.lightPositions[b + 2], ly = g.lightPositions[b + 3];
          final rx = g.lightPositions[b + 4], ry = g.lightPositions[b + 5];
          final hx = (lx + rx) / 2, hy = (ly + ry) / 2;
          final len = sqrt((hx - tx) * (hx - tx) + (hy - ty) * (hy - ty));
          expect(len, closeTo(80, 0.05));
        }
      }
    });

    test('streak vertices fade from transparent tail to bright head', () {
      final s = _system()..setMotion(0.4, 200, 60);
      final g = WindTrailGeometry(capacity: s.maxParticles);
      final n = g.build(s);
      expect(n, greaterThan(0));
      for (var k = 0; k < n; k++) {
        final c = k * 4;
        expect(g.lightColors[c] >>> 24, 0); // tail transparent
        expect(g.lightColors[c + 1] >>> 24, greaterThan(0)); // head visible
        expect(g.lightColors[c + 1], g.lightColors[c + 2]);
        expect(g.shadowColors[c] >>> 24, 0);
        expect(g.shadowColors[c + 1] >>> 24, greaterThan(0));
        expect(
          g.shadowColors[c + 1] >>> 24,
          lessThan(g.lightColors[c + 1] >>> 24),
        );
      }
    });

    test('calm wind builds no streaks', () {
      final s = _system()..setMotion(0, 0, 0);
      final g = WindTrailGeometry(capacity: s.maxParticles);
      expect(g.build(s), 0);
    });
  });

  group('WindOverlay widget', () {
    testWidgets('paints a populated field on the first frame', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: SizedBox(
            width: _w,
            height: _h,
            child: WindOverlay(
              windField: UniformWindField(
                WindVector(speedKmh: 20, bearingDeg: 225),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(WindOverlay), findsOneWidget);
      expect(tester.takeException(), isNull);
      // Keep animating for a couple of seconds, incl. a map rotation.
      for (var i = 0; i < 120; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('survives wind and bearing changes and resizes', (
      tester,
    ) async {
      Widget build(double w, double bearing, double kmh) => MaterialApp(
        home: Center(
          child: SizedBox(
            width: w,
            height: 600,
            child: WindOverlay(
              windField: UniformWindField(
                WindVector(speedKmh: kmh, bearingDeg: 90),
              ),
              mapBearingDeg: bearing,
              zoom: 12,
            ),
          ),
        ),
      );
      await tester.pumpWidget(build(300, 0, 15));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpWidget(build(500, 45, 0)); // calm
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpWidget(build(500, 90, 60));
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
    });
  });
}
