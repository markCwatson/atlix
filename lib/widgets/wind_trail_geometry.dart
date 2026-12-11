import 'dart:typed_data';

import '../services/wind_particle_system.dart';

/// Builds tapered "comet" streak geometry for every visible wind particle into
/// preallocated typed arrays (no per-frame allocation, no dart:ui dependency).
///
/// Each streak is a kite: a transparent tail tip, two head shoulders and a
/// pointed head tip, drawn as two triangles with per-vertex alpha so the tail
/// fades softly into the map and the head stays crisp and bright.
class WindTrailGeometry {
  static const int verticesPerTrail = 4;
  static const int indicesPerTrail = 6;

  /// Outline (shadow) positions; [lightPositions] is the narrower bright streak.
  final Float32List positions;
  final Float32List lightPositions;
  final Int32List lightColors;
  final Int32List shadowColors;
  final Uint16List indices;

  int vertexCount = 0;
  int indexCount = 0;

  /// Half-width of the streak at the head (px), and the extra outline width.
  final double headHalfWidth;
  final double shadowExtra;

  /// Peak opacity of the white streak / dark outline.
  final double lightOpacity;
  final double shadowOpacity;

  WindTrailGeometry({
    required int capacity,
    this.headHalfWidth = 1.5,
    this.shadowExtra = 1.1,
    this.lightOpacity = 0.9,
    this.shadowOpacity = 0.4,
  }) : positions = Float32List(capacity * verticesPerTrail * 2),
       lightPositions = Float32List(capacity * verticesPerTrail * 2),
       lightColors = Int32List(capacity * verticesPerTrail),
       shadowColors = Int32List(capacity * verticesPerTrail),
       indices = Uint16List(capacity * indicesPerTrail) {
    for (var i = 0; i < capacity; i++) {
      final v = i * verticesPerTrail;
      final k = i * indicesPerTrail;
      // tail=0, left=1, right=2, tip=3
      indices[k] = v;
      indices[k + 1] = v + 1;
      indices[k + 2] = v + 2;
      indices[k + 3] = v + 1;
      indices[k + 4] = v + 3;
      indices[k + 5] = v + 2;
    }
  }

  int get capacity => positions.length ~/ (verticesPerTrail * 2);

  /// Fill the buffers from [system]. Particles that are invisible, off-screen
  /// or whose streak straddles the wrap seam are skipped, so a wrap never
  /// draws a line across the map. Returns the number of streaks written.
  int build(WindParticleSystem system) {
    var n = 0;
    final len = system.trailLength;
    final w = system.width;
    final h = system.height;
    if (len <= 0) {
      vertexCount = 0;
      indexCount = 0;
      return 0;
    }
    final dx = system.dirX;
    final dy = system.dirY;
    // perpendicular
    final nx = -dy;
    final ny = dx;
    final hw = headHalfWidth;
    final sw = headHalfWidth + shadowExtra;
    final cap = capacity;

    for (var i = 0; i < system.count && n < cap; i++) {
      final a = system.alpha(i);
      if (a < 0.02) continue;
      if (system.isTrailBroken(i)) continue;
      final hx = system.x(i);
      final hy = system.y(i);
      final tx = hx - dx * len;
      final ty = hy - dy * len;
      // Cull when both ends are off-screen on the same side.
      if ((hx < -4 && tx < -4) ||
          (hx > w + 4 && tx > w + 4) ||
          (hy < -4 && ty < -4) ||
          (hy > h + 4 && ty > h + 4)) {
        continue;
      }

      final p = n * verticesPerTrail * 2;
      final c = n * verticesPerTrail;
      // Outline (shadow) is wider and extends a hair past the head.
      _write(
        positions,
        p,
        tx,
        ty,
        hx + nx * sw,
        hy + ny * sw,
        hx - nx * sw,
        hy - ny * sw,
        hx + dx * (sw * 1.2),
        hy + dy * (sw * 1.2),
      );
      _write(
        lightPositions,
        p,
        tx,
        ty,
        hx + nx * hw,
        hy + ny * hw,
        hx - nx * hw,
        hy - ny * hw,
        hx + dx * (hw * 1.2),
        hy + dy * (hw * 1.2),
      );
      final la = (a * lightOpacity * 255).round();
      final sa = (a * shadowOpacity * 255).round();
      lightColors[c] = 0x00FFFFFF;
      lightColors[c + 1] = (la << 24) | 0xFFFFFF;
      lightColors[c + 2] = (la << 24) | 0xFFFFFF;
      lightColors[c + 3] = (la << 24) | 0xFFFFFF;
      shadowColors[c] = 0x00000000;
      shadowColors[c + 1] = sa << 24;
      shadowColors[c + 2] = sa << 24;
      shadowColors[c + 3] = sa << 24;
      n++;
    }
    vertexCount = n * verticesPerTrail;
    indexCount = n * indicesPerTrail;
    return n;
  }

  void _write(
    Float32List positions,
    int p,
    double tx,
    double ty,
    double lx,
    double ly,
    double rx,
    double ry,
    double ex,
    double ey,
  ) {
    positions[p] = tx;
    positions[p + 1] = ty;
    positions[p + 2] = lx;
    positions[p + 3] = ly;
    positions[p + 4] = rx;
    positions[p + 5] = ry;
    positions[p + 6] = ex;
    positions[p + 7] = ey;
  }
}
