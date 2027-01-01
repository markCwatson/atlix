import 'dart:convert';
import 'dart:math' as math;

import 'thermal_dem_service.dart';
import 'thermal_model.dart';

/// Pitch (degrees) at or above which the flat 2D Canvas overlays are
/// replaced by Mapbox style layers draped on the terrain.
const double kThermalTerrainEnterPitchDeg = 5.0;

/// Pitch (degrees) below which draped rendering switches back to the 2D
/// Canvas overlay (hysteresis so the switch does not flicker near 5 deg).
const double kThermalTerrainExitPitchDeg = 3.0;

/// True when thermals (and the wind overlay) must be drawn as Mapbox style
/// layers draped on the ground instead of the flat screen-space Canvas.
///
/// The Canvas overlays project Web Mercator straight to screen pixels and
/// ignore pitch, terrain elevation and the horizon, so in a pitched or 3D
/// view they spill into the sky. Mapbox draws style layers on the terrain
/// surface and clips them at the horizon.
bool thermalUsesTerrainLayers({
  required double pitchDeg,
  required bool terrain3d,
  required bool currentlyDraped,
}) {
  if (terrain3d) return true;
  if (currentlyDraped) return pitchDeg >= kThermalTerrainExitPitchDeg;
  return pitchDeg >= kThermalTerrainEnterPitchDeg;
}

/// How much wider than the flat viewport the thermal grid should be when the
/// camera is pitched: a pitched view sees ground far beyond the flat
/// viewport toward the horizon.
double thermalCoverageScale(double pitchDeg, bool terrain3d) {
  final p = terrain3d ? math.max(pitchDeg, 40.0) : pitchDeg;
  if (p < kThermalTerrainEnterPitchDeg) return 1.0;
  return (1.0 + (p / 60.0) * 1.4).clamp(1.0, 2.4);
}

/// True when the ground visible on the map reaches past the thermal field
/// [fieldMinMx..fieldMaxMx] x [fieldMinMy..fieldMaxMy], so the field has to
/// be rebuilt to cover it. Used after the camera settles in a pitched / 3D
/// view: the visible ground there can extend well beyond the field that was
/// built for the flat view, which leaves the draped streaks in a patch in
/// the middle of the screen.
///
/// [slack] is a fraction of the visible span allowed to stick out before a
/// rebuild is worth it (streaks just past the field edge are not missed).
/// Returns false for non-finite or empty visible bounds.
bool thermalFieldMissesVisibleGround({
  required double fieldMinMx,
  required double fieldMaxMx,
  required double fieldMinMy,
  required double fieldMaxMy,
  required double visMinMx,
  required double visMaxMx,
  required double visMinMy,
  required double visMaxMy,
  double slack = 0.03,
}) {
  final vals = [
    fieldMinMx,
    fieldMaxMx,
    fieldMinMy,
    fieldMaxMy,
    visMinMx,
    visMaxMx,
    visMinMy,
    visMaxMy,
  ];
  if (!vals.every((v) => v.isFinite)) return false;
  final vx0 = math.min(visMinMx, visMaxMx);
  final vx1 = math.max(visMinMx, visMaxMx);
  final vy0 = math.min(visMinMy, visMaxMy);
  final vy1 = math.max(visMinMy, visMaxMy);
  final vw = vx1 - vx0;
  final vh = vy1 - vy0;
  if (vw <= 0 || vh <= 0) return false;
  final fx0 = math.min(fieldMinMx, fieldMaxMx);
  final fx1 = math.max(fieldMinMx, fieldMaxMx);
  final fy0 = math.min(fieldMinMy, fieldMaxMy);
  final fy1 = math.max(fieldMinMy, fieldMaxMy);
  return vx0 < fx0 - vw * slack ||
      vx1 > fx1 + vw * slack ||
      vy0 < fy0 - vh * slack ||
      vy1 > fy1 + vh * slack;
}

