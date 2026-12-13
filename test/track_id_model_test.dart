// Sanity check of the Atlix v2 species model pipeline against the PC
// reference (test/fixtures/track_id/expected.json, made by
// ml/ship/pc_ref.py on the training PC with the same TFLite file).
//
// 1. Preprocessing: the app's tensor for each photo must match the PC's
//    (per-channel means).
// 2. Ranking + location prior: ranking the PC's logits with the app's code
//    and the bundled atlix_geo_prior.bin must give the PC's top-1, both with
//    and without the prior.
// Set ATLIX_DUMP_TENSORS=<dir> to write the app tensors (*.f32) so the PC can
// run the TFLite on them (pc_ref.py dart).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:atlix/services/atlix_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final exp =
      jsonDecode(
            File('test/fixtures/track_id/expected.json').readAsStringSync(),
          )
          as Map<String, dynamic>;
  final meta = AtlixModelMeta.fromJson(
    File('assets/models/atlix_classes.json').readAsStringSync(),
  );
  final prior = GeoPrior.fromBytes(
    File('assets/models/atlix_geo_prior.json').readAsStringSync(),
    File('assets/models/atlix_geo_prior.bin').readAsBytesSync(),
  );
  final samples = (exp['samples'] as List).cast<Map<String, dynamic>>();
  final dump = Platform.environment['ATLIX_DUMP_TENSORS'];

  test('model metadata matches the export', () {
    expect(exp['input_shape'], [1, 3, 288, 288]);
    expect(meta.size, 288);
    expect(meta.categories['animal']!.length, 2273);
    expect(meta.categories['track']!.length, 100);
    expect(meta.categories['scat']!.length, 73);
    expect(prior.alpha, (exp['combine']['alpha'] as num).toDouble());
    expect(prior.w, (exp['combine']['w'] as num).toDouble());
  });

  for (final s in samples) {
    final file = s['file'] as String, cat = s['category'] as String;
    test('$file preprocessing matches the PC', () {
      final x = preprocessAtlixImage(
        File('test/fixtures/track_id/$file').readAsBytesSync(),
        size: meta.size,
        mean: meta.mean,
        std: meta.std,
      );
      final n = meta.size * meta.size;
      final pcMean = (s['pc_tensor_channel_mean'] as List)
          .map((e) => (e as num).toDouble())
          .toList();
      for (var c = 0; c < 3; c++) {
        var sum = 0.0;
        for (var i = 0; i < n; i++) {
          sum += x[c * n + i];
        }
        expect(sum / n, closeTo(pcMean[c], 0.02), reason: 'channel $c');
      }
      if (dump != null) {
        Directory(dump).createSync(recursive: true);
        File(
          '$dump/${file.replaceAll('.jpg', '.f32')}',
        ).writeAsBytesSync(Uint8List.view(x.buffer));
      }
    });
    test('$file top-1 matches the PC with and without the location prior', () {
      final logits = (s['pc_slice_logits'] as List)
          .map((e) => (e as num).toDouble())
          .toList();
      final plain = rankSlice(logits);
      final withPrior = rankSlice(
        logits,
        logPrior: prior.logPrior(
          cat,
          (s['lat'] as num).toDouble(),
          (s['lng'] as num).toDouble(),
        ),
        w: prior.w,
      );
      expect(plain.first.index, s['pc_top1_plain'], reason: 'plain');
      expect(withPrior.first.index, s['pc_top1_prior'], reason: 'with prior');
      expect([for (final r in withPrior.take(5)) r.index], s['pc_top5_prior']);
      final label = meta.categories[cat]!.classes[withPrior.first.index].label;
      expect(label, s['pc_top1_prior_name']);
    });
  }
}
