import 'dart:convert';
import 'dart:typed_data';

import 'package:atlix/services/thermals/draped_flow.dart';
import 'package:atlix/services/thermals/thermal_dem_service.dart';
import 'package:atlix/services/thermals/thermal_model.dart';
import 'package:flutter_test/flutter_test.dart';

ThermalField _field({bool terrain = true, bool wind = true}) {
  const nx = 20;
  const ny = 20;
  const n = nx * ny;
  final tx = Float32List(n);
  final ty = Float32List(n);
  final wx = Float32List(n);
  final wy = Float32List(n);
  final kind = Uint8List(n);
  for (int i = 0; i < n; i++) {
    tx[i] = terrain ? 0.0 : 0.0;
    ty[i] = terrain ? 1.2 : 0.0; // rising, moving north
    wx[i] = wind ? 2.0 : 0.0; // wind toward east
    wy[i] = 0.0;
    kind[i] = 1;
  }
  final cx = lonToMercatorX(-63.58);
  final cy = latToMercatorY(45.72);
  const span = 0.002;
  return ThermalField(
    minMx: cx - span,
    minMy: cy - span,
    stepMx: (2 * span) / (nx - 1),
    stepMy: (2 * span) / (ny - 1),
    nx: nx,
    ny: ny,
    cellMeters: 60,
    tx: tx,
    ty: ty,
    wx: wx,
    wy: wy,
    kind: kind,
    pool: Float32List(n),
    hasTerrain: terrain,
    hasWind: wind,
    utcTime: DateTime.utc(2027, 1, 1, 16),
  );
}

