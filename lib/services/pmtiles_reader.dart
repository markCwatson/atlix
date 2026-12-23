import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Minimal, dependency-free reader for PMTiles v3 archives
/// (https://github.com/protomaps/PMTiles/blob/main/spec/v3/spec.md).
///
/// Used to serve downloaded public-land tile packs to Mapbox, which cannot
/// read PMTiles or MBTiles directly. Only what we need is implemented:
/// header, root/leaf directories and tile lookup by z/x/y.
class PmtilesHeader {
  final int rootDirOffset;
  final int rootDirLength;
  final int metadataOffset;
  final int metadataLength;
  final int leafDirsOffset;
  final int leafDirsLength;
  final int tileDataOffset;
  final int tileDataLength;
  final int internalCompression;
  final int tileCompression;
  final int tileType;
  final int minZoom;
  final int maxZoom;

  /// [west, south, east, north] in degrees.
  final List<double> bounds;

  const PmtilesHeader({
    required this.rootDirOffset,
    required this.rootDirLength,
    required this.metadataOffset,
    required this.metadataLength,
    required this.leafDirsOffset,
    required this.leafDirsLength,
    required this.tileDataOffset,
    required this.tileDataLength,
    required this.internalCompression,
    required this.tileCompression,
    required this.tileType,
    required this.minZoom,
    required this.maxZoom,
    required this.bounds,
  });

  static const int length = 127;

  /// Compression codes from the spec.
  static const int compressionNone = 1;
  static const int compressionGzip = 2;

  /// Tile type 1 = Mapbox Vector Tile.
  static const int tileTypeMvt = 1;

  factory PmtilesHeader.parse(Uint8List bytes) {
    if (bytes.length < length ||
        String.fromCharCodes(bytes.sublist(0, 7)) != 'PMTiles') {
      throw const FormatException('Not a PMTiles archive');
    }
    if (bytes[7] != 3) {
      throw FormatException('Unsupported PMTiles version ${bytes[7]}');
    }
    final bd = ByteData.sublistView(bytes);
    int u64(int o) => bd.getUint64(o, Endian.little);
    double e7(int o) => bd.getInt32(o, Endian.little) / 1e7;
    return PmtilesHeader(
      rootDirOffset: u64(8),
      rootDirLength: u64(16),
      metadataOffset: u64(24),
      metadataLength: u64(32),
      leafDirsOffset: u64(40),
      leafDirsLength: u64(48),
      tileDataOffset: u64(56),
      tileDataLength: u64(64),
      internalCompression: bytes[97],
      tileCompression: bytes[98],
      tileType: bytes[99],
      minZoom: bytes[100],
      maxZoom: bytes[101],
      bounds: [e7(102), e7(106), e7(110), e7(114)],
    );
  }
}

class PmtilesEntry {
  final int tileId;
  final int offset;
  final int length;
  final int runLength;
  const PmtilesEntry(this.tileId, this.offset, this.length, this.runLength);
}

/// Converts z/x/y to a PMTiles Hilbert tile id.
int pmtilesTileId(int z, int x, int y) {
  if (z > 26) throw ArgumentError('zoom > 26 not supported');
  final n = 1 << z;
  if (x < 0 || y < 0 || x >= n || y >= n) {
    throw RangeError('tile $z/$x/$y out of range');
  }
  var acc = 0;
  for (var t = 0; t < z; t++) {
    acc += (1 << t) * (1 << t);
  }
  var d = 0;
  var tx = x, ty = y;
  for (var s = n >> 1; s > 0; s >>= 1) {
    final rx = (tx & s) > 0 ? 1 : 0;
    final ry = (ty & s) > 0 ? 1 : 0;
    d += s * s * ((3 * rx) ^ ry);
    // rotate
    if (ry == 0) {
      if (rx == 1) {
        tx = s - 1 - tx;
        ty = s - 1 - ty;
      }
      final tmp = tx;
      tx = ty;
      ty = tmp;
    }
  }
  return acc + d;
}

/// Decodes a (decompressed) PMTiles directory.
List<PmtilesEntry> decodePmtilesDirectory(Uint8List buf) {
  var pos = 0;
  int varint() {
    var result = 0;
    var shift = 0;
    while (true) {
      final b = buf[pos++];
      result |= (b & 0x7f) << shift;
      if (b < 0x80) return result;
      shift += 7;
    }
  }

  final n = varint();
  final ids = List<int>.filled(n, 0);
  final runs = List<int>.filled(n, 0);
  final lens = List<int>.filled(n, 0);
  final offs = List<int>.filled(n, 0);
  var last = 0;
  for (var i = 0; i < n; i++) {
    last += varint();
    ids[i] = last;
  }
  for (var i = 0; i < n; i++) {
    runs[i] = varint();
  }
  for (var i = 0; i < n; i++) {
    lens[i] = varint();
  }
  for (var i = 0; i < n; i++) {
    final v = varint();
    offs[i] = (v == 0 && i > 0) ? offs[i - 1] + lens[i - 1] : v - 1;
  }
  return [
    for (var i = 0; i < n; i++) PmtilesEntry(ids[i], offs[i], lens[i], runs[i]),
  ];
}

