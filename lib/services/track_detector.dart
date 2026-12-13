import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_litert/flutter_litert.dart' hide Detection;

import '../models/detection.dart';
import '../models/track_result.dart';
import 'atlix_model.dart';

/// On-device species identification for tracks, scat and animal photos.
///
/// One TFLite model (Atlix v2, MobileNetV4-Conv-Medium, 288 px) covers all
/// three categories; each category is a slice of its logits. When the photo
/// has a location, the 2-degree location prior re-ranks the slice; without
/// one the plain model output is used. Everything runs on-device.
///
/// Results are returned as [Detection]s with an empty box (whole photo), so
/// saved results and screens keep working.
class TrackDetector {
  static const _modelAsset = 'assets/models/atlix_student_float16.tflite';
  static const _classesAsset = 'assets/models/atlix_classes.json';
  static const _priorJsonAsset = 'assets/models/atlix_geo_prior.json';
  static const _priorBinAsset = 'assets/models/atlix_geo_prior.bin';
  static const int topK = 5;

  Interpreter? _interpreter;
  AtlixModelMeta? _meta;
  GeoPrior? _prior;
  bool _nchw = true;
  int _size = 288;
  String _category = 'track';

  static String categoryFor(TraceType t) => switch (t) {
    TraceType.footprint => 'track',
    TraceType.feces => 'scat',
    TraceType.animal => 'animal',
  };

  /// Load the model (once) and select the category for [traceType].
  Future<void> init(TraceType traceType) async {
    _category = categoryFor(traceType);
    if (_interpreter != null) return;
    _meta = AtlixModelMeta.fromJson(await rootBundle.loadString(_classesAsset));
    final bin = await rootBundle.load(_priorBinAsset);
    _prior = GeoPrior.fromBytes(
      await rootBundle.loadString(_priorJsonAsset),
      bin.buffer.asUint8List(bin.offsetInBytes, bin.lengthInBytes),
    );
    _interpreter = await Interpreter.fromAsset(_modelAsset);
    final shape = _interpreter!.getInputTensor(0).shape;
    _nchw = shape.length == 4 && shape[1] == 3;
    _size = _nchw ? shape[2] : shape[1];
    debugPrint(
      '[TrackDetector] model input $shape (nchw=$_nchw), output ${_interpreter!.getOutputTensor(0).shape}',
    );
  }

  /// Identify the species in [imageFile]. [latitude]/[longitude] enable the
  /// location prior. Returns the top [topK] classes, best first.
  Future<List<Detection>> detect(
    File imageFile, {
    double? latitude,
    double? longitude,
  }) async {
    final it = _interpreter, meta = _meta;
    if (it == null || meta == null) {
      throw StateError('TrackDetector not initialised — call init() first');
    }
    final bytes = await imageFile.readAsBytes();
    final input = await compute(_preprocess, (
      bytes,
      _size,
      meta.mean,
      meta.std,
      _nchw,
    ));
    final logits = runLogits(it, input);
    final cat = meta.categories[_category]!;
    final slice = logits.sublist(cat.offset, cat.offset + cat.length);
    final hasLoc = latitude != null && longitude != null && _prior != null;
    final ranked = rankSlice(
      slice,
      logPrior: hasLoc
          ? _prior!.logPrior(_category, latitude, longitude)
          : null,
      w: _prior?.w ?? 0,
    );
    debugPrint(
      '[TrackDetector] $_category prior=${hasLoc ? 'on' : 'off'} top1=${cat.classes[ranked.first.index].label}',
    );
    return [
      for (final r in ranked.take(topK))
        Detection(
          x1: 0,
          y1: 0,
          x2: 0,
          y2: 0,
          className: cat.classes[r.index].label,
          confidence: r.probability,
        ),
    ];
  }

  /// Run the interpreter on one preprocessed image and return all logits.
  static List<double> runLogits(Interpreter it, Float32List input) {
    final n = it.getOutputTensor(0).shape.last;
    final output = List.generate(1, (_) => List.filled(n, 0.0));
    it.run(
      input.buffer.asUint8List(input.offsetInBytes, input.lengthInBytes),
      output,
    );
    return output[0];
  }

  /// Release resources.
  void dispose() {
    _interpreter?.close();
    _interpreter = null;
    _meta = null;
    _prior = null;
  }
}

Float32List _preprocess((Uint8List, int, List<double>, List<double>, bool) a) =>
    preprocessAtlixImage(a.$1, size: a.$2, mean: a.$3, std: a.$4, nchw: a.$5);
