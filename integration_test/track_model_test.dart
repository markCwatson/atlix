// On-device check of the Atlix v2 model with the app's real TFLite runtime
// (TensorFlowLiteC 2.12 on iOS). Run on a simulator, which can read the
// host fixtures:
//   flutter test integration_test/track_model_test.dart -d <simulator> \
//     --dart-define=ATLIX_FIXTURES=$PWD/test/fixtures/track_id
import 'dart:convert';
import 'dart:io';

import 'package:atlix/services/atlix_model.dart';
import 'package:atlix/services/track_detector.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

const fixtures = String.fromEnvironment('ATLIX_FIXTURES');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('v2 model loads and matches the PC top-1 on the fixtures', (tester) async {
    expect(fixtures, isNotEmpty, reason: 'pass --dart-define=ATLIX_FIXTURES=...');
    final exp = jsonDecode(File('$fixtures/expected.json').readAsStringSync()) as Map<String, dynamic>;
    final meta = AtlixModelMeta.fromJson(await rootBundle.loadString('assets/models/atlix_classes.json'));
    final it = await Interpreter.fromAsset('assets/models/atlix_student_float16.tflite');
    expect(it.getInputTensor(0).shape, [1, 3, 288, 288]);
    var plainOk = 0, n = 0;
    for (final s in (exp['samples'] as List).cast<Map<String, dynamic>>()) {
      final x = preprocessAtlixImage(File('$fixtures/${s['file']}').readAsBytesSync(), size: meta.size, mean: meta.mean, std: meta.std);
      final logits = TrackDetector.runLogits(it, x);
      final cat = meta.categories[s['category'] as String]!;
      final top = rankSlice(logits.sublist(cat.offset, cat.offset + cat.length)).first.index;
      n++;
      if (top == s['pc_top1_plain']) plainOk++;
      // ignore: avoid_print
      print('ATLIX_DEVICE ${s['file']} top1=${cat.classes[top].label} pc=${s['pc_top1_plain_name']} ${top == s['pc_top1_plain'] ? 'MATCH' : 'DIFF'}');
    }
    // ignore: avoid_print
    print('ATLIX_DEVICE plain agreement $plainOk/$n');
    it.close();
    expect(plainOk, n);
  });
}
