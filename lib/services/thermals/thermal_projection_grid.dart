import 'dart:math' as math;
import 'dart:typed_data';

import 'thermal_dem_service.dart';

/// Projected screen-space lookup grid for rendering 2D-style Canvas thermals
/// directly on top of Mapbox's 3D terrain and pitched camera.
///
/// Sampled via a single batched Mapbox `pixelsForCoordinates` call over a
/// regular Mercator grid covering a [ThermalField], then queried synchronously
/// at 60 fps during particle advection and `Canvas.drawVertices` painting.
class ThermalProjectionGrid {
  final double minMx;
  final double maxMx;
  final double minMy;
  final double maxMy;
  final int cols;
  final int rows;
  final double viewportWidth;
  final double viewportHeight;
  final double flatWorldPx;

  final Float64List _xs;
  final Float64List _ys;
  final Uint8List _cellValid;
  final Float64List _cellPxPerM;
  final Int32List _validCells;
  final Float64List _cellCdf;
  final double _totalWeight;

  ThermalProjectionGrid._({
    required this.minMx,
    required this.maxMx,
    required this.minMy,
    required this.maxMy,
    required this.cols,
    required this.rows,
    required this.viewportWidth,
    required this.viewportHeight,
    required this.flatWorldPx,
    required Float64List xs,
    required Float64List ys,
    required Uint8List cellValid,
    required Float64List cellPxPerM,
    required Int32List validCells,
    required Float64List cellCdf,
    required double totalWeight,
  }) : _xs = xs,
       _ys = ys,
       _cellValid = cellValid,
       _cellPxPerM = cellPxPerM,
       _validCells = validCells,
       _cellCdf = cellCdf,
       _totalWeight = totalWeight;

  double get stepMx => (maxMx - minMx) / (cols - 1);
  double get stepMy => (maxMy - minMy) / (rows - 1);

  /// True when at least one grid cell projects onto the visible viewport.
  bool get hasVisibleCells => _validCells.isNotEmpty && _totalWeight > 0;

  /// Number of valid on-screen cells in the projection mesh.
  int get visibleCellCount => _validCells.length;

  /// Generates the `cols * rows` (lon, lat) sample points in row-major order
  /// spanning [field]'s Mercator bounds for a single batched Mapbox
  /// `pixelsForCoordinates` call.
  static List<(double lon, double lat)> sampleLonLatPoints(
    ThermalField field, {
    int cols = 17,
    int rows = 17,
  }) {
    final c = math.max(2, cols);
    final r = math.max(2, rows);
    final minMx = field.minMx;
    final maxMx = field.maxMx;
    final minMy = field.minMy;
    final maxMy = field.maxMy;
    final dx = (maxMx - minMx) / (c - 1);
    final dy = (maxMy - minMy) / (r - 1);
    final out = <(double, double)>[];
    for (int j = 0; j < r; j++) {
      final lat = mercatorYToLat(minMy + j * dy);
      for (int i = 0; i < c; i++) {
        final lon = mercatorXToLon(minMx + i * dx);
        out.add((lon, lat));
      }
    }
    return out;
  }

