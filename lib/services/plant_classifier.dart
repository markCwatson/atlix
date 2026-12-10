import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:image/image.dart' as img;
import 'package:flutter_litert/flutter_litert.dart';

import '../models/plant_result.dart';

const int _inputSize = 224;

/// Short side the image is scaled to before the 224x224 center crop
/// (matches the training validation transform: Resize(256) + CenterCrop(224)).
const int _resizeShortSide = 256;

// ImageNet normalisation constants
const _mean = [0.485, 0.456, 0.406];
const _std = [0.229, 0.224, 0.225];

/// Preprocess encoded image bytes into the model's normalised
/// [1, 224, 224, 3] input tensor.
///
/// Applies EXIF orientation, scales the short side to 256 with box-average
/// (antialiased) interpolation, then center-crops 224x224. Runs in a
/// background isolate (see [PlantClassifier.classify]).
List<List<List<List<double>>>> preprocessPlantImage(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw ArgumentError('Could not decode image');

  // Bake EXIF orientation so rotated camera photos are right-side-up
  final image = img.bakeOrientation(decoded);

  // Scale so the short side is 256 (aspect ratio preserved)
  final scale = _resizeShortSide / min(image.width, image.height);
  final w = image.width <= image.height
      ? _resizeShortSide
      : (image.width * scale).round();
  final h = image.height <= image.width
      ? _resizeShortSide
      : (image.height * scale).round();
  final resized = img.copyResize(
    image,
    width: w,
    height: h,
    interpolation: img.Interpolation.average,
  );

  // Center-crop to 224x224
  final cropped = img.copyCrop(
    resized,
    x: ((w - _inputSize) / 2).round(),
    y: ((h - _inputSize) / 2).round(),
    width: _inputSize,
    height: _inputSize,
  );

  return _imageToTensor(cropped);
}

/// Convert image to [1, 224, 224, 3] float32 tensor with ImageNet normalisation.
List<List<List<List<double>>>> _imageToTensor(img.Image image) {
  final tensor = List.generate(
    1,
    (_) => List.generate(
      _inputSize,
      (_) => List.generate(_inputSize, (_) => List.filled(3, 0.0)),
    ),
  );

  for (int y = 0; y < _inputSize; y++) {
    for (int x = 0; x < _inputSize; x++) {
      final pixel = image.getPixel(x, y);
      tensor[0][y][x][0] = (pixel.r / 255.0 - _mean[0]) / _std[0];
      tensor[0][y][x][1] = (pixel.g / 255.0 - _mean[1]) / _std[1];
      tensor[0][y][x][2] = (pixel.b / 255.0 - _mean[2]) / _std[2];
    }
  }

  return tensor;
}

/// On-device plant species classifier using TFLite.
///
/// Loads an EfficientNet-Lite0 model and runs classification entirely
/// on-device with no internet required. Unlike [TrackDetector], this is
/// a whole-image classifier — no bounding boxes or NMS.
class PlantClassifier {
  static const double _confThreshold = 0.01;
  static const int _topK = 10;

  Interpreter? _interpreter;
  Map<int, String>? _classNames;
  int _numClasses = 0;

  /// Initialise the classifier.
  Future<void> init() async {
    dispose();

    _interpreter = await Interpreter.fromAsset(
      'assets/models/plant_classifier_float16.tflite',
    );

    final classJson = await rootBundle.loadString(
      'assets/models/plant_classes.json',
    );
    final raw = jsonDecode(classJson) as Map<String, dynamic>;
    _classNames = raw.map((k, v) => MapEntry(int.parse(k), v as String));
    _numClasses = _classNames!.length;
  }

  /// Run classification on an image file.
  ///
  /// Returns predictions sorted by confidence (highest first).
  Future<List<PlantPrediction>> classify(File imageFile) async {
    if (_interpreter == null || _classNames == null) {
      throw StateError('PlantClassifier not initialised — call init() first');
    }

    final bytes = await imageFile.readAsBytes();

    // Decode + resize off the UI thread (box-average resize of a 1920px photo)
    final input = await compute(preprocessPlantImage, bytes);

    // Allocate output: [1, numClasses] logits
    final output = List.generate(1, (_) => List.filled(_numClasses, 0.0));

    _interpreter!.run(input, output);

    debugPrint('[PlantClassifier] Model ran. numClasses=$_numClasses');

    // Apply softmax and build predictions
    final logits = output[0];
    final probs = _softmax(logits);

    return _buildPredictions(probs);
  }

  /// Release resources.
  void dispose() {
    _interpreter?.close();
    _interpreter = null;
    _classNames = null;
  }

  // ── Private helpers ──────────────────────────────────────────────────

  /// Numerically stable softmax.
  List<double> _softmax(List<double> logits) {
    final maxLogit = logits.reduce(max);
    final exps = logits.map((l) => exp(l - maxLogit)).toList();
    final sumExps = exps.reduce((a, b) => a + b);
    return exps.map((e) => e / sumExps).toList();
  }

  /// Build sorted predictions from probability distribution.
  List<PlantPrediction> _buildPredictions(List<double> probs) {
    final predictions = <PlantPrediction>[];

    for (int i = 0; i < _numClasses; i++) {
      if (probs[i] >= _confThreshold) {
        predictions.add(
          PlantPrediction(
            className: _classNames![i] ?? 'unknown',
            confidence: probs[i],
          ),
        );
      }
    }

    predictions.sort((a, b) => b.confidence.compareTo(a.confidence));

    // Return top K
    if (predictions.length > _topK) {
      return predictions.sublist(0, _topK);
    }
    return predictions;
  }
}
