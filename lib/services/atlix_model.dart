import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Pure-Dart parts of the Atlix v2 species model (no Flutter, no TFLite), so
/// they can be unit-tested against the PC reference in test/fixtures/track_id.
///
/// Model: MobileNetV4-Conv-Medium student, one logits vector [1, 2446] split
/// into category slices (animal photo, track, scat). Softmax is taken inside
/// one slice only. See docs/track-id.md and docs/ml-training.md.

/// Category names used by atlix_classes.json and atlix_geo_prior.json.
const atlixCategories = ['animal', 'track', 'scat'];

class AtlixClass {
  final int taxonId;
  final String sci;
  final String common;
  final int nTrain;
  const AtlixClass(this.taxonId, this.sci, this.common, this.nTrain);

  /// "Common name (Scientific name)", or just the scientific name.
  String get label => common.isEmpty ? sci : '$common ($sci)';
}

class AtlixCategory {
  final String name;
  final int offset;
  final List<AtlixClass> classes;
  const AtlixCategory(this.name, this.offset, this.classes);
  int get length => classes.length;
}

/// Parsed atlix_classes.json.
class AtlixModelMeta {
  final String model;
  final int size;
  final List<double> mean;
  final List<double> std;
  final Map<String, AtlixCategory> categories;
  const AtlixModelMeta(
    this.model,
    this.size,
    this.mean,
    this.std,
    this.categories,
  );

  factory AtlixModelMeta.fromJson(String source) {
    final j = jsonDecode(source) as Map<String, dynamic>;
    final input = j['input'] as Map<String, dynamic>;
    final cats = <String, AtlixCategory>{};
    (j['categories'] as Map<String, dynamic>).forEach((name, v) {
      final c = v as Map<String, dynamic>;
      final classes = (c['classes'] as List).map((e) {
        final m = e as Map<String, dynamic>;
        return AtlixClass(
          (m['taxon_id'] as num).toInt(),
          m['sci'] as String,
          (m['common'] as String?) ?? '',
          (m['n_train'] as num?)?.toInt() ?? 0,
        );
      }).toList();
      cats[name] = AtlixCategory(name, (c['offset'] as num).toInt(), classes);
    });
    List<double> d(dynamic l) =>
        (l as List).map((e) => (e as num).toDouble()).toList();
    return AtlixModelMeta(
      j['model'] as String? ?? '',
      (input['size'] as num).toInt(),
      d(input['mean_rgb']),
      d(input['std_rgb']),
      cats,
    );
  }
}

// ── Preprocessing ──────────────────────────────────────────────────────

/// Decodes [bytes], applies EXIF orientation, takes the centred square and
/// resizes it to [size] x [size] with the same antialiased bicubic filter as
/// Pillow's `Image.resize(..., BICUBIC, box=...)` (fixed-point, horizontal
/// pass then vertical), then normalises. Returns NCHW (or NHWC if [nchw] is
/// false) float32 data for one image.
Float32List preprocessAtlixImage(
  Uint8List bytes, {
  required int size,
  required List<double> mean,
  required List<double> std,
  bool nchw = true,
}) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw ArgumentError('Could not decode image');
  final rgb = img
      .bakeOrientation(decoded)
      .convert(format: img.Format.uint8, numChannels: 3);
  final w = rgb.width, h = rgb.height;
  final src = rgb.getBytes(order: img.ChannelOrder.rgb);
  final s = min(w, h).toDouble();
  final l = (w - s) / 2, t = (h - s) / 2;
  final out = resizeBicubicBox(src, w, h, l, t, l + s, t + s, size, size);
  final n = size * size;
  final f = Float32List(3 * n);
  for (var i = 0; i < n; i++) {
    for (var c = 0; c < 3; c++) {
      final v = (out[i * 3 + c] / 255.0 - mean[c]) / std[c];
      if (nchw) {
        f[c * n + i] = v;
      } else {
        f[i * 3 + c] = v;
      }
    }
  }
  return f;
}

double _bicubic(double x) {
  const a = -0.5;
  x = x.abs();
  if (x < 1.0) return ((a + 2.0) * x - (a + 3.0)) * x * x + 1;
  if (x < 2.0) return (((x - 5) * x + 8) * x - 4) * a;
  return 0.0;
}

const _precisionBits = 32 - 8 - 2;

class _Coeffs {
  final int ksize;
  final Int32List bounds; // [xmin, xcount] per output pixel
  final Int64List kk; // fixed-point weights, ksize per output pixel
  _Coeffs(this.ksize, this.bounds, this.kk);
}

