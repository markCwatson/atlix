# Plant Identification

Pro subscribers can identify plant species from photos — entirely on-device, no internet required. Supports US and Canada species.

## How it works

1. Tap the **🌿 button** on the map screen (Pro only).
2. Choose the plant part: **Leaf** 🍃, **Flower** 🌸, **Bark** 🌳, **Fruit** 🍎, or **Whole Plant** 🌿.
3. Take a photo or choose one from gallery.
4. Atlix Hunt runs an EfficientNet-Lite0 classifier on-device.
5. Results are **reranked** using your GPS location (US state / Canadian province), current month, and selected plant part.
6. A **results page** shows the photo and a ranked list of species predictions with confidence scores, common names, and scientific names, plus wildlife forage info for the selected species when we have a verified source for it.
7. If the top result scores below 0.4, the page shows a low-confidence warning and a **"Not sure? Pick the best match"** row with the top three candidates. Picking one switches the selected species and its forage card.
8. Results can be **saved** and **retrieved** later.

## Model

| Model | Species | Input       | Size     | Architecture       |
| ----- | ------- | ----------- | -------- | ------------------ |
| Plant | 299     | 224×224 RGB | ~7.5 MB  | EfficientNet-Lite0 |

The model is trained on iNaturalist research-grade observations filtered to US + Canada plants. See [tools/README.md](tools/README.md) for the full training and export pipeline.

## Preprocessing

`preprocessPlantImage` in `lib/services/plant_classifier.dart` matches the
training validation transform (Resize(256) + CenterCrop(224)):

1. Apply EXIF orientation.
2. Resize so the short side is 256, using box-average (antialiased)
   interpolation and keeping the aspect ratio.
3. Centre-crop 224×224.
4. Normalise with the ImageNet mean and std into a `[1, 224, 224, 3]` tensor.

It runs in a background isolate via `compute`, so the UI doesn't stall.
`test/plant_preprocess_test.dart` covers it.

## Phase 2: Metadata Reranking

Raw classifier predictions are reranked using bundled species metadata:

- **Region**: species present in user's state/province get a 1.5× boost; absent species get 0.2×
- **Season**: species visible in the current month get 1.3×; off-season species get 0.5×
- **Plant part**: species with strong identifiers for the selected part get 1.2×; others get 0.8×

Formula: `finalScore = modelScore × regionWeight × seasonWeight × partWeight`, clamped to 0..1.

Metadata lives in `assets/models/plant_metadata.json`, built by
`tools/build_plant_metadata.py`:

- **Regions** come from iNaturalist research-grade observation counts. A
  species is listed for a state or province when it has at least 10
  observations there and that region holds at least 0.1% of its US + Canada
  observations.
- **Parts** (`common_parts`) add bark for woody trees and shrubs and flower
  for plants with visible flowers (not conifers, ferns or wind-pollinated
  plants like ragweed). The rules use each species' GBIF family and genus
  from `tools/plant_parts_taxonomy.json`.
- `--regions-only` and `--parts-only` refresh just one of the two.

Region lookup is fully offline. It tests the GPS point against simplified
Natural Earth state/province boundaries (public domain, about 1 km detail)
bundled as `assets/models/region_polygons.bin`, built by
`tools/build_region_polygons.py`. Points just outside every boundary (e.g.
offshore) fall back to the nearest one. This replaced a bounding-box table
that put about 20% of locations in the wrong region because the boxes
overlap.

## Low-confidence threshold

`kPlantLowConfidenceThreshold` (0.4) is in `lib/models/plant_result.dart`. It
was chosen on a 282-photo held-out iNaturalist sample: 0.4 flags about 25% of
results, and flagged results were right about 32% of the time against about
75% for unflagged ones. `test/plant_confidence_test.dart` covers it.

## Wildlife forage

`assets/models/plant_forage.json` has forage info for 106 species: the
animals that eat it, the parts eaten, a forage value, and the source title
and URL. Every entry was checked against USDA FEIS, USDA PLANTS, USFS
Silvics or a state wildlife agency guide; species without a documented
source are left out rather than guessed. It is built by
`tools/build_plant_forage.py` and loaded by
`lib/services/plant_forage_service.dart`.

## Architecture

| Component   | File                                   | Role                                                         |
| ----------- | -------------------------------------- | ------------------------------------------------------------ |
| Classifier  | `lib/services/plant_classifier.dart`   | Loads TFLite model, runs classification, returns predictions |
| Reranker    | `lib/services/plant_reranker.dart`     | Metadata-based reranking (region, season, plant part)        |
| Region      | `lib/services/region_lookup.dart`      | Offline GPS → US state / CA province (boundary polygons)     |
| Forage      | `lib/services/plant_forage_service.dart` | Wildlife forage lookup from `plant_forage.json`            |
| Persistence | `lib/services/plant_service.dart`      | Saves/loads plant results + images via Hive                  |
| State       | `lib/blocs/plant_cubit.dart`           | Manages capture → classify → rerank → save flow              |
| Results UI  | `lib/screens/plant_result_screen.dart` | Photo + ranked species list with confidence bars             |
| Saved list  | `lib/screens/saved_plants_screen.dart` | Browse and revisit past identifications                      |
| Metadata    | `lib/models/plant_metadata.dart`       | Species metadata model (regions, months, parts, toxicity)    |