/// Finds the entry covering [tileId], or null.
PmtilesEntry? findPmtilesEntry(List<PmtilesEntry> entries, int tileId) {
  var lo = 0, hi = entries.length - 1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    final c = entries[mid].tileId;
    if (c < tileId) {
      lo = mid + 1;
    } else if (c > tileId) {
      hi = mid - 1;
    } else {
      return entries[mid];
    }
  }
  // lo is the insertion point; check the entry before it
  if (hi >= 0) {
    final e = entries[hi];
    if (e.runLength == 0) return e; // leaf directory pointer
    if (tileId - e.tileId < e.runLength) return e;
  }
  return null;
}

/// Reads tiles from a local PMTiles file. Reads are serialised because
/// [RandomAccessFile] allows only one pending operation at a time.
class PmtilesArchive {
  PmtilesArchive._(this.path, this._raf, this.header, this._root);

  final String path;
  final RandomAccessFile _raf;
  final PmtilesHeader header;
  final List<PmtilesEntry> _root;
  final Map<int, List<PmtilesEntry>> _leafCache = {};
  Future<void> _lock = Future.value();

  static Future<PmtilesArchive> open(String path) async {
    final raf = await File(path).open();
    try {
      await raf.setPosition(0);
      final head = await raf.read(PmtilesHeader.length);
      final header = PmtilesHeader.parse(head);
      await raf.setPosition(header.rootDirOffset);
      final rootBytes = await raf.read(header.rootDirLength);
      final root = decodePmtilesDirectory(
        _decompress(rootBytes, header.internalCompression),
      );
      return PmtilesArchive._(path, raf, header, root);
    } catch (_) {
      await raf.close();
      rethrow;
    }
  }

  static Uint8List _decompress(Uint8List data, int compression) {
    switch (compression) {
      case PmtilesHeader.compressionNone:
      case 0:
        return data;
      case PmtilesHeader.compressionGzip:
        return Uint8List.fromList(gzip.decode(data));
      default:
        throw UnsupportedError('PMTiles compression $compression');
    }
  }

  Future<T> _locked<T>(Future<T> Function() fn) {
    final completer = Completer<T>();
    _lock = _lock.then((_) async {
      try {
        completer.complete(await fn());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<Uint8List> _readAt(int offset, int length) => _locked(() async {
    await _raf.setPosition(offset);
    return _raf.read(length);
  });

  Map<String, dynamic>? _metadata;
  bool _metadataRead = false;

  /// The archive's JSON metadata, or null if it has none or it cannot be
  /// read. Read once and cached.
  Future<Map<String, dynamic>?> readMetadata() async {
    if (_metadataRead) return _metadata;
    _metadataRead = true;
    final len = header.metadataLength;
    if (len <= 0) return null;
    try {
      final raw = await _readAt(header.metadataOffset, len);
      final data = _decompress(raw, header.internalCompression);
      final decoded = jsonDecode(utf8.decode(data));
      if (decoded is Map) _metadata = decoded.cast<String, dynamic>();
    } catch (e) {
      debugPrint('[PMTiles] unreadable metadata in $path: $e');
    }
    return _metadata;
  }

  /// The attribution string in the archive metadata, or null if missing
  /// or blank.
  Future<String?> metadataAttribution() async {
    final a = (await readMetadata())?['attribution'];
    if (a is! String) return null;
    final t = a.trim();
    return t.isEmpty ? null : t;
  }

  /// Returns the decompressed tile bytes (raw MVT), or null if absent.
  Future<Uint8List?> getTile(int z, int x, int y) async {
    if (z < header.minZoom || z > header.maxZoom) return null;
    final id = pmtilesTileId(z, x, y);
    var dir = _root;
    for (var depth = 0; depth < 4; depth++) {
      final e = findPmtilesEntry(dir, id);
      if (e == null) return null;
      if (e.runLength > 0) {
        final data = await _readAt(header.tileDataOffset + e.offset, e.length);
        return _decompress(data, header.tileCompression);
      }
      final key = e.offset;
      var leaf = _leafCache[key];
      if (leaf == null) {
        final raw = await _readAt(header.leafDirsOffset + e.offset, e.length);
        leaf = decodePmtilesDirectory(
          _decompress(raw, header.internalCompression),
        );
        if (_leafCache.length > 64) _leafCache.clear();
        _leafCache[key] = leaf;
      }
      dir = leaf;
    }
    return null;
  }

  Future<void> close() => _locked(() => _raf.close());
}