/// Port of Pillow's precompute_coeffs + normalize_coeffs_8bpc (Resample.c).
_Coeffs _coeffs(int inSize, double in0, double in1, int outSize) {
  final scale = (in1 - in0) / outSize;
  final filterscale = max(scale, 1.0);
  final support = 2.0 * filterscale;
  final ksize = support.ceil() * 2 + 1;
  final bounds = Int32List(outSize * 2);
  final kk = Int64List(outSize * ksize);
  final ss = 1.0 / filterscale;
  final k = Float64List(ksize);
  for (var xx = 0; xx < outSize; xx++) {
    final center = in0 + (xx + 0.5) * scale;
    var xmin = (center - support + 0.5).truncate();
    if (xmin < 0) xmin = 0;
    var xmax = (center + support + 0.5).truncate();
    if (xmax > inSize) xmax = inSize;
    xmax -= xmin;
    var ww = 0.0;
    for (var x = 0; x < xmax; x++) {
      final v = _bicubic((x + xmin - center + 0.5) * ss);
      k[x] = v;
      ww += v;
    }
    for (var x = 0; x < ksize; x++) {
      final v = x < xmax && ww != 0.0 ? k[x] / ww : 0.0;
      final f = v * (1 << _precisionBits);
      kk[xx * ksize + x] = v < 0 ? (-0.5 + f).truncate() : (0.5 + f).truncate();
    }
    bounds[xx * 2] = xmin;
    bounds[xx * 2 + 1] = xmax;
  }
  return _Coeffs(ksize, bounds, kk);
}

int _clip8(int v) {
  final r = v >> _precisionBits;
  return r < 0 ? 0 : (r > 255 ? 255 : r);
}

/// Pillow-equivalent bicubic resize of the box (x0, y0, x1, y1) of an RGB
/// uint8 image to outW x outH. Returns interleaved RGB uint8.
Uint8List resizeBicubicBox(
  Uint8List src,
  int w,
  int h,
  double x0,
  double y0,
  double x1,
  double y1,
  int outW,
  int outH,
) {
  final hc = _coeffs(w, x0, x1, outW);
  final vc = _coeffs(h, y0, y1, outH);
  final yFirst = vc.bounds[0];
  final yLast = vc.bounds[(outH - 1) * 2] + vc.bounds[(outH - 1) * 2 + 1];
  final rows = yLast - yFirst;
  // horizontal pass on the rows the vertical pass needs
  final tmp = Uint8List(rows * outW * 3);
  const half = 1 << (_precisionBits - 1);
  for (var y = 0; y < rows; y++) {
    final rowOff = (y + yFirst) * w * 3;
    for (var xx = 0; xx < outW; xx++) {
      final xmin = hc.bounds[xx * 2],
          xcnt = hc.bounds[xx * 2 + 1],
          ko = xx * hc.ksize;
      var r = half, g = half, b = half;
      for (var x = 0; x < xcnt; x++) {
        final p = rowOff + (x + xmin) * 3, kv = hc.kk[ko + x];
        r += src[p] * kv;
        g += src[p + 1] * kv;
        b += src[p + 2] * kv;
      }
      final o = (y * outW + xx) * 3;
      tmp[o] = _clip8(r);
      tmp[o + 1] = _clip8(g);
      tmp[o + 2] = _clip8(b);
    }
  }
  // vertical pass
  final out = Uint8List(outW * outH * 3);
  for (var yy = 0; yy < outH; yy++) {
    final ymin = vc.bounds[yy * 2] - yFirst,
        ycnt = vc.bounds[yy * 2 + 1],
        ko = yy * vc.ksize;
    for (var xx = 0; xx < outW; xx++) {
      var r = half, g = half, b = half;
      for (var y = 0; y < ycnt; y++) {
        final p = ((y + ymin) * outW + xx) * 3, kv = vc.kk[ko + y];
        r += tmp[p] * kv;
        g += tmp[p + 1] * kv;
        b += tmp[p + 2] * kv;
      }
      final o = (yy * outW + xx) * 3;
      out[o] = _clip8(r);
      out[o + 1] = _clip8(g);
      out[o + 2] = _clip8(b);
    }
  }
  return out;
}

// ── Location prior ─────────────────────────────────────────────────────

double _halfToDouble(int hbits) {
  final s = (hbits >> 15) & 1, e = (hbits >> 10) & 0x1f, f = hbits & 0x3ff;
  double v;
  if (e == 0) {
    v = f / 1024.0 * pow(2, -14);
  } else if (e == 31) {
    v = f == 0 ? double.infinity : double.nan;
  } else {
    v = (1 + f / 1024.0) * pow(2, e - 15);
  }
  return s == 1 ? -v : v;
}

