import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../models/location_weather.dart';
import '../sky/astronomy_engine.dart';
import 'thermal_model.dart';

/// Snapshot of the map camera used to project Web Mercator coordinates to
/// screen pixels synchronously on every frame.
class ThermalCamera {
  final double centerLat;
  final double centerLon;
  final double zoom;
  final double bearingDeg;
  final double pitchDeg;

  const ThermalCamera({
    required this.centerLat,
    required this.centerLon,
    required this.zoom,
    this.bearingDeg = 0.0,
    this.pitchDeg = 0.0,
  });

  double get centerMx => lonToMercatorX(centerLon);
  double get centerMy => latToMercatorY(centerLat);

  /// World size in logical pixels for Mapbox's 512 px base tile size.
  double get worldPx => 512.0 * math.pow(2.0, zoom);

  /// Converts a normalized Web Mercator point (mx, my in [0, 1]) to screen
  /// pixel coordinates (dx, dy) inside a viewport of [width] x [height].
  (double, double) mercatorToScreen(
    double mx,
    double my,
    double width,
    double height,
  ) {
    final wp = worldPx;
    final dx = (mx - centerMx) * wp;
    final dy = (my - centerMy) * wp;
    if (bearingDeg == 0.0) {
      return (width * 0.5 + dx, height * 0.5 + dy);
    }
    final rad = -bearingDeg * math.pi / 180.0;
    final c = math.cos(rad);
    final s = math.sin(rad);
    return (
      width * 0.5 + dx * c - dy * s,
      height * 0.5 + dx * s + dy * c,
    );
  }

  /// Inverse of [mercatorToScreen]: converts screen (sx, sy) to Web Mercator.
  (double, double) screenToMercator(
    double sx,
    double sy,
    double width,
    double height,
  ) {
    final rx = sx - width * 0.5;
    final ry = sy - height * 0.5;
    double dx = rx;
    double dy = ry;
    if (bearingDeg != 0.0) {
      final rad = bearingDeg * math.pi / 180.0;
      final c = math.cos(rad);
      final s = math.sin(rad);
      dx = rx * c - ry * s;
      dy = rx * s + ry * c;
    }
    final wp = worldPx;
    return (centerMx + dx / wp, centerMy + dy / wp);
  }
}

/// Converts longitude (-180..180) to normalized Web Mercator X (0..1).
double lonToMercatorX(double lon) => (lon + 180.0) / 360.0;

/// Converts latitude (-85.05..85.05) to normalized Web Mercator Y (0..1).
double latToMercatorY(double lat) {
  final clamped = lat.clamp(-85.05112878, 85.05112878);
  final s = math.sin(clamped * math.pi / 180.0);
  return 0.5 - math.log((1.0 + s) / (1.0 - s)) / (4.0 * math.pi);
}

/// Converts normalized Web Mercator X (0..1) back to longitude.
double mercatorXToLon(double mx) => mx * 360.0 - 180.0;

/// Converts normalized Web Mercator Y (0..1) back to latitude.
double mercatorYToLat(double my) {
  final n = math.pi * (1.0 - 2.0 * my);
  return (180.0 / math.pi) * math.atan(0.5 * (math.exp(n) - math.exp(-n)));
}

/// Abstract elevation provider so [ThermalFieldBuilder] can be unit tested
/// with synthetic terrain without network or dart:ui dependencies.
abstract class ElevationGridSource {
  /// Ensures elevation data covering the Web Mercator box [minMx..maxMx] x
  /// [minMy..maxMy] at DEM zoom [demZoom] is loaded into memory.
  /// Returns true if at least one tile/sample is available.
  Future<bool> ensureCoverage({
    required double minMx,
    required double maxMx,
    required double minMy,
    required double maxMy,
    required int demZoom,
  });

  /// Bilinearly samples elevation in metres at normalized Mercator (mx, my),
  /// or returns [double.nan] if unavailable.
  double elevationAtMercator(double mx, double my, int demZoom);
}

