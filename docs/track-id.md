# Animal Track Identification

Pro subscribers can identify animal species from photos of tracks, scat and the animals themselves, on-device with no internet required.

## How it works

1. Tap the **paw-print button** on the map screen (Pro only; free users see a locked icon with an upgrade prompt).
2. Choose **Footprint** (100 species), **Scat / Feces** (73 species) or **Animal photo** (2,273 species).
3. Take a photo or pick one from Photos.
4. Atlix runs one species classifier on-device. When the map has a location, a location prior re-ranks the answer toward species recorded nearby; with no location the plain model output is used.
5. The results page shows the photo and the top 5 species with confidence.
6. Results can be **saved** and revisited from the saved tracks list. Results saved by earlier builds (YOLO, with boxes) still open and still show their boxes.

## Model (v2, since build 1.0.11+10)

Trained on iNaturalist research-grade photos with BioCLIP 2 as the teacher and a MobileNetV4 student. The full training write-up, numbers and v3 plan are in [ml-training.md](ml-training.md).

| File (`assets/models/`)        | What it is                                                                                           |
| ------------------------------ | ---------------------------------------------------------------------------------------------------- |
| `atlix_student_float16.tflite` | `mobilenetv4_conv_medium`, float16 weights, input `[1, 3, 288, 288]` float32 NCHW, output `[1, 2446]` logits, 22.3 MB |
| `atlix_classes.json`           | Input size, ImageNet mean/std, and per category the logits slice (`offset`, `length`) and classes (taxon id, scientific and common name, training-photo count) |
| `atlix_geo_prior.bin` / `.json`| Location prior: training-photo counts per class per 2-degree grid cell, plus `combine.alpha` and `combine.w` |

Logit slices: animal `0..2272`, track `2273..2372`, scat `2373..2445`. Softmax is only taken inside the chosen slice.

Test top-1 (test photos with coordinates, `D:\atlix-ml\work_v2\results_v2_summary.json`): animal 64.5% without / 76.4% with the prior, track 40.4% / 46.1%, scat 48.0% / 54.5%.

The model file is the litert-torch export re-serialised with every weight buffer stored inline (`ml/ship/inline_buffers.py`). The raw export keeps weights outside the flatbuffer, which older runtimes (TensorFlowLiteC 2.12 from `tflite_flutter` 0.11, and tflite-runtime 2.13) cannot read ("Input tensor 156 lacks data"). The inlined file matched PyTorch top-1 on 200 of 200 check inputs. Since the move to `flutter_litert` (TensorFlow Lite 2.21) both the raw export and the inline copy load and give identical output on the simulator; the inline copy stays bundled.

## Inference pipeline

1. **Capture**: `image_picker` returns a JPEG (max width 1920).
2. **Preprocess** (`lib/services/atlix_model.dart`, in a background isolate): decode, apply EXIF orientation, take the centred square, resize to 288 with a port of Pillow's bicubic resampler (the same filter used in training and evaluation), normalise with ImageNet mean/std, NCHW float32.
3. **Infer**: `flutter_litert` (`Interpreter`, same API as `tflite_flutter`) runs the model once; the app takes the slice for the chosen category.
4. **Location prior**: with a location, score = log_softmax(slice) + w x log(prior for the 2-degree cell), where prior = (cell count + alpha x global share) / (cell total + alpha). alpha = 2.0 and w = 0.6, tuned on validation photos.
5. **Display**: the top 5 classes with renormalised probabilities, colour-coded (green >= 70%, amber >= 40%, red below).

## Tests

- `test/track_id_model_test.dart`: on 12 test photos (4 per category, `test/fixtures/track_id/`), the app's preprocessing must match the PC's tensor and the app's ranking (with and without the prior) must give the PC's top-1. Set `ATLIX_DUMP_TENSORS=<dir>` to write the app tensors so the PC can run the TFLite on them (`ml/ship/pc_ref.py dart`).
- `integration_test/track_model_test.dart`: loads the model with the app's real TFLite runtime on a simulator and checks top-1 against the PC on the same 12 photos:
  `flutter test integration_test/track_model_test.dart -d <simulator> --dart-define=ATLIX_FIXTURES=$PWD/test/fixtures/track_id --dart-define-from-file=.env`

## Architecture

| Component   | File                                       | Role                                                               |
| ----------- | ------------------------------------------ | ------------------------------------------------------------------ |
| Model code  | `lib/services/atlix_model.dart`            | Class metadata, preprocessing, location prior, ranking (pure Dart) |
| Detector    | `lib/services/track_detector.dart`         | Loads the TFLite model once, runs it, returns the top 5 as `Detection`s (empty box) |
| Persistence | `lib/services/track_service.dart`          | Saves/loads track results + images via Hive                        |
| State       | `lib/blocs/track_cubit.dart`               | Capture, identify (passes the map location), save                  |
| Results UI  | `lib/screens/track_result_screen.dart`     | Photo + ranked species list                                        |
| Saved list  | `lib/screens/saved_tracks_screen.dart`     | Browse and revisit past identifications                            |
| Overlay     | `lib/widgets/detection_image_painter.dart` | Draws boxes for old YOLO results; skips whole-photo results        |

The earlier AnimalClue YOLOv11n footprint and feces detectors (exported by `tools/export_models.py`) are no longer bundled.
