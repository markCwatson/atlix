import 'dart:math' as math;

import 'package:atlix/services/plant_classifier.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

const _mean = [0.485, 0.456, 0.406];
const _std = [0.229, 0.224, 0.225];

double _denorm(double v, int c) => (v * _std[c] + _mean[c]) * 255.0;

void main() {
  group('preprocessPlantImage', () {
    test('returns a [1, 224, 224, 3] tensor', () {
      final im = img.Image(width: 1920, height: 1080);
      img.fill(im, color: img.ColorRgb8(120, 130, 140));
      final t = preprocessPlantImage(Uint8List.fromList(img.encodePng(im)));
      expect(t.length, 1);
      expect(t[0].length, 224);
      expect(t[0][0].length, 224);
      expect(t[0][0][0].length, 3);
    });

    test('applies ImageNet normalisation', () {
      final im = img.Image(width: 300, height: 300);
      img.fill(im, color: img.ColorRgb8(120, 130, 140));
      final t = preprocessPlantImage(Uint8List.fromList(img.encodePng(im)));
      expect(
        t[0][112][112][0],
        closeTo((120 / 255 - _mean[0]) / _std[0], 1e-6),
      );
      expect(
        t[0][112][112][1],
        closeTo((130 / 255 - _mean[1]) / _std[1], 1e-6),
      );
      expect(
        t[0][112][112][2],
        closeTo((140 / 255 - _mean[2]) / _std[2], 1e-6),
      );
    });

    test('center-crops the short side to 224/256 of its length', () {
      // 512x256 landscape: short side 256 -> unchanged, crop x in [16, 240),
      // i.e. the middle 224/256 = 87.5% of the width.
      final im = img.Image(width: 512, height: 256);
      for (final p in im) {
        p.setRgb(p.x < 256 ? 255 : 0, 0, 0); // left half white, right black
      }
      final t = preprocessPlantImage(Uint8List.fromList(img.encodePng(im)));
      // Output column x maps to resized x = x + 16 -> source x = 2*(x+16).
      expect(_denorm(t[0][112][111][0], 0), closeTo(255, 1)); // src x 254
      expect(_denorm(t[0][112][112][0], 0), closeTo(0, 1)); // src x 256
    });

    test('does not squash: portrait and landscape keep aspect ratio', () {
      // A centred red square on a 4:3 image must stay square after preprocessing.
      img.Image make(int w, int h) {
        final im = img.Image(width: w, height: h);
        img.fill(im, color: img.ColorRgb8(0, 0, 255));
        final s = (math.min(w, h) * 0.4).round();
        img.fillRect(
          im,
          x1: (w - s) ~/ 2,
          y1: (h - s) ~/ 2,
          x2: (w + s) ~/ 2,
          y2: (h + s) ~/ 2,
          color: img.ColorRgb8(255, 0, 0),
        );
        return im;
      }

      List<int> redExtent(List<List<List<List<double>>>> t, bool horizontal) {
        var lo = 224, hi = -1;
        for (int i = 0; i < 224; i++) {
          final v = horizontal ? t[0][112][i] : t[0][i][112];
          if (_denorm(v[0], 0) > 128 && _denorm(v[2], 2) < 128) {
            lo = math.min(lo, i);
            hi = math.max(hi, i);
          }
        }
        return [lo, hi];
      }

      for (final dims in [
        [1600, 1200],
        [1200, 1600],
      ]) {
        final t = preprocessPlantImage(
          Uint8List.fromList(img.encodePng(make(dims[0], dims[1]))),
        );
        final hx = redExtent(t, true);
        final vy = redExtent(t, false);
        final wpx = hx[1] - hx[0] + 1, hpx = vy[1] - vy[0] + 1;
        expect(
          (wpx - hpx).abs(),
          lessThanOrEqualTo(2),
          reason: 'square became $wpx x $hpx for ${dims[0]}x${dims[1]}',
        );
      }
    });
  });
}