/// Particle count for draped flow so the density on screen stays roughly
/// constant when the pitched view (or a zoom-out) shows more ground.
/// [areaRatio] is the visible ground area divided by the flat viewport
/// area, both in normalized Mercator. Capped at [maxCount].
int drapedParticleCount({
  required int baseCount,
  required double areaRatio,
  int maxCount = 1500,
}) {
  if (!areaRatio.isFinite || areaRatio <= 1.0) return baseCount;
  final n = (baseCount * math.sqrt(areaRatio) * math.sqrt(areaRatio)).round();
  return n.clamp(baseCount, math.max(baseCount, maxCount));
}

/// Colour bucket of a draped streak or arrow.
enum DrapedFlowKind { rising, falling, switching, wind }

const double _degPerM = 1.0 / 111320.0;

double _r6(double v) => (v * 1e6).roundToDouble() / 1e6;

List<double> _offsetLonLat(
  double lon,
  double lat,
  double eastM,
  double northM,
) {
  final cosLat = math.max(math.cos(lat * math.pi / 180.0), 0.05);
  return [
    _r6(lon + eastM * _degPerM / cosLat),
    _r6(lat + northM * _degPerM),
  ];
}

/// One animated particle for draped (3D) flow rendering, stored in
/// normalized Web Mercator coordinates so it stays anchored to the ground.
class DrapedFlowParticle {
  double mx = 0;
  double my = 0;
  double age = 0;
  double maxAge = 2;
  bool isWind = false;
}

/// Builds GeoJSON for thermals drawn as Mapbox line layers that Mapbox
/// drapes on 3D terrain. Pure Dart so it can be unit tested.
class DrapedFlowBuilder {
  DrapedFlowBuilder({int seed = 7}) : _rng = math.Random(seed);

  final math.Random _rng;
  final List<DrapedFlowParticle> particles = [];
  ThermalField? _seededField;

  static const double _earthCircumferenceM = 40075016.686;

  /// Ground metres per logical pixel at [lat] and [zoom] (512 px tiles).
  static double metersPerPixel(double lat, double zoom) =>
      _earthCircumferenceM *
      math.cos(lat * math.pi / 180.0) /
      (512.0 * math.pow(2.0, zoom));

  double _windShare(ThermalField f) {
    if (!f.hasTerrain) return f.hasWind ? 1.0 : 0.0;
    if (!f.hasWind) return 0.0;
    return (f.centerSample?.windDominates ?? false) ? 0.45 : 0.28;
  }

  /// Ground area (normalized Mercator) where particles live. The thermal
  /// field is computed with a margin and, when pitched, expanded well past
  /// the flat viewport, so seeding over the whole field spreads particles
  /// off screen and thins the visible streaks. Null means the whole field.
  double? _sMinMx, _sMaxMx, _sMinMy, _sMaxMy;

  /// Visible ground bounds in normalized Mercator (any corner order).
  /// Pass null to fall back to the whole field.
  void setSpawnBounds(double? a, double? b, double? c, double? d) {
    if (a == null || b == null || c == null || d == null) {
      _sMinMx = _sMaxMx = _sMinMy = _sMaxMy = null;
      return;
    }
    _sMinMx = math.min(a, b);
    _sMaxMx = math.max(a, b);
    _sMinMy = math.min(c, d);
    _sMaxMy = math.max(c, d);
  }

  /// Spawn rectangle clipped to [f], or the field when no usable overlap.
  List<double> spawnRect(ThermalField f) {
    final a = _sMinMx;
    if (a == null) return [f.minMx, f.maxMx, f.minMy, f.maxMy];
    final x0 = math.max(f.minMx, a);
    final x1 = math.min(f.maxMx, _sMaxMx!);
    final y0 = math.max(f.minMy, _sMinMy!);
    final y1 = math.min(f.maxMy, _sMaxMy!);
    if (x1 - x0 < 1e-9 || y1 - y0 < 1e-9) {
      return [f.minMx, f.maxMx, f.minMy, f.maxMy];
    }
    // Pad slightly so streaks drifting in from just off screen exist.
    final px = (x1 - x0) * 0.06;
    final py = (y1 - y0) * 0.06;
    return [
      math.max(f.minMx, x0 - px),
      math.min(f.maxMx, x1 + px),
      math.max(f.minMy, y0 - py),
      math.min(f.maxMy, y1 + py),
    ];
  }