void main() {
  group('2D / 3D thermals mode switch', () {
    test('flat, unpitched map keeps the 2D Canvas overlay', () {
      expect(
        thermalUsesTerrainLayers(
          pitchDeg: 0,
          terrain3d: false,
          currentlyDraped: false,
        ),
        isFalse,
      );
      expect(thermalCoverageScale(0, false), 1.0);
    });

    test('pitched view or 3D terrain switches to draped layers', () {
      expect(
        thermalUsesTerrainLayers(
          pitchDeg: 60,
          terrain3d: false,
          currentlyDraped: false,
        ),
        isTrue,
      );
      expect(
        thermalUsesTerrainLayers(
          pitchDeg: 0,
          terrain3d: true,
          currentlyDraped: false,
        ),
        isTrue,
      );
      expect(thermalCoverageScale(60, true), greaterThan(1.5));
    });

    test('hysteresis around the 5 degree threshold', () {
      expect(
        thermalUsesTerrainLayers(
          pitchDeg: 4,
          terrain3d: false,
          currentlyDraped: true,
        ),
        isTrue,
      );
      expect(
        thermalUsesTerrainLayers(
          pitchDeg: 4,
          terrain3d: false,
          currentlyDraped: false,
        ),
        isFalse,
      );
      expect(
        thermalUsesTerrainLayers(
          pitchDeg: 2,
          terrain3d: false,
          currentlyDraped: true,
        ),
        isFalse,
      );
    });
  });

  group('draped thermals GeoJSON', () {
    test('flow streaks are lines in lon/lat with a kind and opacity', () {
      final f = _field();
      final b = DrapedFlowBuilder()..reconcile(f, 120);
      final gj = jsonDecode(b.flowGeoJson(f, 14)) as Map<String, dynamic>;
      final feats = gj['features'] as List;
      expect(feats, isNotEmpty);
      final kinds = <String>{};
      for (final ft in feats) {
        final props = ft['properties'] as Map;
        kinds.add(props['k'] as String);
        expect((props['a'] as num) >= 0 && (props['a'] as num) <= 1, isTrue);
        final coords = ft['geometry']['coordinates'] as List;
        expect(coords.length, greaterThanOrEqualTo(2));
        for (final c in coords) {
          expect((c[0] as num), closeTo(-63.58, 0.8));
          expect((c[1] as num), closeTo(45.72, 0.8));
        }
      }
      expect(kinds, contains('rising'));
      expect(kinds, contains('wind'));
    });

    test('rising streaks run tail to head along the flow (northward)', () {
      final f = _field(wind: false);
      final b = DrapedFlowBuilder()..reconcile(f, 60);
      final gj = jsonDecode(b.flowGeoJson(f, 14)) as Map<String, dynamic>;
      final feats = gj['features'] as List;
      expect(feats, isNotEmpty);
      for (final ft in feats) {
        final coords = ft['geometry']['coordinates'] as List;
        final tail = coords.first as List;
        final head = coords.last as List;
        expect((head[1] as num) > (tail[1] as num), isTrue);
      }
    });

    test('particles advance over time', () {
      final f = _field(wind: false);
      final b = DrapedFlowBuilder()..reconcile(f, 40);
      final before = b.particles.map((p) => p.my).toList();
      b.step(f, 0.1, 14);
      var moved = 0;
      for (int i = 0; i < before.length; i++) {
        if ((b.particles[i].my - before[i]).abs() > 1e-12) moved++;
      }
      expect(moved, greaterThan(0));
    });

    test('arrows mode emits shaft and arrowhead lines', () {
      final f = _field();
      final b = DrapedFlowBuilder();
      final gj = jsonDecode(b.arrowsGeoJson(f, 14)) as Map<String, dynamic>;
      final feats = gj['features'] as List;
      expect(feats, isNotEmpty);
      for (final ft in feats) {
        expect(ft['geometry']['type'], 'MultiLineString');
        expect((ft['geometry']['coordinates'] as List).length, 2);
        expect(ft['properties']['k'], 'rising');
      }
    });
  });

  group('draped wind overlay GeoJSON', () {
    test('wind streaks point toward the wind direction', () {
      final w = DrapedWindBuilder();
      final cx = lonToMercatorX(-63.58);
      final cy = latToMercatorY(45.72);
      w.setBounds(cx - 0.002, cx + 0.002, cy - 0.002, cy + 0.002);
      w.ensure(50);
      final gj = jsonDecode(
        w.geoJson(zoom: 14, speedKmh: 9, towardsDeg: 90),
      ) as Map<String, dynamic>;
      final feats = gj['features'] as List;
      expect(feats, isNotEmpty);
      for (final ft in feats) {
        final coords = ft['geometry']['coordinates'] as List;
        expect(
          (coords.last[0] as num) > (coords.first[0] as num),
          isTrue,
        );
      }
    });

    test('calm wind draws nothing', () {
      final w = DrapedWindBuilder()..ensure(20);
      final gj = jsonDecode(
        w.geoJson(zoom: 14, speedKmh: 0.1, towardsDeg: 90),
      ) as Map<String, dynamic>;
      expect(gj['features'], isEmpty);
    });
  });

  group('draped layer add / remove plan', () {
    test('2D mode removes every draped layer', () {
      expect(
        drapedLayerPlan(
          drapedActive: false,
          mode: ThermalDisplayMode.animated,
          hasThermalField: true,
          zoom: 14,
          windOverlayOn: true,
        ),
        const DrapedLayerPlan(thermals: false, wind: false),
      );
    });

    test('3D mode adds thermals and wind layers when each is on', () {
      expect(
        drapedLayerPlan(
          drapedActive: true,
          mode: ThermalDisplayMode.animated,
          hasThermalField: true,
          zoom: 14,
          windOverlayOn: false,
        ),
        const DrapedLayerPlan(thermals: true, wind: false),
      );
      expect(
        drapedLayerPlan(
          drapedActive: true,
          mode: ThermalDisplayMode.arrows,
          hasThermalField: true,
          zoom: 14,
          windOverlayOn: true,
        ),
        const DrapedLayerPlan(thermals: true, wind: true),
      );
      expect(
        drapedLayerPlan(
          drapedActive: true,
          mode: ThermalDisplayMode.off,
          hasThermalField: false,
          zoom: 14,
          windOverlayOn: true,
        ),
        const DrapedLayerPlan(thermals: false, wind: true),
      );
    });

    test('turning thermals Off or zooming far out removes thermals layers', () {
      expect(
        drapedLayerPlan(
          drapedActive: true,
          mode: ThermalDisplayMode.off,
          hasThermalField: true,
          zoom: 14,
          windOverlayOn: false,
        ).thermals,
        isFalse,
      );
      expect(
        drapedLayerPlan(
          drapedActive: true,
          mode: ThermalDisplayMode.animated,
          hasThermalField: true,
          zoom: 10,
          windOverlayOn: false,
        ).thermals,
        isFalse,
      );
    });
  });

  group('draped flow density over the visible ground', () {
    test('particle count scales with visible ground area and caps at 1500', () {
      expect(drapedParticleCount(baseCount: 900, areaRatio: 1.0), 900);
      expect(drapedParticleCount(baseCount: 900, areaRatio: 0.5), 900);
      expect(drapedParticleCount(baseCount: 900, areaRatio: 1.4), 1260);
      expect(drapedParticleCount(baseCount: 900, areaRatio: 6.0), 1500);
      expect(
        drapedParticleCount(baseCount: 900, areaRatio: double.nan),
        900,
      );
      expect(
        drapedParticleCount(baseCount: 420, areaRatio: 9, maxCount: 800),
        800,
      );
    });

    test('particles spawn and stay inside the visible ground bounds', () {
      final f = _field();
      final b = DrapedFlowBuilder();
      // Visible ground is the middle quarter of the expanded field.
      final w = f.maxMx - f.minMx;
      final h = f.maxMy - f.minMy;
      final vx0 = f.minMx + w * 0.4;
      final vx1 = f.minMx + w * 0.6;
      final vy0 = f.minMy + h * 0.4;
      final vy1 = f.minMy + h * 0.6;
      b.setSpawnBounds(vx0, vx1, vy0, vy1);
      b.reconcile(f, 300);
      final r = b.spawnRect(f);
      expect(r[0], greaterThan(f.minMx));
      expect(r[1], lessThan(f.maxMx));
      for (final p in b.particles) {
        expect(p.mx, inInclusiveRange(r[0], r[1]));
        expect(p.my, inInclusiveRange(r[2], r[3]));
      }
      for (int i = 0; i < 80; i++) {
        b.step(f, 0.1, 14);
      }
      var inside = 0;
      for (final p in b.particles) {
        if (p.mx >= r[0] - 1e-9 &&
            p.mx <= r[1] + 1e-9 &&
            p.my >= r[2] - 1e-9 &&
            p.my <= r[3] + 1e-9) {
          inside++;
        }
      }
      expect(inside, b.particles.length);

      // Without visible bounds, particles use the whole field again.
      b.setSpawnBounds(null, null, null, null);
      expect(b.spawnRect(f), [f.minMx, f.maxMx, f.minMy, f.maxMy]);
    });

    test('screen samples give the pitched ground, ignoring sky misses', () {
      // Near foreground, mid slopes, and far ground toward the horizon,
      // plus sky pixels that missed the ground or landed far away.
      final bounds = drapedVisibleGroundBounds(
        samples: [
          [-63.580, 45.700], // near
          [-63.575, 45.720],
          [-63.590, 45.745], // far
          [-63.560, 45.748],
          null, // sky
          [-70.0, 50.0], // horizon skim, far from centre
          [double.nan, 45.72],
        ],
        centerLon: -63.58,
        centerLat: 45.72,
      );
      expect(bounds, isNotNull);
      final minX = lonToMercatorX(-63.590);
      final maxX = lonToMercatorX(-63.560);
      final minY = latToMercatorY(45.748);
      final maxY = latToMercatorY(45.700);
      expect(bounds![0], closeTo(minX, 1e-9));
      expect(bounds[1], closeTo(maxX, 1e-9));
      expect(bounds[2], closeTo(minY, 1e-9));
      expect(bounds[3], closeTo(maxY, 1e-9));

      // The sampled ground is taller than a flat viewport band, and
      // particles spawned there cover that taller range.
      final f = _field();
      final b = DrapedFlowBuilder();
      b.setSpawnBounds(bounds[0], bounds[1], bounds[2], bounds[3]);
      b.reconcile(f, 400);
      final r = b.spawnRect(f);
      var minPy = 1.0, maxPy = 0.0;
      for (final p in b.particles) {
        if (p.my < minPy) minPy = p.my;
        if (p.my > maxPy) maxPy = p.my;
      }
      expect(maxPy - minPy, greaterThan((r[3] - r[2]) * 0.8));

      expect(
        drapedVisibleGroundBounds(
          samples: [null, null],
          centerLon: -63.58,
          centerLat: 45.72,
        ),
        isNull,
      );
    });
  });
}
