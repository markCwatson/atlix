import 'dart:math' as math;
import 'dart:typed_data';

import 'package:atlix/services/thermals/thermal_dem_service.dart';
import 'package:atlix/services/thermals/thermal_model.dart';
import 'package:atlix/services/thermals/thermal_projection_grid.dart';
import 'package:atlix/widgets/thermals/thermal_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ThermalField _sampleField() {
  const nx = 6;
  const ny = 6;
  final n = nx * ny;
  final tx = Float32List(n);
  final ty = Float32List(n);
  final wx = Float32List(n);
  final wy = Float32List(n);
  final pool = Float32List(n);
  final kind = Uint8List(n);
  for (int i = 0; i < n; i++) {
    tx[i] = 1.2;
    ty[i] = -0.6;
    wx[i] = 2.0;
    wy[i] = 0.0;
    kind[i] = 0; // falling
  }
  return ThermalField(
    minMx: 0.320,
    minMy: 0.355,
    stepMx: 0.001,
    stepMy: 0.001,
    nx: nx,
    ny: ny,
    cellMeters: 30.0,
    utcTime: DateTime.utc(2027, 1, 1, 12),
    tx: tx,
    ty: ty,
    wx: wx,
    wy: wy,
    pool: pool,
    kind: kind,
    hasTerrain: true,
    hasWind: true,
    centerSample: null,
  );
}

void main() {
  group('ThermalProjectionGrid', () {
    test('sampleLonLatPoints spans field bounds in row-major order', () {
      final field = _sampleField();
      final pts = ThermalProjectionGrid.sampleLonLatPoints(field, cols: 5, rows: 4);
      expect(pts.length, 20);
      expect(lonToMercatorX(pts.first.$1), closeTo(field.minMx, 1e-9));
      expect(latToMercatorY(pts.first.$2), closeTo(field.minMy, 1e-9));
      expect(lonToMercatorX(pts.last.$1), closeTo(field.maxMx, 1e-9));
      expect(latToMercatorY(pts.last.$2), closeTo(field.maxMy, 1e-9));
    });

    test('bilinearly projects interior points and computes screen tangents', () {
      // Perspective trapezoid: narrower at top (y=120, x in 100..300),
      // wider at bottom (y=720, x in 0..400).
      const cols = 5;
      const rows = 5;
      final pts = <(double, double)?>[];
      for (int j = 0; j < rows; j++) {
        final v = j / (rows - 1);
        final y = 120.0 + v * 600.0;
        final left = 100.0 * (1.0 - v);
        final right = 300.0 + 100.0 * v;
        for (int i = 0; i < cols; i++) {
          final u = i / (cols - 1);
          pts.add((left + u * (right - left), y));
        }
      }

      final grid = ThermalProjectionGrid.fromScreenPoints(
        minMx: 0.320,
        maxMx: 0.325,
        minMy: 0.355,
        maxMy: 0.360,
        cols: cols,
        rows: rows,
        viewportWidth: 400,
        viewportHeight: 800,
        flatWorldPx: 80000,
        points: pts,
      );

      expect(grid.hasVisibleCells, isTrue);
      expect(grid.visibleCellCount, 16);

      final center = grid.project(0.3225, 0.3575);
      expect(center, isNotNull);
      expect(center!.$1, closeTo(200.0, 1e-3));
      expect(center.$2, closeTo(420.0, 1e-3));

      // Eastward vector should point right (+x, ~0 y) in screen space.
      final eastVec = grid.projectVector(0.3225, 0.3575, 1.0, 0.0);
      expect(eastVec, isNotNull);
      expect(eastVec!.dirX, greaterThan(0.99));
      expect(eastVec.dirY.abs(), lessThan(0.05));

      // Perspective scale is smaller near the horizon than in the foreground.
      final farVec = grid.projectVector(0.3225, 0.3555, 1.0, 0.0);
      final nearVec = grid.projectVector(0.3225, 0.3595, 1.0, 0.0);
      expect(farVec, isNotNull);
      expect(nearVec, isNotNull);
      expect(farVec!.scale, lessThanOrEqualTo(nearVec!.scale));

      // Out-of-bounds returns null.
      expect(grid.project(0.300, 0.3575), isNull);
    });

    test('rejects behind-camera (-1, -1) and null vertices cleanly', () {
      const cols = 3;
      const rows = 3;
      final pts = <(double, double)?>[
        (-1.0, -1.0), null, (200.0, 100.0),
        (50.0, 300.0), (150.0, 300.0), (250.0, 300.0),
        (0.0, 600.0), (150.0, 600.0), (300.0, 600.0),
      ];
      final grid = ThermalProjectionGrid.fromScreenPoints(
        minMx: 0.0,
        maxMx: 1.0,
        minMy: 0.0,
        maxMy: 1.0,
        cols: cols,
        rows: rows,
        viewportWidth: 400,
        viewportHeight: 800,
        flatWorldPx: 800,
        points: pts,
      );

      // Top row cells have invalid corners -> return null.
      expect(grid.project(0.25, 0.25), isNull);
      expect(grid.project(0.75, 0.25), isNull);
      // Bottom row cells are valid.
      expect(grid.project(0.25, 0.75), isNotNull);
      expect(grid.project(0.75, 0.75), isNotNull);
      expect(grid.visibleCellCount, 2);

      final rng = math.Random(1);
      for (int k = 0; k < 20; k++) {
        final s = grid.sampleVisibleMercator(rng);
        expect(s, isNotNull);
        expect(s!.$2, greaterThanOrEqualTo(0.5));
      }
    });

    testWidgets('ThermalOverlay renders in 3D mode when projection is provided', (
      tester,
    ) async {
      final field = _sampleField();
      final cam = ValueNotifier(
        const ThermalCamera(
          centerLat: 45.585,
          centerLon: -63.57,
          zoom: 14,
          pitchDeg: 60,
        ),
      );
      final proj = ValueNotifier<ThermalProjectionGrid?>(null);

      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 390,
            height: 844,
            child: ThermalOverlay(
              mode: ThermalDisplayMode.animated,
              field: field,
              cameraListenable: cam,
              projectionListenable: proj,
              requireProjection: true,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 32));
      expect(find.byType(ThermalOverlay), findsOneWidget);

      // Supply a valid projection grid and pump a few frames.
      const cols = 4;
      const rows = 4;
      final pts = <(double, double)?>[
        for (int j = 0; j < rows; j++)
          for (int i = 0; i < cols; i++)
            (i * 130.0, 100.0 + j * 220.0),
      ];
      proj.value = ThermalProjectionGrid.fromScreenPoints(
        minMx: field.minMx,
        maxMx: field.maxMx,
        minMy: field.minMy,
        maxMy: field.maxMy,
        cols: cols,
        rows: rows,
        viewportWidth: 390,
        viewportHeight: 844,
        flatWorldPx: cam.value.worldPx,
        points: pts,
      );
      await tester.pump(const Duration(milliseconds: 32));
      await tester.pump(const Duration(milliseconds: 32));
      expect(tester.takeException(), isNull);

      cam.dispose();
      proj.dispose();
    });
  });
}
