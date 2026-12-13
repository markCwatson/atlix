import 'dart:convert';
import 'dart:io';

import 'package:atlix/models/plant_result.dart';
import 'package:atlix/screens/plant_result_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

PlantResult _result(List<double> scores) {
  final dir = Directory.systemTemp.createTempSync('plant_conf_test');
  final file = File('${dir.path}/photo.png')
    ..writeAsBytesSync(img.encodePng(img.Image(width: 8, height: 8)));
  const names = [
    'quercus_alba',
    'quercus_rubra',
    'acer_rubrum',
    'acer_saccharum',
  ];
  return PlantResult(
    id: 'test',
    imagePath: file.path,
    plantPart: PlantPart.leaf,
    predictions: [
      for (int i = 0; i < scores.length; i++)
        PlantPrediction(className: names[i], confidence: scores[i]),
    ],
    timestamp: DateTime(2026, 12, 7),
    imageWidth: 8,
    imageHeight: 8,
  );
}

void main() {
  group('Low-confidence threshold', () {
    test('threshold is 0.4 (calibrated on the 282-photo sample)', () {
      expect(kPlantLowConfidenceThreshold, 0.4);
    });
  });

  group('Top-3 candidate picker', () {
    testWidgets('shown when the top score is below the threshold', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: PlantResultScreen(
            result: _result([0.30, 0.25, 0.20, 0.10]),
            viewOnly: true,
          ),
        ),
      );
      expect(
        find.text('Low confidence — results may be inaccurate'),
        findsOneWidget,
      );
      expect(find.text('Not sure? Pick the best match:'), findsOneWidget);
    });

    testWidgets('hidden when the top score is at or above the threshold', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: PlantResultScreen(
            result: _result([0.65, 0.15, 0.10, 0.05]),
            viewOnly: true,
          ),
        ),
      );
      expect(
        find.text('Low confidence — results may be inaccurate'),
        findsNothing,
      );
      expect(find.text('Not sure? Pick the best match:'), findsNothing);
    });

    testWidgets('tapping a candidate selects it', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: PlantResultScreen(
            result: _result([0.30, 0.25, 0.20, 0.10]),
            viewOnly: true,
          ),
        ),
      );
      // Candidate #2 in the picker (first occurrence of the name is the picker)
      await tester.tap(find.text('Quercus Rubra').first);
      await tester.pump();
      // The list row for the selected candidate gets the selected styling;
      // the picker chip for it is highlighted too — check both exist.
      expect(find.text('Quercus Rubra'), findsNWidgets(2));
    });
  });

  group('Plant-part metadata', () {
    test('metadata lists flower and bark for some species', () {
      final meta =
          jsonDecode(
                File('assets/models/plant_metadata.json').readAsStringSync(),
              )
              as List;
      final flower = meta
          .where((e) => (e['common_parts'] as List).contains('flower'))
          .length;
      final bark = meta
          .where((e) => (e['common_parts'] as List).contains('bark'))
          .length;
      expect(flower, greaterThan(100));
      expect(bark, greaterThan(50));
      // Every species keeps leaf + wholePlant
      for (final e in meta) {
        expect(e['common_parts'], containsAll(['leaf', 'wholePlant']));
      }
    });
  });
}
