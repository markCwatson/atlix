import 'dart:convert';
import 'dart:typed_data';

import 'package:atlix/services/offline_crown_land.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> _varint(int value) {
  final out = <int>[];
  var v = value;
  while (v >= 128) {
    out.add((v & 127) | 128);
    v >>= 7;
  }
  out.add(v);
  return out;
}

List<int> _bytes(int field, List<int> value) => [
  ..._varint((field << 3) | 2),
  ..._varint(value.length),
  ...value,
];

List<int> _int(int field, int value) => [
  ..._varint(field << 3),
  ..._varint(value),
];

int _zz(int v) => v >= 0 ? v * 2 : -v * 2 - 1;

List<int> _square(int x, int y, int size) => [
  // Every ring is encoded relative to the previous cursor in the geometry.
  x,
  y,
  size,
];

List<int> _geometry(List<List<int>> squares) {
  final out = <int>[];
  var cx = 0;
  var cy = 0;
  void point(int x, int y) {
    out.addAll([_zz(x - cx), _zz(y - cy)]);
    cx = x;
    cy = y;
  }

  for (final s in squares) {
    final x = s[0], y = s[1], size = s[2];
    out.add((1 << 3) | 1);
    point(x, y);
    out.add((3 << 3) | 2);
    point(x + size, y);
    point(x + size, y + size);
    point(x, y + size);
    out.add((1 << 3) | 7);
    cx = x;
    cy = y;
  }
  return out.expand(_varint).toList();
}

Uint8List _tile(List<({String manager, String name, List<List<int>> rings})> f) {
  final keys = ['manager', 'name'];
  final values = <String>[];
  int value(String s) {
    values.add(s);
    return values.length - 1;
  }

  final layer = <int>[..._bytes(1, utf8.encode('public_land'))];
  for (final item in f) {
    final tags = [0, value(item.manager), 1, value(item.name)];
    layer.addAll(
      _bytes(2, [
        ..._bytes(2, tags.expand(_varint).toList()),
        ..._int(3, 3),
        ..._bytes(4, _geometry(item.rings)),
      ]),
    );
  }
  for (final k in keys) {
    layer.addAll(_bytes(3, utf8.encode(k)));
  }
  for (final v in values) {
    layer.addAll(_bytes(4, _bytes(1, utf8.encode(v))));
  }
  layer.addAll(_int(5, 4096));
  return Uint8List.fromList(_bytes(3, layer));
}

void main() {
  final tile = _tile([
    (
      manager: 'federal_park',
      name: 'Kejimkujik',
      rings: [_square(2500, 2500, 1000)],
    ),
    (
      manager: 'crown_land',
      name: 'Crown land',
      rings: [_square(100, 100, 2000), _square(800, 800, 400)],
    ),
  ]);

  OfflineCrownLandResult at(int x, int y) =>
      OfflineCrownLand.decodeTile(tile, x / 4096, y / 4096);

  test('identifies Crown land inside a downloaded land tile', () {
    final r = at(300, 300);
    expect(r.isCrownLand, isTrue);
    expect(r.name, 'Nova Scotia');
  });

  test('treats areas outside Crown land and holes as private', () {
    expect(at(3800, 3800).isCrownLand, isFalse);
    expect(at(3800, 3800).isOtherPublicLand, isFalse);
    expect(at(900, 900).isCrownLand, isFalse);
  });

  test('reports other public land separately from Crown land', () {
    final r = at(2800, 2800);
    expect(r.isCrownLand, isFalse);
    expect(r.isOtherPublicLand, isTrue);
    expect(r.name, 'Kejimkujik');
  });

  test('calculates Web Mercator tile coordinates', () {
    final p = OfflineCrownLand.tilePosition(44.6488, -63.5752, 12);
    expect(p.x.floor(), 1324);
    expect(p.y.floor(), 1479);
  });

  test('rejects a truncated tile', () {
    expect(
      () => OfflineCrownLand.decodeTile(
        Uint8List.fromList(tile.sublist(0, tile.length - 3)),
        0.5,
        0.5,
      ),
      throwsFormatException,
    );
  });
}
