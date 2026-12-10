// On-device check of the Atlix v2 model with the app's real TFLite/LiteRT
// runtime (flutter_litert, TensorFlow Lite 2.21 on iOS). Run on a simulator,
// which can read host files:
//   flutter test integration_test/track_model_test.dart -d <simulator> \
//     --dart-define=ATLIX_FIXTURES=$PWD/test/fixtures/track_id \
//     --dart-define=ATLIX_ORIGINAL_MODEL=/path/to/original_export.tflite \
//     --dart-define-from-file=.env
// ATLIX_ORIGINAL_MODEL (optional) is the raw export with external weight
// buffers; it must give the same top-1 as the bundled inline copy.
import 'dart:convert';
import 'dart:io';

import 'package:atlix/models/plant_result.dart';
import 'package:atlix/services/atlix_model.dart';
import 'package:atlix/services/plant_classifier.dart';
import 'package:atlix/services/track_detector.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_litert/flutter_litert.dart' hide Detection;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const fixtures = String.fromEnvironment('ATLIX_FIXTURES');
const originalModel = String.fromEnvironment('ATLIX_ORIGINAL_MODEL');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('v2 model (inline asset and original export) matches the PC top-1', (tester) async {
    expect(fixtures, isNotEmpty, reason: 'pass --dart-define=ATLIX_FIXTURES=...');
    final exp = jsonDecode(File('$fixtures/expected.json').readAsStringSync()) as Map<String, dynamic>;
    final meta = AtlixModelMeta.fromJson(await rootBundle.loadString('assets/models/atlix_classes.json'));
    final inline = await Interpreter.fromAsset('assets/models/atlix_student_float16.tflite');
    final models = <String, Interpreter>{'inline': inline};
    if (originalModel.isNotEmpty) models['original'] = Interpreter.fromFile(File(originalModel));
    for (final e in models.entries) {
      expect(e.value.getInputTensor(0).shape, [1, 3, 288, 288], reason: e.key);
    }
    final samples = (exp['samples'] as List).cast<Map<String, dynamic>>();
    final counts = {for (final k in models.keys) k: 0};
    var maxDiff = 0.0;
    for (final s in samples) {
      final x = preprocessAtlixImage(File('$fixtures/${s['file']}').readAsBytesSync(), size: meta.size, mean: meta.mean, std: meta.std);
      final cat = meta.categories[s['category'] as String]!;
      final all = <String, List<double>>{for (final e in models.entries) e.key: TrackDetector.runLogits(e.value, x)};
      for (final e in all.entries) {
        final top = rankSlice(e.value.sublist(cat.offset, cat.offset + cat.length)).first.index;
        if (top == s['pc_top1_plain']) counts[e.key] = counts[e.key]! + 1;
        // ignore: avoid_print
        print('ATLIX_DEVICE ${e.key} ${s['file']} top1=${cat.classes[top].label} pc=${s['pc_top1_plain_name']} ${top == s['pc_top1_plain'] ? 'MATCH' : 'DIFF'}');
      }
      if (all.length == 2) {
        for (var i = 0; i < all['inline']!.length; i++) {
          final d = (all['inline']![i] - all['original']![i]).abs();
          if (d > maxDiff) maxDiff = d;
        }
      }
    }
    // ignore: avoid_print
    print('ATLIX_DEVICE agreement with PC plain top-1 $counts of ${samples.length}; max |inline - original| logit diff $maxDiff');
    for (final it in models.values) {
      it.close();
    }
    for (final c in counts.values) {
      expect(c, samples.length);
    }
  });

  testWidgets('plant model still loads and runs', (tester) async {
    expect(fixtures, isNotEmpty);
    final classifier = PlantClassifier();
    await classifier.init();
    final preds = <String>[];
    for (final f in ['animal_624624962.jpg', 'track_253827025.jpg']) {
      final List<PlantPrediction> p = await classifier.classify(File('$fixtures/$f'));
      // ignore: avoid_print
      print('ATLIX_PLANT $f -> ${p.map((e) => '${e.className}:${e.confidence.toStringAsFixed(4)}').join(', ')}');
      preds.add(p.isEmpty ? '' : p.first.className);
    }
    classifier.dispose();
    // Raw model output (no threshold) on a fixed tensor, to compare with the PC.
    final it = await Interpreter.fromAsset('assets/models/plant_classifier_float16.tflite');
    final input = List.generate(1, (_) => List.generate(224, (y) => List.generate(224, (x) => [x / 223.0 - 0.5, y / 223.0 - 0.5, (x + y) / 446.0 - 0.5])));
    final out = List.generate(1, (_) => List.filled(it.getOutputTensor(0).shape.last, 0.0));
    it.run(input, out);
    final idx = List<int>.generate(out[0].length, (i) => i)..sort((a, b) => out[0][b].compareTo(out[0][a]));
    // ignore: avoid_print
    print('ATLIX_PLANT synthetic top5 ${idx.take(5).toList()} logits ${idx.take(5).map((i) => out[0][i].toStringAsFixed(4)).toList()}');
    it.close();
    expect(out[0].length, greaterThan(100));
  });
}