  bool _inSpawn(ThermalField f, double mx, double my) {
    final r = spawnRect(f);
    return mx >= r[0] && mx <= r[1] && my >= r[2] && my <= r[3];
  }

  void _respawn(
    DrapedFlowParticle p,
    ThermalField f, {
    required bool randomAge,
    int? index,
  }) {
    final r = spawnRect(f);
    p.mx = r[0] + _rng.nextDouble() * (r[1] - r[0]);
    p.my = r[2] + _rng.nextDouble() * (r[3] - r[2]);
    p.maxAge = 1.6 + _rng.nextDouble() * 1.8;
    p.age = randomAge ? _rng.nextDouble() * p.maxAge : 0.0;
    if (index != null && particles.isNotEmpty) {
      p.isWind = (index / particles.length) < _windShare(f);
    }
  }

  /// Makes sure the particle set matches [field] and [count].
  void reconcile(ThermalField field, int count) {
    if (particles.length != count) {
      particles
        ..clear()
        ..addAll(List.generate(count, (_) => DrapedFlowParticle()));
      for (int i = 0; i < count; i++) {
        _respawn(particles[i], field, randomAge: true, index: i);
      }
      _seededField = field;
      return;
    }
    if (!identical(_seededField, field)) {
      final share = _windShare(field);
      for (int i = 0; i < particles.length; i++) {
        final p = particles[i];
        p.isWind = (i / particles.length) < share;
        if (!field.containsMercator(p.mx, p.my) ||
            !_inSpawn(field, p.mx, p.my)) {
          _respawn(p, field, randomAge: true);
        }
      }
      _seededField = field;
    }
  }

  /// Advances every particle by [dt] seconds along the thermal (or wind)
  /// flow, mirroring the 2D overlay's drift speed in screen pixels.
  void step(ThermalField field, double dt, double zoom) {
    final worldPx = 512.0 * math.pow(2.0, zoom);
    for (int i = 0; i < particles.length; i++) {
      final p = particles[i];
      p.age += dt;
      if (p.age >= p.maxAge ||
          !field.containsMercator(p.mx, p.my) ||
          !_inSpawn(field, p.mx, p.my)) {
        _respawn(p, field, randomAge: false);
        continue;
      }
      final flow = field.sampleMercator(p.mx, p.my);
      if (flow == null) {
        _respawn(p, field, randomAge: false);
        continue;
      }
      final vx = p.isWind ? flow.wx : flow.tx;
      final vy = p.isWind ? flow.wy : flow.ty;
      final speed = math.sqrt(vx * vx + vy * vy);
      if (speed < 0.04) {
        p.age += dt * 1.5;
        continue;
      }
      final pxPerSec = (p.isWind ? 24.0 + speed * 14.0 : 18.0 + speed * 28.0)
          .clamp(14.0, 96.0);
      final stepM = (pxPerSec * dt) / worldPx;
      p.mx += (vx / speed) * stepM;
      p.my -= (vy / speed) * stepM; // north is decreasing Mercator Y
    }
  }