class _GeoCat {
  final int nCells, nEntries, nClasses, byteOffset;
  final List<double> globalPrior;
  _GeoCat(
    this.nCells,
    this.nEntries,
    this.nClasses,
    this.byteOffset,
    this.globalPrior,
  );
}

/// Location prior from atlix_geo_prior.bin/.json: per 2-degree grid cell,
/// training-photo counts per class. prior_c = (count_c + alpha * global_c) /
/// (cell_total + alpha); the score added to the log-softmax is w * log(prior_c).
class GeoPrior {
  final double deg;
  final int nLat, nLon;
  final double alpha, w;
  final ByteData _bin;
  final Map<String, _GeoCat> _cats;
  GeoPrior._(
    this.deg,
    this.nLat,
    this.nLon,
    this.alpha,
    this.w,
    this._bin,
    this._cats,
  );

  factory GeoPrior.fromBytes(String json, Uint8List bin) {
    final j = jsonDecode(json) as Map<String, dynamic>;
    final g = j['grid'] as Map<String, dynamic>;
    final comb = j['combine'] as Map<String, dynamic>;
    final cats = <String, _GeoCat>{};
    (j['categories'] as Map<String, dynamic>).forEach((k, v) {
      final c = v as Map<String, dynamic>;
      cats[k] = _GeoCat(
        (c['n_cells'] as num).toInt(),
        (c['n_entries'] as num).toInt(),
        (c['n_classes'] as num).toInt(),
        (c['byte_offset'] as num).toInt(),
        (c['global_prior'] as List).map((e) => (e as num).toDouble()).toList(),
      );
    });
    return GeoPrior._(
      (g['deg'] as num).toDouble(),
      (g['n_lat'] as num).toInt(),
      (g['n_lon'] as num).toInt(),
      (comb['alpha'] as num).toDouble(),
      (comb['w'] as num).toDouble(),
      ByteData.sublistView(bin),
      cats,
    );
  }

  int cellOf(double lat, double lng) {
    final i = ((lat + 90) / deg).floor().clamp(0, nLat - 1);
    final j = ((lng + 180) / deg).floor().clamp(0, nLon - 1);
    return i * nLon + j;
  }

  /// log prior per class of [category] at (lat, lng).
  Float64List logPrior(String category, double lat, double lng) {
    final c = _cats[category]!;
    final cell = cellOf(lat, lng);
    final o = c.byteOffset;
    final a = _bin.getUint32(o + 4 * cell, Endian.little),
        b = _bin.getUint32(o + 4 * (cell + 1), Endian.little);
    final clsOff = o + 4 * (c.nCells + 1), cntOff = clsOff + 2 * c.nEntries;
    final counts = Float64List(c.nClasses);
    var total = 0.0;
    for (var e = a; e < b; e++) {
      final k = _bin.getUint16(clsOff + 2 * e, Endian.little);
      final v = _halfToDouble(_bin.getUint16(cntOff + 2 * e, Endian.little));
      counts[k] = v;
      total += v;
    }
    final out = Float64List(c.nClasses);
    for (var k = 0; k < c.nClasses; k++) {
      out[k] = log((counts[k] + alpha * c.globalPrior[k]) / (total + alpha));
    }
    return out;
  }
}

// ── Ranking ────────────────────────────────────────────────────────────

class RankedClass {
  final int index;
  final double probability;
  const RankedClass(this.index, this.probability);
}

/// Ranks one category slice of logits. With [logPrior] (location known) the
/// score is log_softmax + w * logPrior, otherwise the plain softmax. Returns
/// classes sorted best first with renormalised probabilities.
List<RankedClass> rankSlice(
  List<double> slice, {
  Float64List? logPrior,
  double w = 0,
}) {
  final n = slice.length;
  var m = slice.reduce(max);
  final ls = Float64List(n);
  var sum = 0.0;
  for (var i = 0; i < n; i++) {
    sum += exp(slice[i] - m);
  }
  final lse = m + log(sum);
  for (var i = 0; i < n; i++) {
    ls[i] = slice[i] - lse + (logPrior != null ? w * logPrior[i] : 0.0);
  }
  m = ls.reduce(max);
  sum = 0.0;
  for (var i = 0; i < n; i++) {
    sum += exp(ls[i] - m);
  }
  final idx = List<int>.generate(n, (i) => i)
    ..sort((a, b) => ls[b].compareTo(ls[a]));
  return [for (final i in idx) RankedClass(i, exp(ls[i] - m) / sum)];
}
