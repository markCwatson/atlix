import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'land_pack_service.dart';

/// Offline land status at a point, read from an installed public-land pack.
class OfflineCrownLandResult {
  final bool isCrownLand;
  final String? name;

  /// Non-Crown public land, such as a national or provincial park.
  final bool isOtherPublicLand;

  const OfflineCrownLandResult({
    required this.isCrownLand,
    this.name,
    this.isOtherPublicLand = false,
  });
}

class OfflineCrownLand {
  /// Checks the installed Nova Scotia land pack. Returns null when the pack is
  /// unavailable or cannot be read, so an unknown status is never shown as
  /// private property.
  static Future<OfflineCrownLandResult?> novaScotiaAt(
    double lat,
    double lon,
  ) async {
    try {
      final svc = LandPackService.instance;
      await svc.loadInstalled();
      for (final pack in svc.installed) {
        if (pack.id.toLowerCase() != 'ca-ns') continue;
        final h = pack.archive.header;
        final b = h.bounds;
        if (b.length >= 4 &&
            (lon < b[0] || lon > b[2] || lat < b[1] || lat > b[3])) {
          return null;
        }
        final z = h.maxZoom;
        final p = tilePosition(lat, lon, z);
        final tile = await pack.archive.getTile(z, p.x.floor(), p.y.floor());
        if (tile == null) {
          return const OfflineCrownLandResult(isCrownLand: false);
        }
        final args = (tile, p.x - p.x.floor(), p.y - p.y.floor());
        return tile.length > 64 * 1024
            ? await compute(_decodeTask, args)
            : _decodeTask(args);
      }
    } catch (e) {
      debugPrint('[OfflineCrownLand] lookup failed: $e');
    }
    return null;
  }

  /// Web Mercator tile coordinates (fractional) at zoom [z].
  static ({double x, double y}) tilePosition(double lat, double lon, int z) {
    final n = 1 << z;
    final clamped = lat.clamp(-85.05112878, 85.05112878).toDouble();
    final rad = clamped * math.pi / 180;
    final x = (lon + 180) / 360 * n;
    final y =
        (1 - math.log(math.tan(rad) + 1 / math.cos(rad)) / math.pi) / 2 * n;
    return (x: x, y: y);
  }

  /// Finds the public-land polygon containing fractional tile position
  /// ([fx], [fy]) in a decompressed Mapbox Vector Tile.
  static OfflineCrownLandResult decodeTile(
    Uint8List tile,
    double fx,
    double fy,
  ) {
    OfflineCrownLandResult? other;
    final root = _Proto(tile);
    while (root.hasMore) {
      final key = root.varint();
      final field = key >> 3;
      final wire = key & 7;
      if (field == 3 && wire == 2) {
        final result = _decodeLayer(root.bytes(), fx, fy);
        if (result != null && result.isCrownLand) return result;
        other ??= result;
      } else {
        root.skip(wire);
      }
    }
    return other ?? const OfflineCrownLandResult(isCrownLand: false);
  }

  static OfflineCrownLandResult? _decodeLayer(
    Uint8List data,
    double fx,
    double fy,
  ) {
    String? name;
    var extent = 4096;
    final features = <Uint8List>[];
    final keys = <String>[];
    final values = <Object?>[];
    final r = _Proto(data);
    while (r.hasMore) {
      final key = r.varint();
      final field = key >> 3;
      final wire = key & 7;
      if (field == 1 && wire == 2) {
        name = utf8.decode(r.bytes());
      } else if (field == 2 && wire == 2) {
        features.add(r.bytes());
      } else if (field == 3 && wire == 2) {
        keys.add(utf8.decode(r.bytes()));
      } else if (field == 4 && wire == 2) {
        values.add(_decodeValue(r.bytes()));
      } else if (field == 5 && wire == 0) {
        extent = r.varint();
      } else {
        r.skip(wire);
      }
    }
    if (name != 'public_land') return null;
    final px = fx * extent;
    final py = fy * extent;
    OfflineCrownLandResult? other;
    for (final f in features) {
      var type = 0;
      var tags = <int>[];
      var geometry = <int>[];
      final fr = _Proto(f);
      while (fr.hasMore) {
        final key = fr.varint();
        final field = key >> 3;
        final wire = key & 7;
        if (field == 2 && (wire == 2 || wire == 0)) {
          tags.addAll(fr.packed(wire));
        } else if (field == 3 && wire == 0) {
          type = fr.varint();
        } else if (field == 4 && (wire == 2 || wire == 0)) {
          geometry.addAll(fr.packed(wire));
        } else {
          fr.skip(wire);
        }
      }
      if (type != 3) continue;
      Object? manager;
      Object? featureName;
      Object? designation;
      for (var i = 0; i + 1 < tags.length; i += 2) {
        final k = tags[i];
        final v = tags[i + 1];
        if (k >= keys.length || v >= values.length) continue;
        if (keys[k] == 'manager') manager = values[v];
        if (keys[k] == 'name') featureName = values[v];
        if (keys[k] == 'designation') designation = values[v];
      }
      if (manager is! String || manager.isEmpty) continue;
      if (manager != 'crown_land' && other != null) continue;
      if (!_contains(geometry, px, py)) continue;
      String? text(Object? v) {
        final s = v is String ? v.trim() : '';
        return s.isEmpty ? null : s;
      }

      final label = text(featureName) ?? text(designation);
      if (manager == 'crown_land') {
        return OfflineCrownLandResult(
          isCrownLand: true,
          name: label == null || label == 'Crown land'
              ? 'Nova Scotia'
              : 'Nova Scotia: $label',
        );
      }
      other = OfflineCrownLandResult(
        isCrownLand: false,
        isOtherPublicLand: true,
        name: label ?? 'Nova Scotia',
      );
    }
    return other;
  }