  /// GeoJSON FeatureCollection of short streaks behind each particle head,
  /// traced backward along the flow so curved flows bend. Coordinates run
  /// tail to head so line-progress 1 is the head. Properties: k (kind name)
  /// and a (opacity 0..1).
  String flowGeoJson(ThermalField field, double zoom, {double zoomAlpha = 1}) {
    final midLat = mercatorYToLat((field.minMy + field.maxMy) / 2);
    final mpp = metersPerPixel(midLat, zoom);
    final features = <Map<String, Object?>>[];
    for (final p in particles) {
      final flow = field.sampleMercator(p.mx, p.my);
      if (flow == null) continue;
      final vx = p.isWind ? flow.wx : flow.tx;
      final vy = p.isWind ? flow.wy : flow.ty;
      final speed = math.sqrt(vx * vx + vy * vy);
      if (speed < 0.05) continue;
      final lifeFrac = (p.age / p.maxAge).clamp(0.0, 1.0);
      final env = math.sin(math.pi * lifeFrac);
      final strength = p.isWind
          ? (0.45 + speed * 0.08).clamp(0.45, 0.85)
          : (0.55 + speed * 0.25).clamp(0.55, 0.95);
      // Keep a floor so streaks stay readable for most of their life; the
      // 2D Canvas can afford faint streaks because it draws ~1,800 of them.
      final alpha = ((0.35 + 0.65 * env * strength) * zoomAlpha).clamp(0.0, 1.0);
      if (alpha < 0.05) continue;
      final lenPx = p.isWind
          ? (20.0 + speed * 4.0).clamp(20.0, 44.0)
          : (20.0 + speed * 14.0).clamp(20.0, 46.0);
      final lenM = lenPx * mpp;

      final pts = <List<double>>[
        [_r6(mercatorXToLon(p.mx)), _r6(mercatorYToLat(p.my))],
      ];
      var mx = p.mx;
      var my = p.my;
      const segs = 3;
      final segM = lenM / segs;
      for (int s = 0; s < segs; s++) {
        final f = field.sampleMercator(mx, my);
        var dx = vx;
        var dy = vy;
        if (f != null) {
          final fx = p.isWind ? f.wx : f.tx;
          final fy = p.isWind ? f.wy : f.ty;
          if (math.sqrt(fx * fx + fy * fy) > 1e-6) {
            dx = fx;
            dy = fy;
          }
        } else if (s > 0) {
          break;
        }
        final n = math.sqrt(dx * dx + dy * dy);
        if (n < 1e-9) break;
        dx /= n;
        dy /= n;
        final lon = mercatorXToLon(mx);
        final lat = mercatorYToLat(my);
        final back = _offsetLonLat(lon, lat, -dx * segM, -dy * segM);
        mx = lonToMercatorX(back[0]);
        my = latToMercatorY(back[1]);
        pts.add(back);
      }
      if (pts.length < 2) continue;
      final kind = p.isWind
          ? DrapedFlowKind.wind
          : switch (flow.kind) {
              ThermalKind.rising => DrapedFlowKind.rising,
              ThermalKind.falling => DrapedFlowKind.falling,
              ThermalKind.switching => DrapedFlowKind.switching,
            };
      features.add({
        'type': 'Feature',
        'properties': {'k': kind.name, 'a': _r6(alpha)},
        'geometry': {
          'type': 'LineString',
          'coordinates': pts.reversed.toList(),
        },
      });
    }
    return jsonEncode({'type': 'FeatureCollection', 'features': features});
  }


  /// Seconds for one grid streak to slide along its trace, fade, and
  /// restart at its cell.
  static const double gridFlowPeriodSec = 2.4;

  double _gridTime = 0;

  /// Advances the per-cell phase used by [gridFlowGeoJson].
  void stepGridFlow(double dt) {
    if (dt.isFinite && dt > 0) _gridTime += dt;
  }

  /// Same stride Arrows uses, so Flow sits on the same geographic grid.
  static int arrowGridStride(ThermalField field, double zoom) {
    final cellPx = field.stepMx * 512.0 * math.pow(2.0, zoom);
    return (48.0 / math.max(cellPx, 1.0)).round().clamp(1, 6);
  }

  /// Deterministic 0..1 hash for a grid cell.
  static double gridCellHash(int i, int j, int salt) {
    var h = (i * 374761393 + j * 668265263 + salt * 1442695041) & 0x7fffffff;
    h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff;
    h = (h ^ (h >> 16)) & 0x7fffffff;
    return h / 0x7fffffff;
  }

  /// Anchor of the streak for grid cell ([i], [j]): the Arrows grid point
  /// plus a small deterministic jitter, kept inside the cell.
  List<double> gridFlowAnchor(ThermalField field, int i, int j, int stride) {
    final jx = (gridCellHash(i, j, 1) - 0.5) * 0.45 * stride;
    final jy = (gridCellHash(i, j, 2) - 0.5) * 0.45 * stride;
    return [
      field.minMx + (i + jx) * field.stepMx,
      field.minMy + (j + jy) * field.stepMy,
    ];
  }