/// Fetches and caches 256x256 AWS Mapzen Terrarium elevation tiles.
///
/// Elevation encoding: `elev = R * 256 + G + B / 256 - 32768`.
/// Tiles are cached both in memory (LRU) and on disk under the app cache
/// directory so previously viewed areas work offline.
class TerrariumDemService implements ElevationGridSource {
  TerrariumDemService._();

  static final TerrariumDemService instance = TerrariumDemService._();

  static const String _tileUrlTemplate =
      'https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png';
  static const int _maxMemTiles = 96;
  static const int _maxDiskTiles = 240;
  static const Duration _retryFailedAfter = Duration(seconds: 45);

  final Map<String, Float32List> _memCache = <String, Float32List>{};
  final Map<String, Future<Float32List?>> _inFlight =
      <String, Future<Float32List?>>{};
  final Map<String, DateTime> _failedAt = <String, DateTime>{};
  Directory? _cacheDir;

  Future<Directory?> _ensureCacheDir() async {
    if (_cacheDir != null) return _cacheDir;
    try {
      final root = await getApplicationCacheDirectory();
      final dir = Directory('${root.path}/thermal_dem');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      _cacheDir = dir;
      return dir;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> ensureCoverage({
    required double minMx,
    required double maxMx,
    required double minMy,
    required double maxMy,
    required int demZoom,
  }) async {
    final z = demZoom.clamp(8, 14);
    final n = 1 << z;
    final x0 = (minMx * n).floor().clamp(0, n - 1);
    final x1 = (maxMx * n).floor().clamp(0, n - 1);
    final y0 = (minMy * n).floor().clamp(0, n - 1);
    final y1 = (maxMy * n).floor().clamp(0, n - 1);

    final futures = <Future<Float32List?>>[];
    for (int x = x0; x <= x1; x++) {
      for (int y = y0; y <= y1; y++) {
        futures.add(_loadTile(z, x, y));
      }
    }
    final results = await Future.wait(futures);
    return results.any((t) => t != null);
  }

  Future<Float32List?> _loadTile(int z, int x, int y) {
    final key = '$z/$x/$y';
    final hit = _memCache.remove(key);
    if (hit != null) {
      _memCache[key] = hit; // refresh LRU
      return Future.value(hit);
    }
    final existing = _inFlight[key];
    if (existing != null) return existing;

    final failTime = _failedAt[key];
    if (failTime != null &&
        DateTime.now().difference(failTime) < _retryFailedAfter) {
      return Future.value(null);
    }

    final future = _fetchAndDecode(z, x, y, key);
    _inFlight[key] = future;
    future.whenComplete(() => _inFlight.remove(key));
    return future;
  }

  Future<Float32List?> _fetchAndDecode(int z, int x, int y, String key) async {
    try {
      Uint8List? pngBytes;
      bool fromDisk = false;
      final dir = await _ensureCacheDir();
      final diskFile = dir != null ? File('${dir.path}/${z}_${x}_$y.png') : null;

      if (diskFile != null && await diskFile.exists()) {
        pngBytes = await diskFile.readAsBytes();
        fromDisk = true;
      } else {
        final url = _tileUrlTemplate
            .replaceFirst('{z}', '$z')
            .replaceFirst('{x}', '$x')
            .replaceFirst('{y}', '$y');
        final resp = await http
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 10));
        if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) {
          _failedAt[key] = DateTime.now();
          return null;
        }
        pngBytes = resp.bodyBytes;
      }

      Float32List? decoded;
      try {
        decoded = await decodeTerrariumPng(pngBytes);
      } catch (_) {
        decoded = null;
      }
      if (decoded == null) {
        if (fromDisk && diskFile != null) {
          // Let a later attempt download the tile again.
          try {
            await diskFile.delete();
          } catch (_) {}
        }
        _failedAt[key] = DateTime.now();
        return null;
      }
      if (!fromDisk && diskFile != null) {
        unawaited(_writeDiskTile(diskFile, pngBytes, dir!));
      }

      _failedAt.remove(key);
      _memCache[key] = decoded;
      while (_memCache.length > _maxMemTiles) {
        _memCache.remove(_memCache.keys.first);
      }
      return decoded;
    } catch (e) {
      debugPrint('[Thermals] DEM tile $key failed: $e');
      _failedAt[key] = DateTime.now();
      return null;
    }
  }

  Future<void> _writeDiskTile(
    File file,
    Uint8List bytes,
    Directory dir,
  ) async {
    try {
      // Rename into place so an interrupted write can't leave a partial tile.
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: false);
      await tmp.rename(file.path);
      // Periodically trim oldest cached tiles if over cap.
      final entries = dir.listSync().whereType<File>().toList();
      if (entries.length > _maxDiskTiles) {
        entries.sort(
          (a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()),
        );
        final toDrop = entries.length - (_maxDiskTiles * 3 ~/ 4);
        for (int i = 0; i < toDrop; i++) {
          try {
            entries[i].deleteSync();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  /// Decodes a 256x256 Terrarium PNG into a 65536-entry elevation array (m)
  /// using Flutter's native image codec.
  static Future<Float32List?> decodeTerrariumPng(Uint8List pngBytes) async {
    ui.Codec? codec;
    ui.Image? image;
    try {
      codec = await ui.instantiateImageCodec(pngBytes);
      final frame = await codec.getNextFrame();
      image = frame.image;
      if (image.width != 256 || image.height != 256) return null;
      final byteData = await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (byteData == null) return null;
      final rgba = byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );
      return decodeTerrariumRgba(rgba);
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  /// Pure-Dart Terrarium RGBA -> Float32 elevation decoder (256x256 = 65536).
  static Float32List decodeTerrariumRgba(Uint8List rgba) {
    final count = rgba.length ~/ 4;
    final out = Float32List(count);
    for (int i = 0; i < count; i++) {
      final base = i * 4;
      out[i] = rgba[base] * 256.0 +
          rgba[base + 1] +
          rgba[base + 2] / 256.0 -
          32768.0;
    }
    return out;
  }

  @override
  double elevationAtMercator(double mx, double my, int demZoom) {
    final n = 1 << demZoom;
    final fx = mx * n;
    final fy = my * n;
    final tx = fx.floor();
    final ty = fy.floor();
    final tile = _memCache['$demZoom/$tx/$ty'];
    if (tile == null) return double.nan;

    final px = (fx - tx) * 256.0 - 0.5;
    final py = (fy - ty) * 256.0 - 0.5;
    final x0 = px.floor().clamp(0, 255);
    final y0 = py.floor().clamp(0, 255);
    final x1 = math.min(255, x0 + 1);
    final y1 = math.min(255, y0 + 1);
    final ax = (px - x0).clamp(0.0, 1.0);
    final ay = (py - y0).clamp(0.0, 1.0);

    final v00 = tile[y0 * 256 + x0];
    final v10 = tile[y0 * 256 + x1];
    final v01 = tile[y1 * 256 + x0];
    final v11 = tile[y1 * 256 + x1];

    return (v00 * (1.0 - ax) + v10 * ax) * (1.0 - ay) +
        (v01 * (1.0 - ax) + v11 * ax) * ay;
  }
}

/// Bilinearly sampled flow vector at one Mercator point.
class ThermalFlowLookup {
  /// Thermal velocity East / North in m/s.
  final double tx;
  final double ty;

  /// Ground wind velocity East / North in m/s.
  final double wx;
  final double wy;

  /// Dominant thermal kind at this cell.
  final ThermalKind kind;

  /// Cool-air pooling intensity (0..1).
  final double pool;

  const ThermalFlowLookup({
    required this.tx,
    required this.ty,
    required this.wx,
    required this.wy,
    required this.kind,
    required this.pool,
  });
}

/// Precomputed 2D Web-Mercator grid of thermal + ground-wind flow vectors.
class ThermalField {
  /// Normalized Mercator bounds of the grid.
  final double minMx;
  final double minMy;
  final double stepMx;
  final double stepMy;
  final int nx;
  final int ny;

  /// Cell size in metres at grid center latitude.
  final double cellMeters;

  /// Thermal flow components (East, North) in m/s.
  final Float32List tx;
  final Float32List ty;

  /// Ground wind components (East, North) in m/s.
  final Float32List wx;
  final Float32List wy;

  /// 0 = falling, 1 = rising, 2 = switching.
  final Uint8List kind;

  /// Cool-air pooling intensity (0..1).
  final Float32List pool;

  /// True if terrain elevation was loaded for at least part of the grid.
  final bool hasTerrain;

  /// True if forecast wind speed > 0.1 m/s.
  final bool hasWind;

  /// Evaluation timestamp (UTC).
  final DateTime utcTime;

  /// Crosshair / map-centre sample at build time.
  final ThermalSample? centerSample;

  /// Estimated morning rising & afternoon falling switch times at map centre.
  final ThermalSwitchTimes? centerSwitchTimes;

  const ThermalField({
    required this.minMx,
    required this.minMy,
    required this.stepMx,
    required this.stepMy,
    required this.nx,
    required this.ny,
    required this.cellMeters,
    required this.tx,
    required this.ty,
    required this.wx,
    required this.wy,
    required this.kind,
    required this.pool,
    required this.hasTerrain,
    required this.hasWind,
    required this.utcTime,
    this.centerSample,
    this.centerSwitchTimes,
  });

  double get maxMx => minMx + (nx - 1) * stepMx;
  double get maxMy => minMy + (ny - 1) * stepMy;

  bool containsMercator(double mx, double my) =>
      mx >= minMx && mx <= maxMx && my >= minMy && my <= maxMy;

  /// Fast bilinear flow lookup at normalized Mercator (mx, my).
  ThermalFlowLookup? sampleMercator(double mx, double my) {
    final fx = (mx - minMx) / stepMx;
    final fy = (my - minMy) / stepMy;
    if (fx < 0 || fy < 0 || fx >= nx - 1 || fy >= ny - 1) return null;

    final ix = fx.floor();
    final iy = fy.floor();
    final ax = fx - ix;
    final ay = fy - iy;

    final i00 = iy * nx + ix;
    final i10 = i00 + 1;
    final i01 = i00 + nx;
    final i11 = i01 + 1;

    final w00 = (1.0 - ax) * (1.0 - ay);
    final w10 = ax * (1.0 - ay);
    final w01 = (1.0 - ax) * ay;
    final w11 = ax * ay;

    final nearest = (ay < 0.5 ? (ax < 0.5 ? i00 : i10) : (ax < 0.5 ? i01 : i11));
    final kVal = kind[nearest];
    final k = kVal == 1
        ? ThermalKind.rising
        : (kVal == 2 ? ThermalKind.switching : ThermalKind.falling);

    return ThermalFlowLookup(
      tx: tx[i00] * w00 + tx[i10] * w10 + tx[i01] * w01 + tx[i11] * w11,
      ty: ty[i00] * w00 + ty[i10] * w10 + ty[i01] * w01 + ty[i11] * w11,
      wx: wx[i00] * w00 + wx[i10] * w10 + wx[i01] * w01 + wx[i11] * w11,
      wy: wy[i00] * w00 + wy[i10] * w10 + wy[i01] * w01 + wy[i11] * w11,
      kind: k,
      pool: pool[i00] * w00 + pool[i10] * w10 + pool[i01] * w01 + pool[i11] * w11,
    );
  }

  /// Returns the blended scent bearing (degrees clockwise from north, pointing
  /// DOWNWIND / where scent travels) at [lat], [lon], or null if outside grid.
  double? blendedScentBearingAt(double lat, double lon) {
    final lookup = sampleMercator(lonToMercatorX(lon), latToMercatorY(lat));
    if (lookup == null) return null;
    final bx = lookup.wx + lookup.tx;
    final by = lookup.wy + lookup.ty;
    if (_hypot(bx, by) < 0.05) return null;
    return normalizeBearing(math.atan2(bx, by) * 180.0 / math.pi);
  }
}

/// Builds a [ThermalField] over a visible map viewport from an
/// [ElevationGridSource], sun position, and forecast weather.
class ThermalFieldBuilder {
  ThermalFieldBuilder._();

  static const double _earthCircumferenceM = 40075016.686;

  /// Computes a [ThermalField] covering the viewport described by [camera]
  /// and [viewportWidth] x [viewportHeight].
  static Future<ThermalField> build({
    required ThermalCamera camera,
    required double viewportWidth,
    required double viewportHeight,
    required DateTime utcTime,
    required ElevationGridSource elevationSource,
    LocationWeather? weather,
    double? fallbackWindSpeedMph,
    double? fallbackWindFromDeg,
    int targetCols = 42,
    double coverageScale = 1.0,
    List<double>? coverMercatorBounds,
    double coverMaxKm = 12.0,
  }) async {
    final w = math.max(viewportWidth, 200.0);
    final h = math.max(viewportHeight, 200.0);

    // Project viewport corners to Web Mercator and add 18% margin so gentle
    // panning keeps particles inside the computed grid.
    final corners = [
      camera.screenToMercator(0, 0, w, h),
      camera.screenToMercator(w, 0, w, h),
      camera.screenToMercator(0, h, w, h),
      camera.screenToMercator(w, h, w, h),
    ];
    double minMx = corners.map((c) => c.$1).reduce(math.min);
    double maxMx = corners.map((c) => c.$1).reduce(math.max);
    double minMy = corners.map((c) => c.$2).reduce(math.min);
    double maxMy = corners.map((c) => c.$2).reduce(math.max);

    if (coverageScale > 1.0) {
      // Pitched / 3D views see ground well beyond the flat viewport.
      final cx = (minMx + maxMx) / 2;
      final cy = (minMy + maxMy) / 2;
      final hx = (maxMx - minMx) / 2 * coverageScale;
      final hy = (maxMy - minMy) / 2 * coverageScale;
      minMx = cx - hx;
      maxMx = cx + hx;
      minMy = cy - hy;
      maxMy = cy + hy;
    }

    final cover = coverMercatorBounds;
    var coverApplied = false;
    if (cover != null && cover.length == 4 && cover.every((v) => v.isFinite)) {
      // Pitched / 3D: cover the ground the map actually shows, which reaches
      // much farther toward the horizon (and is not centred on the camera)
      // than a symmetric expansion of the flat viewport.
      var cx0 = math.min(cover[0], cover[1]);
      var cx1 = math.max(cover[0], cover[1]);
      var cy0 = math.min(cover[2], cover[3]);
      var cy1 = math.max(cover[2], cover[3]);
      // The visible ground in a steeply pitched view can stretch 100+ km to
      // the horizon. Spreading the fixed grid over that makes cells so coarse
      // that slopes flatten out and the thermal flow drops below what is
      // drawn. Keep only the part within [coverMaxKm] of the map centre: the
      // foreground and mid-ground, which is where the streaks are read.
      final cosLat = math.max(
        math.cos(camera.centerLat * math.pi / 180.0).abs(),
        0.05,
      );
      final maxDx = coverMaxKm / (_earthCircumferenceM / 1000.0 * cosLat);
      final maxDy = coverMaxKm / (_earthCircumferenceM / 1000.0);
      cx0 = math.max(cx0, camera.centerMx - maxDx);
      cx1 = math.min(cx1, camera.centerMx + maxDx);
      cy0 = math.max(cy0, camera.centerMy - maxDy);
      cy1 = math.min(cy1, camera.centerMy + maxDy);
      if (cx1 > cx0 && cy1 > cy0) {
        coverApplied = true;
        minMx = math.min(minMx, cx0);
        maxMx = math.max(maxMx, cx1);
        minMy = math.min(minMy, cy0);
        maxMy = math.max(maxMy, cy1);
      }
    }

    final padX = (maxMx - minMx) * 0.18;
    final padY = (maxMy - minMy) * 0.18;
    minMx = (minMx - padX).clamp(0.0, 1.0);
    maxMx = (maxMx + padX).clamp(0.0, 1.0);
    minMy = (minMy - padY).clamp(0.0, 1.0);
    maxMy = (maxMy + padY).clamp(0.0, 1.0);

    var nx = targetCols.clamp(16, 56);
    final aspect = (maxMy - minMy) / math.max(maxMx - minMx, 1e-9);
    var ny = (nx * aspect).round().clamp(16, 64);
    if (coverApplied) {
      // Keep the cell size close to the flat view's (~200 m) when the 3D
      // field is wider, so slopes are not averaged away over coarse cells.
      final spanKm = (maxMx - minMx) *
          (_earthCircumferenceM / 1000.0) *
          math.cos(camera.centerLat * math.pi / 180.0).abs();
      nx = math.max(nx, (spanKm * 1000.0 / 200.0).round()).clamp(16, 160);
      ny = math.max(ny, (nx * aspect).round()).clamp(16, 200);
    }
    final stepMx = (maxMx - minMx) / (nx - 1);
    final stepMy = (maxMy - minMy) / (ny - 1);

    final cosLat = math.cos(camera.centerLat * math.pi / 180.0);
    final cellMeters = stepMx * _earthCircumferenceM * cosLat;

    // Pick DEM zoom level so pixel resolution is roughly cellMeters / 1.5,
    // capped so we fetch at most ~20 tiles.
    int demZoom = (math.log(
              (_earthCircumferenceM * cosLat / 256.0) /
                  math.max(cellMeters / 1.5, 10.0),
            ) /
            math.ln2)
        .round()
        .clamp(9, 13);
    while (demZoom > 9) {
      final n = 1 << demZoom;
      final txCount =
          ((maxMx * n).floor() - (minMx * n).floor() + 1).clamp(1, 100);
      final tyCount =
          ((maxMy * n).floor() - (minMy * n).floor() + 1).clamp(1, 100);
      if (txCount * tyCount <= 20) break;
      demZoom--;
    }

    final hasTiles = camera.zoom >= ThermalModel.fadeOutZoom
        ? await elevationSource.ensureCoverage(
            minMx: minMx,
            maxMx: maxMx,
            minMy: minMy,
            maxMy: maxMy,
            demZoom: demZoom,
          )
        : false;

    final weatherSlice = ThermalWeatherSlice.fromLocationWeather(
      weather,
      utcTime,
      fallbackWindSpeedMph: fallbackWindSpeedMph,
      fallbackWindFromDeg: fallbackWindFromDeg,
    );

    // Compute sun position once for the viewport centre (negligible change
    // across a few km of map at zoom >= 12).
    final sunPos = AstronomyEngine.bodyPosition(
      body: CelestialBody.sun,
      utc: utcTime.toUtc(),
      latDeg: camera.centerLat,
      lonDeg: camera.centerLon,
    );
    final sunAlt = sunPos.horizontal.altitudeDeg;
    final sunAz = sunPos.horizontal.azimuthDeg;

    final total = nx * ny;
    final elev = Float32List(total);
    int validElevCount = 0;

    if (hasTiles) {
      for (int j = 0; j < ny; j++) {
        final my = minMy + j * stepMy;
        for (int i = 0; i < nx; i++) {
          final mx = minMx + i * stepMx;
          final e = elevationSource.elevationAtMercator(mx, my, demZoom);
          elev[j * nx + i] = e;
          if (!e.isNaN) validElevCount++;
        }
      }
    } else {
      elev.fillRange(0, total, double.nan);
    }

    final hasTerrain = validElevCount > total ~/ 4;
    final tx = Float32List(total);
    final ty = Float32List(total);
    final wx = Float32List(total);
    final wy = Float32List(total);
    final kind = Uint8List(total);
    final pool = Float32List(total);

    final baseWindRad = weatherSlice.windTowardsDeg * math.pi / 180.0;
    final baseWx = weatherSlice.windSpeedMs * math.sin(baseWindRad);
    final baseWy = weatherSlice.windSpeedMs * math.cos(baseWindRad);

    for (int j = 0; j < ny; j++) {
      for (int i = 0; i < nx; i++) {
        final q = j * nx + i;
        final ec = elev[q];

        if (!hasTerrain || ec.isNaN) {
          wx[q] = baseWx;
          wy[q] = baseWy;
          kind[q] = sunAlt > 12 ? 1 : 0;
          continue;
        }

        final iL = math.max(0, i - 1);
        final iR = math.min(nx - 1, i + 1);
        final jU = math.max(0, j - 1); // smaller my = North
        final jD = math.min(ny - 1, j + 1); // larger my = South

        final eW = elev[j * nx + iL];
        final eE = elev[j * nx + iR];
        final eN = elev[jU * nx + i];
        final eS = elev[jD * nx + i];

        if (eW.isNaN || eE.isNaN || eN.isNaN || eS.isNaN) {
          wx[q] = baseWx;
          wy[q] = baseWy;
          continue;
        }

        // Local TPI (Topographic Position Index) from a 2-ring neighbourhood
        // so ridges (>0), draws/hollows (<0), and flat basins stand out.
        double sumNbr = 0.0;
        int cntNbr = 0;
        for (int dj = -2; dj <= 2; dj++) {
          final nj = j + dj;
          if (nj < 0 || nj >= ny) continue;
          for (int di = -2; di <= 2; di++) {
            if (di == 0 && dj == 0) continue;
            final ni = i + di;
            if (ni < 0 || ni >= nx) continue;
            final v = elev[nj * nx + ni];
            if (!v.isNaN) {
              sumNbr += v;
              cntNbr++;
            }
          }
        }
        final tpi = cntNbr > 0 ? ec - (sumNbr / cntNbr) : 0.0;

        // Each axis is one-sided at its own grid edges.
        final distM = cellMeters * (iR - iL) * 0.5;
        final distYM = stepMy * _earthCircumferenceM * cosLat * (jD - jU) * 0.5;
        final sa = ThermalModel.slopeAspectFromSamples(
          n: eN,
          s: eS,
          e: eE,
          w: eW,
          sampleDistM: math.max(distM, 5.0),
          sampleDistYM: math.max(distYM, 5.0),
          centerElevM: ec,
        );

        final sample = ThermalModel.evaluateCell(
          slope: sa,
          tpi: tpi,
          lat: camera.centerLat,
          lon: camera.centerLon,
          utcTime: utcTime,
          weather: weatherSlice,
          sunAltitudeDegOverride: sunAlt,
          sunAzimuthDegOverride: sunAz,
        );

        // Keep thermal flow visible enough to read even in moderate wind,
        // while still attenuating strongly when wind dominates.
        final tRad = sample.thermalBearingDeg * math.pi / 180.0;
        tx[q] = sample.thermalSpeedMs * math.sin(tRad);
        ty[q] = sample.thermalSpeedMs * math.cos(tRad);

        // Ground wind with gentle topographic deflection along steep slopes.
        double cWx = sample.windSpeedMs * math.sin(baseWindRad);
        double cWy = sample.windSpeedMs * math.cos(baseWindRad);
        if (sa.slopeDeg > 6.0) {
          final upRad = sa.upslopeBearingDeg * math.pi / 180.0;
          final ux = math.sin(upRad);
          final uy = math.cos(upRad);
          final dot = cWx * ux + cWy * uy;
          final deflect = ((sa.slopeDeg - 6.0) / 26.0).clamp(0.0, 0.55);
          cWx -= deflect * dot * ux;
          cWy -= deflect * dot * uy;
        }
        wx[q] = cWx;
        wy[q] = cWy;

        kind[q] = sample.kind == ThermalKind.rising
            ? 1
            : (sample.kind == ThermalKind.switching ? 2 : 0);
        pool[q] = sample.pooling;
      }
    }

    // Evaluate map-centre / crosshair sample + switch times.
    ThermalSample? centerSample;
    ThermalSwitchTimes? switchTimes;
    final ci = ((camera.centerMx - minMx) / stepMx).round().clamp(1, nx - 2);
    final cj = ((camera.centerMy - minMy) / stepMy).round().clamp(1, ny - 2);
    final cElev = elev[cj * nx + ci];
    if (hasTerrain && !cElev.isNaN) {
      final eN = elev[(cj - 1) * nx + ci];
      final eS = elev[(cj + 1) * nx + ci];
      final eW = elev[cj * nx + (ci - 1)];
      final eE = elev[cj * nx + (ci + 1)];
      if (!eN.isNaN && !eS.isNaN && !eW.isNaN && !eE.isNaN) {
        final sa = ThermalModel.slopeAspectFromSamples(
          n: eN,
          s: eS,
          e: eE,
          w: eW,
          sampleDistM: math.max(cellMeters, 5.0),
          sampleDistYM: math.max(stepMy * _earthCircumferenceM * cosLat, 5.0),
          centerElevM: cElev,
        );
        double sumNbr = 0.0;
        int cntNbr = 0;
        for (int dj = -2; dj <= 2; dj++) {
          for (int di = -2; di <= 2; di++) {
            if (di == 0 && dj == 0) continue;
            final ni = ci + di;
            final nj = cj + dj;
            if (ni < 0 || ni >= nx || nj < 0 || nj >= ny) continue;
            final v = elev[nj * nx + ni];
            if (!v.isNaN) {
              sumNbr += v;
              cntNbr++;
            }
          }
        }
        final cTpi = cntNbr > 0 ? cElev - sumNbr / cntNbr : 0.0;
        centerSample = ThermalModel.evaluateCell(
          slope: sa,
          tpi: cTpi,
          lat: camera.centerLat,
          lon: camera.centerLon,
          utcTime: utcTime,
          weather: weatherSlice,
          sunAltitudeDegOverride: sunAlt,
          sunAzimuthDegOverride: sunAz,
        );
        final utcOff = weather?.utcOffsetSeconds ??
            DateTime.now().timeZoneOffset.inSeconds;
        switchTimes = ThermalModel.estimateSwitchTimes(
          slope: sa,
          lat: camera.centerLat,
          lon: camera.centerLon,
          baseUtc: utcTime,
          utcOffsetSeconds: utcOff,
          weather: weather,
        );
      }
    }

    return ThermalField(
      minMx: minMx,
      minMy: minMy,
      stepMx: stepMx,
      stepMy: stepMy,
      nx: nx,
      ny: ny,
      cellMeters: cellMeters,
      tx: tx,
      ty: ty,
      wx: wx,
      wy: wy,
      kind: kind,
      pool: pool,
      hasTerrain: hasTerrain,
      hasWind: weatherSlice.windSpeedMs > 0.15,
      utcTime: utcTime,
      centerSample: centerSample,
      centerSwitchTimes: switchTimes,
    );
  }
}

double _hypot(double x, double y) => math.sqrt(x * x + y * y);