  /// Even-odd point-in-polygon test, which handles holes and multipolygons.
  static bool _contains(List<int> geometry, double px, double py) {
    var x = 0;
    var y = 0;
    var startX = 0;
    var startY = 0;
    var inside = false;

    void cross(int ax, int ay, int bx, int by) {
      if ((ay > py) != (by > py)) {
        final ix = ax + (py - ay) * (bx - ax) / (by - ay);
        if (px < ix) inside = !inside;
      }
    }

    int zigzag(int v) => (v >> 1) ^ -(v & 1);

    var i = 0;
    while (i < geometry.length) {
      final command = geometry[i++];
      final id = command & 7;
      final count = command >> 3;
      if (id == 7) {
        cross(x, y, startX, startY);
        x = startX;
        y = startY;
        continue;
      }
      if (id != 1 && id != 2) {
        throw const FormatException('Invalid vector tile geometry command');
      }
      for (var c = 0; c < count; c++) {
        if (i + 1 >= geometry.length) {
          throw const FormatException('Truncated vector tile geometry');
        }
        final nx = x + zigzag(geometry[i]);
        final ny = y + zigzag(geometry[i + 1]);
        i += 2;
        if (id == 1) {
          cross(x, y, startX, startY);
          startX = nx;
          startY = ny;
        } else {
          cross(x, y, nx, ny);
        }
        x = nx;
        y = ny;
      }
    }
    cross(x, y, startX, startY);
    return inside;
  }

  static Object? _decodeValue(Uint8List data) {
    final r = _Proto(data);
    Object? value;
    while (r.hasMore) {
      final key = r.varint();
      final field = key >> 3;
      final wire = key & 7;
      if (field == 1 && wire == 2) {
        value = utf8.decode(r.bytes());
      } else if (wire == 0) {
        value = r.varint();
      } else {
        r.skip(wire);
      }
    }
    return value;
  }
}

OfflineCrownLandResult _decodeTask((Uint8List, double, double) args) =>
    OfflineCrownLand.decodeTile(args.$1, args.$2, args.$3);

class _Proto {
  _Proto(this.data);
  final Uint8List data;
  int pos = 0;

  bool get hasMore => pos < data.length;

  int varint() {
    var result = 0;
    var shift = 0;
    while (pos < data.length) {
      final b = data[pos++];
      result |= (b & 0x7f) << shift;
      if (b < 0x80) return result;
      shift += 7;
      if (shift >= 64) {
        throw const FormatException('Invalid vector tile varint');
      }
    }
    throw const FormatException('Truncated vector tile varint');
  }

  Uint8List bytes() {
    final length = varint();
    if (length < 0 || pos + length > data.length) {
      throw const FormatException('Truncated vector tile');
    }
    final out = Uint8List.sublistView(data, pos, pos + length);
    pos += length;
    return out;
  }

  List<int> packed(int wire) {
    if (wire == 0) return [varint()];
    final r = _Proto(bytes());
    final out = <int>[];
    while (r.hasMore) {
      out.add(r.varint());
    }
    return out;
  }

  void skip(int wire) {
    switch (wire) {
      case 0:
        varint();
        return;
      case 1:
        pos += 8;
      case 2:
        bytes();
        return;
      case 5:
        pos += 4;
      default:
        throw FormatException('Unsupported vector tile wire type $wire');
    }
    if (pos > data.length) {
      throw const FormatException('Truncated vector tile');
    }
  }
}