  /// Phase 0..1 of cell ([i], [j]) at the current animation time.
  double gridFlowPhase(int i, int j) {
    final offset = gridCellHash(i, j, 3);
    final p = _gridTime / gridFlowPeriodSec + offset;
    return p - p.floorToDouble();
  }

  /// Animated Flow streaks fixed to the Arrows grid. One streak per grid
  /// cell that Arrows would draw, so coverage matches Arrows from the near
  /// ground to the horizon. Each streak is a short trace along the local
  /// flow, starting at the cell, and slides along that trace as its phase
  /// advances, fading out before it restarts at the cell.
  String gridFlowGeoJson(ThermalField field, double zoom, {double zoomAlpha = 1}) {
    final stride = arrowGridStride(field, zoom);
    final mpp = metersPerPixel(
      mercatorYToLat((field.minMy + field.maxMy) / 2),
      zoom,
    );
    final features = <Map<String, Object?>>[];
    for (int j = 1; j < field.ny - 1; j += stride) {
      for (int i = 1; i < field.nx - 1; i += stride) {
        final q = j * field.nx + i;
        final tvx = field.tx[q];
        final tvy = field.ty[q];
        final tSpd = math.sqrt(tvx * tvx + tvy * tvy);
        final wvx = field.wx[q];
        final wvy = field.wy[q];
        final wSpd = math.sqrt(wvx * wvx + wvy * wvy);
        final drawThermal = field.hasTerrain && tSpd >= 0.08;
        final vx = drawThermal ? tvx : wvx;
        final vy = drawThermal ? tvy : wvy;
        final spd = drawThermal ? tSpd : wSpd;
        if (spd < 0.08) continue;
        final ex = vx / spd;
        final nyv = vy / spd;
        final anchor = gridFlowAnchor(field, i, j, stride);
        final phase = gridFlowPhase(i, j);
        final tracePx = (36.0 + spd * 8.0).clamp(36.0, 64.0);
        final streakPx = (18.0 + spd * 6.0).clamp(18.0, 32.0);
        final travelPx = math.max(tracePx - streakPx, 4.0);
        final startPx = phase * travelPx;
        final endPx = startPx + streakPx;
        final env = math.sin(math.pi * phase);
        final alpha = ((0.42 + 0.58 * env) * zoomAlpha).clamp(0.0, 1.0);
        if (alpha < 0.05) continue;
        final lon = mercatorXToLon(anchor[0]);
        final lat = mercatorYToLat(anchor[1]);
        final tail = _offsetLonLat(lon, lat, ex * startPx * mpp, nyv * startPx * mpp);
        final head = _offsetLonLat(lon, lat, ex * endPx * mpp, nyv * endPx * mpp);
        final kVal = field.kind[q];
        final kind = !drawThermal
            ? DrapedFlowKind.wind
            : (kVal == 1
                  ? DrapedFlowKind.rising
                  : (kVal == 2
                        ? DrapedFlowKind.switching
                        : DrapedFlowKind.falling));
        features.add({
          'type': 'Feature',
          'properties': {'k': kind.name, 'a': _r6(alpha)},
          'geometry': {
            'type': 'LineString',
            'coordinates': [
              [_r6(tail[0]), _r6(tail[1])],
              [_r6(head[0]), _r6(head[1])],
            ],
          },
        });
      }
    }
    return jsonEncode({'type': 'FeatureCollection', 'features': features});
  }

