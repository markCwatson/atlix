import 'dart:math' as math;
import 'dart:convert';
import 'dart:typed_data';

import 'package:atlix/services/thermals/draped_flow.dart';
import 'package:atlix/services/thermals/thermal_dem_service.dart';
import 'package:atlix/services/thermals/thermal_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _FlatElevation implements ElevationGridSource {
  @override
  Future<bool> ensureCoverage({
    required double minMx,
    required double maxMx,
    required double minMy,
    required double maxMy,
    required int demZoom,
  }) async => true;

  @override
  double elevationAtMercator(double mx, double my, int demZoom) => 100;
}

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
  });

  group('3D flow anchored to the Arrows grid', () {
    List<Map<String, dynamic>> feats(String gj) {
      final decoded = jsonDecode(gj) as Map<String, dynamic>;
      return (decoded['features'] as List).cast<Map<String, dynamic>>();
    }

    test('coverage equals the Arrows grid cells', () {
      final f = _field();
      final b = DrapedFlowBuilder();
      const zoom = 13.6;
      final arrows = feats(b.arrowsGeoJson(f, zoom));
      final flow = feats(b.gridFlowGeoJson(f, zoom));
      expect(arrows, isNotEmpty);
      expect(flow.length, arrows.length);

      final stride = DrapedFlowBuilder.arrowGridStride(f, zoom);
      final anchors = <List<double>>[];
      for (int j = 1; j < f.ny - 1; j += stride) {
        for (int i = 1; i < f.nx - 1; i += stride) {
          anchors.add(b.gridFlowAnchor(f, i, j, stride));
        }
      }
      expect(anchors.length, arrows.length);

      // Each arrow is centred on its grid point; each flow streak starts
      // within a small jitter of one of those same cells.
      final arrowCells = <List<double>>[];
      for (final a in arrows) {
        final coords = (a['geometry']['coordinates'] as List)[0] as List;
        final tail = coords[0] as List;
        final head = coords[1] as List;
        arrowCells.add([
          lonToMercatorX(((tail[0] as num) + (head[0] as num)) / 2),
          latToMercatorY(((tail[1] as num) + (head[1] as num)) / 2),
        ]);
      }
      final tol = stride * math.max(f.stepMx, f.stepMy) * 0.35;
      for (final anchor in anchors) {
        final near = arrowCells.any(
          (c) =>
              (c[0] - anchor[0]).abs() <= tol &&
              (c[1] - anchor[1]).abs() <= tol,
        );
        expect(near, isTrue);
      }
    });

    test('phase slides the streak along its trace and restarts at the cell', () {
      final f = _field();
      final b = DrapedFlowBuilder();
      const zoom = 13.6;
      final start = feats(b.gridFlowGeoJson(f, zoom));
      expect(start, isNotEmpty);
      final firstTail = ((start.first['geometry']['coordinates'] as List)[0] as List)
          .map((v) => (v as num).toDouble())
          .toList();

      b.stepGridFlow(0.6);
      final later = feats(b.gridFlowGeoJson(f, zoom));
      expect(later.length, start.length);
      final laterTail = ((later.first['geometry']['coordinates'] as List)[0] as List)
          .map((v) => (v as num).toDouble())
          .toList();
      final moved =
          (laterTail[0] - firstTail[0]).abs() > 1e-7 ||
          (laterTail[1] - firstTail[1]).abs() > 1e-7;
      expect(moved, isTrue);

      // Phases differ between cells, so the field does not pulse as one.
      final phases = <double>{};
      final stride = DrapedFlowBuilder.arrowGridStride(f, zoom);
      for (int j = 1; j < f.ny - 1; j += stride) {
        for (int i = 1; i < f.nx - 1; i += stride) {
          phases.add((b.gridFlowPhase(i, j) * 1000).roundToDouble());
        }
      }
      expect(phases.length, greaterThan(3));

      // After a full period the same cell is back at the same place on its trace.
      b.stepGridFlow(DrapedFlowBuilder.gridFlowPeriodSec);
      final wrapped = feats(b.gridFlowGeoJson(f, zoom));
      final wrappedTail =
          ((wrapped.first['geometry']['coordinates'] as List)[0] as List)
              .map((v) => (v as num).toDouble())
              .toList();
      expect(wrappedTail[0], closeTo(laterTail[0], 1e-5));
      expect(wrappedTail[1], closeTo(laterTail[1], 1e-5));
    });
  });

  group('rebuild when the pitched view shows ground past the field', () {
    // Field built for the flat view around the camera centre.
    const fMinX = 0.40, fMaxX = 0.42, fMinY = 0.60, fMaxY = 0.64;

    test('flat view inside the field needs no rebuild', () {
      expect(
        thermalFieldMissesVisibleGround(
          fieldMinMx: fMinX,
          fieldMaxMx: fMaxX,
          fieldMinMy: fMinY,
          fieldMaxMy: fMaxY,
          visMinMx: 0.402,
          visMaxMx: 0.418,
          visMinMy: 0.605,
          visMaxMy: 0.635,
        ),
        isFalse,
      );
    });

    test('pitched view reaching past the field needs a rebuild', () {
      // Visible ground extends well north (smaller Mercator y) of the field.
      expect(
        thermalFieldMissesVisibleGround(
          fieldMinMx: fMinX,
          fieldMaxMx: fMaxX,
          fieldMinMy: fMinY,
          fieldMaxMy: fMaxY,
          visMinMx: 0.39,
          visMaxMx: 0.43,
          visMinMy: 0.50,
          visMaxMy: 0.635,
        ),
        isTrue,
      );
      // Corner order does not matter.
      expect(
        thermalFieldMissesVisibleGround(
          fieldMinMx: fMaxX,
          fieldMaxMx: fMinX,
          fieldMinMy: fMaxY,
          fieldMaxMy: fMinY,
          visMinMx: 0.43,
          visMaxMx: 0.39,
          visMinMy: 0.635,
          visMaxMy: 0.50,
        ),
        isTrue,
      );
    });

    test('a sliver past the edge is tolerated, invalid bounds ignored', () {
      expect(
        thermalFieldMissesVisibleGround(
          fieldMinMx: fMinX,
          fieldMaxMx: fMaxX,
          fieldMinMy: fMinY,
          fieldMaxMy: fMaxY,
          visMinMx: 0.3998,
          visMaxMx: 0.418,
          visMinMy: 0.605,
          visMaxMy: 0.635,
        ),
        isFalse,
      );
      expect(
        thermalFieldMissesVisibleGround(
          fieldMinMx: fMinX,
          fieldMaxMx: fMaxX,
          fieldMinMy: fMinY,
          fieldMaxMy: fMaxY,
          visMinMx: double.nan,
          visMaxMx: 0.418,
          visMinMy: 0.605,
          visMaxMy: 0.635,
        ),
        isFalse,
      );
      expect(
        thermalFieldMissesVisibleGround(
          fieldMinMx: fMinX,
          fieldMaxMx: fMaxX,
          fieldMinMy: fMinY,
          fieldMaxMy: fMaxY,
          visMinMx: 0.41,
          visMaxMx: 0.41,
          visMinMy: 0.605,
          visMaxMy: 0.635,
        ),
        isFalse,
      );
    });
  });

  group('thermal field sized to the pitched visible ground', () {
    const cam = ThermalCamera(centerLat: 45.72, centerLon: -63.58, zoom: 13.2);
    final cx = lonToMercatorX(-63.58);
    final cy = latToMercatorY(45.72);
    // 12 km cap in normalized Mercator.
    final capX = 12.0 / (40075.016686 * math.cos(45.72 * math.pi / 180));
    final capY = 12.0 / 40075.016686;

    Future<ThermalField> build({List<double>? cover, double windMph = 6}) =>
        ThermalFieldBuilder.build(
          camera: cam,
          viewportWidth: 390,
          viewportHeight: 844,
          utcTime: DateTime.utc(2027, 1, 1, 13),
          elevationSource: _FlatElevation(),
          fallbackWindSpeedMph: windMph,
          fallbackWindFromDeg: 270,
          coverageScale: thermalCoverageScale(70, true),
          coverMercatorBounds: cover,
        );

    double maxMyOf(ThermalField f) => f.minMy + f.stepMy * (f.ny - 1);
    double maxMxOf(ThermalField f) => f.minMx + f.stepMx * (f.nx - 1);

    test('field extends over nearby visible ground past the flat viewport', () async {
      final flat = await build();
      // Visible ground a few km past the flat field, within the 12 km cap.
      final cover = [cx - capX * 0.7, cx + capX * 0.7, cy - capY * 0.8, cy + capY * 0.3];
      final pitched = await build(cover: cover);
      expect(maxMxOf(pitched) - pitched.minMx, greaterThan(maxMxOf(flat) - flat.minMx));
      expect(
        thermalFieldMissesVisibleGround(
          fieldMinMx: pitched.minMx,
          fieldMaxMx: maxMxOf(pitched),
          fieldMinMy: pitched.minMy,
          fieldMaxMy: maxMyOf(pitched),
          visMinMx: cover[0],
          visMaxMx: cover[1],
          visMinMy: cover[2],
          visMaxMy: cover[3],
        ),
        isFalse,
      );
    });

    test('a 70 degree view reaching far to the horizon is capped near 12 km and keeps fine cells', () async {
      final flat = await build();
      // Observed on the simulator at pitch 70, zoom 13.2.
      final cover = [0.32297, 0.32381, 0.35427, 0.35702];
      final pitched = await build(cover: cover, windMph: 7);
      final spanXKm = (maxMxOf(pitched) - pitched.minMx) * 40075.016686 *
          math.cos(45.72 * math.pi / 180);
      final spanYKm = (maxMyOf(pitched) - pitched.minMy) * 40075.016686;
      // 2 x 12 km plus the 18% margin on each side.
      expect(spanXKm, lessThan(2 * 12 * 1.36 + 0.5));
      expect(spanYKm, lessThan(2 * 12 * 1.36 + 0.5));
      // Foreground and mid-ground within the cap are covered.
      expect(pitched.minMx, lessThanOrEqualTo(cx - capX));
      expect(maxMxOf(pitched), greaterThanOrEqualTo(cx + capX));
      expect(pitched.minMy, lessThanOrEqualTo(cy - capY));
      // Cells stay near the flat view's size instead of ~4x coarser.
      expect(pitched.cellMeters, lessThan(flat.cellMeters * 1.5));
      // Wind is sampled for the map centre and is not lost on the wide field.
      expect(pitched.hasWind, isTrue);
      expect(pitched.centerSample, isNotNull);
      expect(pitched.centerSample!.windSpeedKmh, greaterThan(3));
      final b = DrapedFlowBuilder();
      final arrows = b.arrowsGeoJson(pitched, cam.zoom);
      expect('"type":"Feature"'.allMatches(arrows).length, greaterThan(500));
    });

    test('runaway visible bounds stay within the cap', () async {
      final huge = await build(cover: [cx - 0.4, cx + 0.4, cy - 0.4, cy + 0.4]);
      final spanYKm = (maxMyOf(huge) - huge.minMy) * 40075.016686;
      expect(spanYKm, lessThan(2 * 12 * 1.36 + 0.5));
      expect(huge.centerSample, isNotNull);
    });
  });
}