  /// Builds a [ThermalProjectionGrid] from the screen coordinates returned by
  /// `pixelsForCoordinates` for [sampleLonLatPoints].
  ///
  /// Any null entry, non-finite coordinate, or Mapbox off-screen sentinel
  /// `(-1, -1)` marks that vertex invalid so cells behind the camera or
  /// above the horizon are never drawn.
  factory ThermalProjectionGrid.fromScreenPoints({
    required double minMx,
    required double maxMx,
    required double minMy,
    required double maxMy,
    required int cols,
    required int rows,
    required double viewportWidth,
    required double viewportHeight,
    required double flatWorldPx,
    required List<(double x, double y)?> points,
  }) {
    final c = math.max(2, cols);
    final r = math.max(2, rows);
    final n = c * r;
    final xs = Float64List(n);
    final ys = Float64List(n);
    final vValid = Uint8List(n);

    final maxCoord = math.max(viewportWidth, viewportHeight) * 20.0 + 4000.0;
    for (int k = 0; k < n && k < points.length; k++) {
      final pt = points[k];
      if (pt == null) continue;
      final x = pt.$1;
      final y = pt.$2;
      if (!x.isFinite || !y.isFinite) continue;
      // Mapbox returns (-1, -1) for coordinates behind the camera.
      if (x == -1.0 && y == -1.0) continue;
      if (x.abs() > maxCoord || y.abs() > maxCoord) continue;
      xs[k] = x;
      ys[k] = y;
      vValid[k] = 1;
    }

    final cellCols = c - 1;
    final cellRows = r - 1;
    final cellCount = cellCols * cellRows;
    final cellValid = Uint8List(cellCount);
    final cellPxPerM = Float64List(cellCount);

    final stepMx = (maxMx - minMx) / cellCols;
    final stepMy = (maxMy - minMy) / cellRows;
    final maxEdgePx = math.max(viewportWidth, viewportHeight) * 2.5 + 400.0;
    final maxEdgeSq = maxEdgePx * maxEdgePx;
    const pad = 24.0;

    final validList = <int>[];
    final weightList = <double>[];
    double totalWeight = 0.0;
    // Cap per-cell weight so a giant foreground cell cannot starve the rest.
    final maxCellArea = (viewportWidth * viewportHeight) * 0.12;

    for (int j = 0; j < cellRows; j++) {
      for (int i = 0; i < cellCols; i++) {
        final k00 = j * c + i;
        final k10 = k00 + 1;
        final k01 = k00 + c;
        final k11 = k01 + 1;
        if (vValid[k00] == 0 ||
            vValid[k10] == 0 ||
            vValid[k01] == 0 ||
            vValid[k11] == 0) {
          continue;
        }

        final x00 = xs[k00], y00 = ys[k00];
        final x10 = xs[k10], y10 = ys[k10];
        final x01 = xs[k01], y01 = ys[k01];
        final x11 = xs[k11], y11 = ys[k11];

        // Guard against near-plane singularity stretches.
        final eTopSq = (x10 - x00) * (x10 - x00) + (y10 - y00) * (y10 - y00);
        final eBotSq = (x11 - x01) * (x11 - x01) + (y11 - y01) * (y11 - y01);
        final eLftSq = (x01 - x00) * (x01 - x00) + (y01 - y00) * (y01 - y00);
        final eRgtSq = (x11 - x10) * (x11 - x10) + (y11 - y10) * (y11 - y10);
        if (eTopSq > maxEdgeSq ||
            eBotSq > maxEdgeSq ||
            eLftSq > maxEdgeSq ||
            eRgtSq > maxEdgeSq) {
          continue;
        }

        final cellIdx = j * cellCols + i;
        cellValid[cellIdx] = 1;

        // Local screen pixels per Mercator unit for smooth advection speed.
        final avgX = 0.5 * (math.sqrt(eTopSq) + math.sqrt(eBotSq));
        final avgY = 0.5 * (math.sqrt(eLftSq) + math.sqrt(eRgtSq));
        final pxPerMx = stepMx > 0 ? avgX / stepMx : flatWorldPx;
        final pxPerMy = stepMy > 0 ? avgY / stepMy : flatWorldPx;
        final localPx = 0.5 * (pxPerMx + pxPerMy);
        cellPxPerM[cellIdx] = localPx.clamp(
          flatWorldPx * 0.35,
          flatWorldPx * 2.2,
        );

        // Check viewport intersection for uniform-on-screen particle spawning.
        final minX = math.min(math.min(x00, x10), math.min(x01, x11));
        final maxX = math.max(math.max(x00, x10), math.max(x01, x11));
        final minY = math.min(math.min(y00, y10), math.min(y01, y11));
        final maxY = math.max(math.max(y00, y10), math.max(y01, y11));
        if (maxX < -pad ||
            minX > viewportWidth + pad ||
            maxY < -pad ||
            minY > viewportHeight + pad) {
          continue;
        }

        // Screen-space quad area (two triangles).
        final tri1 = ((x10 - x00) * (y11 - y00) - (y10 - y00) * (x11 - x00)).abs();
        final tri2 = ((x11 - x00) * (y01 - y00) - (y11 - y00) * (x01 - x00)).abs();
        final area = (0.5 * (tri1 + tri2)).clamp(1.0, maxCellArea);
        totalWeight += area;
        validList.add(cellIdx);
        weightList.add(totalWeight);
      }
    }

    return ThermalProjectionGrid._(
      minMx: minMx,
      maxMx: maxMx,
      minMy: minMy,
      maxMy: maxMy,
      cols: c,
      rows: r,
      viewportWidth: viewportWidth,
      viewportHeight: viewportHeight,
      flatWorldPx: flatWorldPx,
      xs: xs,
      ys: ys,
      cellValid: cellValid,
      cellPxPerM: cellPxPerM,
      validCells: Int32List.fromList(validList),
      cellCdf: Float64List.fromList(weightList),
      totalWeight: totalWeight,
    );
  }