  /// GeoJSON of static arrows on a grid (Arrows mode), with arrowheads.
  /// Same placement rule as the 2D arrows: thermal flow when terrain drives
  /// it, otherwise ground wind.
  String arrowsGeoJson(ThermalField field, double zoom) {
    final cellPx = field.stepMx * 512.0 * math.pow(2.0, zoom);
    final stride = (48.0 / math.max(cellPx, 1.0)).round().clamp(1, 6);
    final mpp = metersPerPixel(
      mercatorYToLat((field.minMy + field.maxMy) / 2),
      zoom,
    );
    final features = <Map<String, Object?>>[];

    for (int j = 1; j < field.ny - 1; j += stride) {
      final my = field.minMy + j * field.stepMy;
      for (int i = 1; i < field.nx - 1; i += stride) {
        final mx = field.minMx + i * field.stepMx;
        final q = j * field.nx + i;
        final tvx = field.tx[q];
        final tvy = field.ty[q];
        final tSpd = math.sqrt(tvx * tvx + tvy * tvy);
        final wvx = field.wx[q];
        final wvy = field.wy[q];
        final wSpd = math.sqrt(wvx * wvx + wvy * wvy);
        final drawThermal = field.hasTerrain && tSpd >= 0.08;
        final vx = drawThermal ? tvx : wvx;
        final vy = drawThermal ? tvy : wvy;
        final spd = drawThermal ? tSpd : wSpd;
        if (spd < 0.08) continue;
        final ex = vx / spd;
        final nyv = vy / spd;
        final len = (12.0 + spd * 7.5).clamp(12.0, 26.0) * mpp;
        final lon = mercatorXToLon(mx);
        final lat = mercatorYToLat(my);
        final tail = _offsetLonLat(lon, lat, -ex * len * 0.5, -nyv * len * 0.5);
        final head = _offsetLonLat(lon, lat, ex * len * 0.5, nyv * len * 0.5);
        final wl = 5.5 * mpp;
        final px = -nyv;
        final py = ex;
        final left = _offsetLonLat(
          head[0],
          head[1],
          -ex * wl + px * wl * 0.65,
          -nyv * wl + py * wl * 0.65,
        );
        final right = _offsetLonLat(
          head[0],
          head[1],
          -ex * wl - px * wl * 0.65,
          -nyv * wl - py * wl * 0.65,
        );
        final kVal = field.kind[q];
        final kind = !drawThermal
            ? DrapedFlowKind.wind
            : (kVal == 1
                  ? DrapedFlowKind.rising
                  : (kVal == 2
                        ? DrapedFlowKind.switching
                        : DrapedFlowKind.falling));
        features.add({
          'type': 'Feature',
          'properties': {'k': kind.name, 'a': 0.9},
          'geometry': {
            'type': 'MultiLineString',
            'coordinates': [
              [tail, head],
              [left, head, right],
            ],
          },
        });
      }
    }
    return jsonEncode({'type': 'FeatureCollection', 'features': features});
  }
}

/// Animated ground-wind streaks draped on terrain for the wind overlay in a
/// pitched / 3D view. The 2D wind overlay is a screen-space particle sheet,
/// so in 3D it would paint over the sky the same way the thermals did.
class DrapedWindBuilder {
  DrapedWindBuilder({int seed = 11}) : _rng = math.Random(seed);

  final math.Random _rng;
  final List<DrapedFlowParticle> particles = [];

  /// Bounds in normalized Mercator.
  double minMx = 0, maxMx = 1, minMy = 0, maxMy = 1;

  void setBounds(double a, double b, double c, double d) {
    final changed = a != minMx || b != maxMx || c != minMy || d != maxMy;
    minMx = a;
    maxMx = b;
    minMy = c;
    maxMy = d;
    if (changed) {
      for (final p in particles) {
        if (!_inside(p)) _respawn(p, randomAge: true);
      }
    }
  }

  bool _inside(DrapedFlowParticle p) =>
      p.mx >= minMx && p.mx <= maxMx && p.my >= minMy && p.my <= maxMy;

  void _respawn(DrapedFlowParticle p, {required bool randomAge}) {
    p.mx = minMx + _rng.nextDouble() * (maxMx - minMx);
    p.my = minMy + _rng.nextDouble() * (maxMy - minMy);
    p.maxAge = 2.0 + _rng.nextDouble() * 2.5;
    p.age = randomAge ? _rng.nextDouble() * p.maxAge : 0.0;
  }

  void ensure(int count) {
    if (particles.length == count) return;
    particles
      ..clear()
      ..addAll(
        List.generate(count, (_) {
          final p = DrapedFlowParticle()..isWind = true;
          _respawn(p, randomAge: true);
          return p;
        }),
      );
  }