  /// Bilinearly projects normalized Web Mercator (mx, my) to screen pixels,
  /// or returns null if outside the mesh or in an invalid (behind-camera) cell.
  (double, double)? project(double mx, double my) {
    final spanX = maxMx - minMx;
    final spanY = maxMy - minMy;
    if (spanX <= 0 || spanY <= 0) return null;
    final gx = ((mx - minMx) / spanX) * (cols - 1);
    final gy = ((my - minMy) / spanY) * (rows - 1);
    if (gx < 0 || gy < 0 || gx > cols - 1 || gy > rows - 1) return null;

    final i = gx.floor().clamp(0, cols - 2);
    final j = gy.floor().clamp(0, rows - 2);
    final cellIdx = j * (cols - 1) + i;
    if (_cellValid[cellIdx] == 0) return null;

    final u = gx - i;
    final v = gy - j;
    final k00 = j * cols + i;
    final k10 = k00 + 1;
    final k01 = k00 + cols;
    final k11 = k01 + 1;

    final w00 = (1.0 - u) * (1.0 - v);
    final w10 = u * (1.0 - v);
    final w01 = (1.0 - u) * v;
    final w11 = u * v;

    final sx =
        _xs[k00] * w00 + _xs[k10] * w10 + _xs[k01] * w01 + _xs[k11] * w11;
    final sy =
        _ys[k00] * w00 + _ys[k10] * w10 + _ys[k01] * w01 + _ys[k11] * w11;
    return (sx, sy);
  }

  /// Projects a point (mx, my) and a unit Mercator flow direction
  /// (worldDx = East+, worldDy = South+ / Mercator Y+) through the 3D terrain
  /// mesh, returning the screen position, unit screen tangent, and a gentle
  /// perspective scale factor in [0.55, 1.15].
  ({double x, double y, double dirX, double dirY, double scale})? projectVector(
    double mx,
    double my,
    double worldDx,
    double worldDy,
  ) {
    final head = project(mx, my);
    if (head == null) return null;
    final sx = head.$1;
    final sy = head.$2;

    final eps = math.min(stepMx, stepMy) * 0.15;
    if (eps <= 0) return null;

    double dx;
    double dy;
    final prev = project(mx - worldDx * eps, my - worldDy * eps);
    if (prev != null) {
      dx = sx - prev.$1;
      dy = sy - prev.$2;
    } else {
      final next = project(mx + worldDx * eps, my + worldDy * eps);
      if (next == null) return null;
      dx = next.$1 - sx;
      dy = next.$2 - sy;
    }

    final dist = math.sqrt(dx * dx + dy * dy);
    if (dist < 1e-4) return null;

    final flatDist = eps * flatWorldPx;
    final scale = flatDist > 1e-4
        ? (dist / flatDist).clamp(0.55, 1.15)
        : 1.0;

    return (
      x: sx,
      y: sy,
      dirX: dx / dist,
      dirY: dy / dist,
      scale: scale,
    );
  }

  /// Local screen pixels per Mercator unit at (mx, my), so particles glide at
  /// a smooth, consistent visual speed from foreground to horizon.
  double localPxPerMercator(double mx, double my) {
    final spanX = maxMx - minMx;
    final spanY = maxMy - minMy;
    if (spanX <= 0 || spanY <= 0) return flatWorldPx;
    final gx = ((mx - minMx) / spanX) * (cols - 1);
    final gy = ((my - minMy) / spanY) * (rows - 1);
    if (gx < 0 || gy < 0 || gx > cols - 1 || gy > rows - 1) return flatWorldPx;
    final i = gx.floor().clamp(0, cols - 2);
    final j = gy.floor().clamp(0, rows - 2);
    final cellIdx = j * (cols - 1) + i;
    if (_cellValid[cellIdx] == 0) return flatWorldPx;
    return _cellPxPerM[cellIdx];
  }

  /// Samples a random Mercator (mx, my) weighted by on-screen cell area so
  /// particle density looks uniform across the pitched 3D viewport, matching
  /// the 2D overlay.
  (double, double)? sampleVisibleMercator(math.Random rng) {
    if (!hasVisibleCells) return null;
    final cellCols = cols - 1;
    final dx = stepMx;
    final dy = stepMy;

    for (int attempt = 0; attempt < 3; attempt++) {
      final target = rng.nextDouble() * _totalWeight;
      // Binary search in _cellCdf.
      int lo = 0;
      int hi = _cellCdf.length - 1;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (_cellCdf[mid] < target) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      final cellIdx = _validCells[lo];
      final j = cellIdx ~/ cellCols;
      final i = cellIdx - j * cellCols;
      final mx = minMx + (i + rng.nextDouble()) * dx;
      final my = minMy + (j + rng.nextDouble()) * dy;
      final pt = project(mx, my);
      if (pt != null &&
          pt.$1 >= -24 &&
          pt.$1 <= viewportWidth + 24 &&
          pt.$2 >= -24 &&
          pt.$2 <= viewportHeight + 24) {
        return (mx, my);
      }
    }
    return null;
  }
}