  /// Moves particles toward [towardsDeg] (compass bearing the wind blows to).
  void step(double dt, double zoom, double speedKmh, double towardsDeg) {
    final worldPx = 512.0 * math.pow(2.0, zoom);
    final zoomFactor = math
        .pow(2, (zoom - 14) * 0.2)
        .toDouble()
        .clamp(0.75, 1.35);
    final pxPerSec = ((28 + 7 * speedKmh).clamp(28.0, 420.0) * zoomFactor);
    final stepLen = pxPerSec * dt / worldPx;
    final rad = towardsDeg * math.pi / 180.0;
    final ex = math.sin(rad);
    final ny = math.cos(rad);
    for (final p in particles) {
      p.age += dt;
      if (p.age >= p.maxAge || !_inside(p)) {
        _respawn(p, randomAge: false);
        continue;
      }
      p.mx += ex * stepLen;
      p.my -= ny * stepLen;
    }
  }

  double trailPx(double speedKmh, double zoom) {
    final zoomFactor = math
        .pow(2, (zoom - 14) * 0.2)
        .toDouble()
        .clamp(0.75, 1.35);
    final speed = ((28 + 7 * speedKmh).clamp(28.0, 420.0) * zoomFactor);
    return (speed * 0.32).clamp(18.0, 84.0);
  }

  String geoJson({
    required double zoom,
    required double speedKmh,
    required double towardsDeg,
    double opacity = 1,
  }) {
    final features = <Map<String, Object?>>[];
    if (speedKmh >= 0.5 && opacity > 0.02) {
      final latC = mercatorYToLat((minMy + maxMy) / 2);
      final mpp = DrapedFlowBuilder.metersPerPixel(latC, zoom);
      final lenM = trailPx(speedKmh, zoom) * mpp;
      final rad = towardsDeg * math.pi / 180.0;
      final ex = math.sin(rad);
      final ny = math.cos(rad);
      for (final p in particles) {
        final life = (p.age / p.maxAge).clamp(0.0, 1.0);
        final a = (math.sin(math.pi * life) * 0.9 * opacity).clamp(0.0, 1.0);
        if (a < 0.05) continue;
        final lon = mercatorXToLon(p.mx);
        final lat = mercatorYToLat(p.my);
        final tail = _offsetLonLat(lon, lat, -ex * lenM, -ny * lenM);
        features.add({
          'type': 'Feature',
          'properties': {'k': 'wind', 'a': _r6(a)},
          'geometry': {
            'type': 'LineString',
            'coordinates': [
              tail,
              [_r6(lon), _r6(lat)],
            ],
          },
        });
      }
    }
    return jsonEncode({'type': 'FeatureCollection', 'features': features});
  }
}

const String kEmptyFeatureCollection =
    '{"type":"FeatureCollection","features":[]}';

/// Which terrain-draped style layers should be on the map.
class DrapedLayerPlan {
  final bool thermals;
  final bool wind;
  const DrapedLayerPlan({required this.thermals, required this.wind});

  @override
  bool operator ==(Object other) =>
      other is DrapedLayerPlan &&
      other.thermals == thermals &&
      other.wind == wind;

  @override
  int get hashCode => Object.hash(thermals, wind);

  @override
  String toString() => 'DrapedLayerPlan(thermals: $thermals, wind: $wind)';
}

/// Decides which draped layers to add or keep. Layers not wanted are
/// removed. Nothing draped is shown while the flat 2D Canvas path is active.
DrapedLayerPlan drapedLayerPlan({
  required bool drapedActive,
  required ThermalDisplayMode mode,
  required bool hasThermalField,
  required double zoom,
  required bool windOverlayOn,
}) {
  if (!drapedActive) return const DrapedLayerPlan(thermals: false, wind: false);
  return DrapedLayerPlan(
    thermals:
        mode != ThermalDisplayMode.off &&
        hasThermalField &&
        ThermalModel.zoomOpacity(zoom) > 0.01,
    wind: windOverlayOn,
  );
}
