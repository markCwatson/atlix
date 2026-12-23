# tools/ — Model Export Pipeline

This directory contains the Python tooling used to download and convert the [AnimalClue](https://github.com/dahlian00/AnimalClue) YOLOv11 models into TFLite format for on-device inference in the Atlix Hunt app.

## Background

Atlix Hunt includes an **animal track identification** feature that runs entirely on-device. It uses YOLOv11 object-detection models from the [AnimalClue project (ICCV 2025)](https://dahlian00.github.io/AnimalCluePage/) to classify species from photos of animal tracks.

Two models are used:

| Model         | HuggingFace Repo                                                                | Species | Output Shape     | TFLite Size |
| ------------- | ------------------------------------------------------------------------------- | ------- | ---------------- | ----------- |
| **Footprint** | [risashinoda/footprint_yolo](https://huggingface.co/risashinoda/footprint_yolo) | 117     | `[1, 121, 8400]` | ~10 MB      |
| **Feces**     | [risashinoda/feces_yolo](https://huggingface.co/risashinoda/feces_yolo)         | 101     | `[1, 105, 8400]` | ~10 MB      |

The models are YOLOv11n (nano) checkpoints trained on the AnimalClue dataset. The output tensor has shape `[1, C, 8400]` where `C = 4 + num_classes` (4 bounding-box coordinates + per-class confidence scores) and 8400 is the number of proposal boxes.

## What the pipeline does

1. **Downloads** the `.pt` (PyTorch) weights from HuggingFace via `huggingface_hub`.
2. **Loads** the model with Ultralytics to extract the class-name mapping (`model.names`), saved as `<model>_classes.json`.
3. **Exports** from PyTorch → ONNX → TF SavedModel → TFLite (float16) using the Ultralytics export pipeline. The intermediate conversion chain is: `ultralytics` → `onnx` → `onnx2tf` → `ai-edge-litert`.
4. **Copies** the final `.tflite` files and class JSONs into `assets/models/` where Flutter bundles them.

### Output files

```
assets/models/
  footprint_det_float16.tflite   — 10 MB, input [1,640,640,3] NHWC float32
  footprint_classes.json         — {0: "American Alligator", 1: "American Badger", ...}
  feces_det_float16.tflite       — 10 MB, input [1,640,640,3] NHWC float32
  feces_classes.json             — {0: "American Alligator", 1: "American Badger", ...}
```

## How to reproduce

### Prerequisites

- Python 3.13+ (tested on macOS Apple Silicon)
- ~2 GB disk for the virtual environment and intermediate model files

### Steps

```bash
# 1. Create and activate a virtual environment
python3 -m venv tools/.venv
source tools/.venv/bin/activate

# 2. Install dependencies
pip install -r tools/requirements.txt

# 3. Run the export script
python tools/export_models.py
```

The script downloads the weights from HuggingFace (requires internet), converts them, and writes the four output files to `assets/models/`.

### Known issues

- **Feces model filename**: The `risashinoda/feces_yolo` repo only contains `last.pt` (not `best.pt`). The export script currently tries `best.pt` first. If this fails, download `last.pt` manually:
  ```python
  pt_path = hf_hub_download(repo_id='risashinoda/feces_yolo', filename='last.pt')
  ```
- **TensorFlow + Python 3.13**: Only TensorFlow ≥2.21 supports Python 3.13. The Ultralytics package may pin `tensorflow<=2.19` in some versions — the `requirements.txt` overrides this by installing TF 2.21+ directly.
- **Large intermediate files**: The ONNX → TF conversion creates temporary calibration data files (`.npy`) in the working directory. These can be deleted after export.

## Files

| File                         | Purpose                                                     |
| ---------------------------- | ----------------------------------------------------------- |
| `export_models.py`           | Track detector — downloads, converts, and copies models     |
| `build_plant_dataset.py`     | Plant classifier — curates dataset from iNaturalist         |
| `build_plant_metadata.py`    | Plant classifier — generates species metadata for reranking |
| `train_plant_classifier.py`  | Plant classifier — trains EfficientNet-Lite0                |
| `export_plant_classifier.py` | Plant classifier — exports PyTorch → TFLite                 |
| `build_land_tiles.py`        | Land overlay — builds per-state/province PMTiles packs      |
| `requirements.txt`           | Pinned Python dependencies for reproducible builds          |
| `land_requirements.txt`      | Python dependencies for the land overlay pipeline           |
| `.venv/`                     | Python 3.13 virtual environment (training, gitignored)      |
| `.export_venv/`              | Python 3.12 virtual environment (export, gitignored)        |

---

# Plant Classifier Pipeline

## Background

Atlix Hunt also includes an **on-device plant identification** feature for US and Canada species. Unlike the YOLO-based track detection, this uses an **EfficientNet-Lite0 image classifier** — no bounding boxes, just whole-image classification to identify species from photos of leaves, flowers, bark, fruit, or whole plants.

## Pipeline overview

The plant classifier pipeline has four scripts that run in sequence:

### 1. Dataset curation — `build_plant_dataset.py`

Downloads plant images from iNaturalist (research-grade observations, US + Canada only):

```bash
python tools/build_plant_dataset.py --species 300 --images-per-species 400
```

- Queries the iNaturalist API for each species (paginates for 400+ images)
- Prioritises hunter-relevant plants: trees, shrubs, berries, toxic plants
- Uses ThreadPoolExecutor (10 workers) for concurrent downloads
- Downloads images into ImageFolder format: `data/plants/train/` + `data/plants/val/`
- Outputs `assets/models/plant_classes.json`

### 2. Metadata generation — `build_plant_metadata.py`

Builds species metadata for Phase 2 reranking:

```bash
python tools/build_plant_metadata.py
```

- Reads `plant_classes.json` for the species list
- Queries iNaturalist for common names, observation months, and taxonomy
- Outputs `assets/models/plant_metadata.json` with region, season, plant part, and toxicity data

### 3. Training — `train_plant_classifier.py`

Trains an EfficientNet-Lite0 classifier:

```bash
python tools/train_plant_classifier.py --epochs 30 --batch-size 32 --label-smoothing 0.1 --mixup-alpha 0.2
```

- Pretrained ImageNet backbone via `timm`
- Input: 224×224 RGB, ImageNet mean/std normalisation
- Augmentation: random crop, rotation, flip, colour jitter, blur, **MixUp** (α=0.2)
- AdamW + cosine LR schedule, cross-entropy with **label smoothing** (0.1)
- Saves best checkpoint to `tools/plant_classifier_best.pt`
- Trained on ~96K train / ~24K val images (299 species, 400 images each)
- Achieved **72.7% top-1 val accuracy** on Apple Silicon MPS

### 4. Export — `export_plant_classifier.py`

Converts the trained model to TFLite:

```bash
# Requires Python 3.12 (onnx2tf is not compatible with 3.13)
tools/.export_venv/bin/python tools/export_plant_classifier.py
```

- Export chain: PyTorch → ONNX (TorchScript) → TF SavedModel (onnx2tf) → TFLite float16
- Must use the legacy TorchScript ONNX exporter (dynamo exporter produces incompatible ops)
- Input: `[1, 224, 224, 3]` NHWC float32
- Output: `[1, num_species]` logits
- Copies to `assets/models/plant_classifier_float16.tflite` (~7.5 MB)

### Output files

```
assets/models/
  plant_classifier_float16.tflite   — ~7.5 MB, EfficientNet-Lite0
  plant_classes.json                — {0: "Acer saccharum", 1: "Quercus alba", ...}
  plant_metadata.json               — species metadata for reranking
```

### Full pipeline

```bash
# 1. Create venvs
python3.13 -m venv tools/.venv          # for training
python3.12 -m venv tools/.export_venv   # for export (onnx2tf needs 3.12)
source tools/.venv/bin/activate
pip install -r tools/requirements.txt

# 2. Download dataset (~1–2 hours for 300 species × 400 images)
python tools/build_plant_dataset.py --species 300 --images-per-species 400

# 3. Build metadata
python tools/build_plant_metadata.py

# 4. Train (~15 hours on Apple Silicon MPS, 30 epochs)
python tools/train_plant_classifier.py --epochs 30 --label-smoothing 0.1 --mixup-alpha 0.2

# 5. Export to TFLite (use Python 3.12 venv)
tools/.export_venv/bin/pip install -r tools/requirements.txt
tools/.export_venv/bin/python tools/export_plant_classifier.py

# 6. (Optional) Delete training data — the model + classes + metadata are all that's needed
rm -rf data/plants/
```

---

# Land Overlay (Public / Crown Land Boundaries)

Atlix Hunt shows a toggleable overlay of public and Crown land, colour-coded by
managing agency (federal parks, provincial and state parks, Crown land, BLM,
national forest, wildlife management areas, and so on). Uncoloured areas are
private or unknown.

The data is not on Mapbox. `tools/build_land_tiles.py` turns government open
data into one small PMTiles file per state or province, hosted for free in the
public repo `markCwatson/atlix-land-data`. The app downloads the pack for the
area in view, keeps it for offline use, and feeds it to Mapbox from an
on-device loopback tile server.

## Data sources

| Region | Source | Licence |
|--------|--------|---------|
| US (all states + DC) | USGS PAD-US 4.1, Fee layer | Public domain |
| Canada (all) | CPCAD protected and conserved areas | OGL-Canada |
| NS | Crown Land (data.novascotia.ca 3nka-59nz) | OGL-Nova Scotia |
| NB | Crown Lands (gnb.socrata.com su5g-fr6f) | OGL-New Brunswick |
| ON | Crown Land: MNR Unpatented Land (LIO_Open08/34) | OGL-Ontario |
| BC | ParcelMap BC, Crown Provincial / Untitled Provincial parcels | OGL-BC |
| SK | Wildlife Habitat Protection Act lands | GOS Unrestricted Use v2.0 |
| QC | Public land use plan zones (PATP), Donnees Quebec; Prive zones dropped; category public_land_zone (planning zones, not ownership) | CC BY 4.0 |
| MB | Provincial forests, Crown wildlife refuges and Wildlife Management Areas (partial Crown land coverage) | Manitoba Open Data Licence |

AB, NL, NT, NU, PE and YT are CPCAD only for now. Skipped because no open,
commercial-use Crown land layer was found: AB (ownership data restricted), NL
(licence not confirmed, all rights reserved), PE (Public Land 2024 layer states no
licence), YT/NT/NU (no open ownership layer). Attribution text for the Canadian
sources is in atlix-land-data/ca/NOTICE.

### Local source files (QC and MB)

The QC and MB sources are prepared by hand and read from
tools/land_data/raw/ca/ (the builder exits with a message if one is missing):

    # Quebec PATP (Donnees Quebec, Plan d'affectation du territoire public)
    ogr2ogr -f GeoJSON qc_patp.geojson Affectation_s.shp -t_srs EPSG:4326
    # Manitoba Geospatial Data Portal: provincial forests, wildlife refuges,
    # wildlife management areas, saved as
    #   mb_provforest.geojson  mb_refuges.geojson  mb_wma.geojson

## Build

```bash
brew install tippecanoe
pip install -r tools/land_requirements.txt   # pyarrow, shapely, requests
python tools/build_land_tiles.py                     # US states
python tools/build_land_tiles.py --country ca        # Canadian provinces
python tools/build_land_tiles.py --merge-root ~/repos/atlix-land-data   # top index.json
```

US output goes to `tools/land_data/packs/`, Canada to `tools/land_data/packs/ca/`
(both gitignored). Copy them into `us/` and `ca/` in atlix-land-data, run
`--merge-root`, then commit and push that repo. Packs over 30 MB (BC and ON
today) are split west to east into `ca-XX1`, `ca-XX2`, ... with a `cover` box
in the manifest. Keep every file under 50 MB.

Each feature in layer `public_land` has `manager` (colour category),
`agency`, `designation`, `name`, `access` and `country`.

Set `LAND_PACKS_BASE_URL=https://raw.githubusercontent.com/markCwatson/atlix-land-data/main/`
in `.env`. For local testing, serve a folder laid out like the repo with
`python3 -m http.server 8765` and pass
`--dart-define=LAND_PACKS_BASE_URL=http://127.0.0.1:8765`.

## App side

How the app downloads and serves the packs is described in [docs/land-overlay.md](../docs/land-overlay.md).

| File | Purpose |
|------|---------|
| `lib/services/land_pack_service.dart` | Silent download, offline storage, weekly update check, loopback tile server |
| `lib/services/pmtiles_reader.dart` | Reads PMTiles v3 archives |
| `lib/services/region_lookup.dart` | GPS / map centre to state or province code |
| `lib/screens/map/_land_overlay.dart` | Fill + line layers, colours, filter sheet, Pro-gated toggle |
| `tools/build_land_tiles.py` | Data pipeline |
| `tools/land_data/` | Working directory (gitignored) |

---

## Offline Parcel Boundary Packs (`build_parcel_tiles.py`)

Builds regional **PMTiles v3** private-property parcel packs and `parcels-index.json` from verified open-data sources for the offline **Property Lines** overlay (see `docs/parcel-overlay.md`).

### Requirements

```bash
sudo apt-get install tippecanoe gdal-bin
```

### Build & Publish to GitHub Releases

```bash
python3 tools/build_parcel_tiles.py --out /tmp/parcel-build --regions us-vt ca-nb --release-tag parcels-v1
gh release create parcels-v1 /tmp/parcel-build/*.pmtiles /tmp/parcel-build/parcels-index.json \
  --repo markCwatson/atlix-land-data \
  --title "Parcel Boundary Packs v1 (Prototype)"
```

---

## Hunting Unit Boundary Packs (`build_hunting_units.py`)

Builds per-province **PMTiles v3** wildlife management unit / hunting zone packs and `hunting-units-index.json` for the offline **Hunting Units** overlay. Each pack uses vector tile layer `hunting_units` (zoom 4–12) with `unit`, `name`, `kind`, `agency`, and `prov` properties.

### Data sources (open commercial-use licences only)

| Pack | Jurisdiction | Unit type | Source | Licence |
|------|--------------|-----------|--------|---------|
| `ca-on` | Ontario | Wildlife Management Unit | LIO / MNRF | OGL-Ontario |
| `ca-ab` | Alberta | Wildlife Management Unit | Alberta Environment and Protected Areas | OGL-Alberta |
| `ca-bc` | British Columbia | Wildlife Management Unit | DataBC / WLRS | OGL-BC |
| `ca-sk` | Saskatchewan | Wildlife Management Zone | Government of Saskatchewan | GOS Standard Unrestricted Use v2.0 |
| `ca-mb` | Manitoba | Game Hunting Area | Manitoba Geospatial Data Portal | OpenMB Information and Data Use Licence |
| `ca-nb` | New Brunswick | Wildlife Management Zone | GeoNB | OGL-New Brunswick |
| `ca-ns` | Nova Scotia | Deer Management Zone | data.novascotia.ca (`m6qa-i3w9`) | OGL-Nova Scotia |
| `us-mi` | Michigan | Deer Management Unit | Michigan DNR open data | Public record: "no restrictions on the use, reproduction, or distribution" |
| `us-ne` | Nebraska | Deer Management Unit | Nebraska Game and Parks Commission | "No restrictions on the use and distribution of data" |
| `us-ky` | Kentucky | Deer Management Zone | KDFWR via Kentucky Division of Geographic Information | CC0 1.0 (credit KDFWR) |
| `us-vt` | Vermont | Wildlife Management Unit | Vermont ANR Open Geodata | "Free of known copyright restrictions" |

Features carry a `country` property (`us`; absent on the older Canadian packs, which the app treats as `ca`).

### US states checked and skipped (Dec 2026)

Only an explicit grant of unrestricted use was accepted. A bare "no warranty" disclaimer is not a licence, so these were skipped:

| State(s) | Reason |
|----------|--------|
| CO (CPW), ID (IDFG), AZ (AZGFD), NM (NMDOW), NV (NDOW), WI (DNR), NH (NHFG), NJ (DEP) | Only a liability disclaimer, no grant of redistribution or commercial use. NJ's data distribution agreement adds conditions. |
| WA (WDFW) | Custom licence text is only a scale/accuracy note; no grant. |
| MT (FWP) | Licence text says FWP will not determine whether commercial use is permitted. |
| NY (DEC) | "Secondary distribution of the data is not allowed." |
| OR (ODFW) | "Boundaries may not be altered without permission" and no grant. |
| ME (MDIFW) | "May be used and redistributed ... but may not be sold." Not compatible with a paid app. |
| MN (DNR) | Governed by the DNR General Data and Software Licence Agreement; commercial use goes through a data request. Licence text was not retrievable. |
| ND (Game and Fish) | "For redistribution ... please contact the Department." |
| PA (PGC), KS, FL, MA, CT, TN, AR, SD, TX, WY, UT, AK, other states | No licence grant found in the published metadata (PA's use constraints are blank, KS carries copied TIGER boilerplate, MA/CT/TN/AR/SD list none, WY/UT/AK/TX were only checked at the agency-page level). Not verified further; treat as not yet usable. |

Re-check a state if its agency publishes a licence. Add it to `SOURCES` in `build_hunting_units.py` as `US-XX`.

### Build & Publish

```bash
python3 tools/build_hunting_units.py                     # all provinces
python3 tools/build_hunting_units.py --provinces ON AB   # subset
# add new packs to the published index without dropping existing ones:
python3 tools/build_hunting_units.py --provinces US-MI US-NE US-KY US-VT \
  --base-index https://github.com/markCwatson/atlix-land-data/releases/download/hunting-units-v1/hunting-units-index.json
```

Output goes to `tools/land_data/hunting_units/` (gitignored). Publish the `.pmtiles` files and `hunting-units-index.json` as a GitHub release on `markCwatson/atlix-land-data` (tag `hunting-units-v1`).

---

## Offline Trail & Woods-Track Packs (`build_trail_tiles.py`)

Builds per-province (Canada) and per-state (US) **PMTiles v3** trail and woods-track packs (`<id>.pmtiles`), companion offline named-trail search indexes (`<id>-names.json`), and `trails-index.json` for the offline **Trails** overlay.

### Data sources & attribution

| Source | Coverage | Licence | Attribution |
|--------|----------|---------|-------------|
| OpenStreetMap (Geofabrik extracts) | US & Canada | ODbL 1.0 | © OpenStreetMap contributors |
| USDA Forest Service National Forest System Trails (via USGS The National Map Layer 37) | US National Forests | Public Domain / CC0 | USDA Forest Service / USGS The National Map |
| Nova Scotia Topographic Road, Trail and Rail Lines (`data.novascotia.ca/resource/a6gf-w68e`) | Nova Scotia | OGL-Nova Scotia | Province of Nova Scotia |

### Build & Publish

```bash
python3 tools/build_trail_tiles.py --regions ca-ns us-vt --out /tmp/trails
python3 tools/build_trail_tiles.py --out /tmp/trails --workers 3 --skip-existing
```

Publish the `.pmtiles`, `*-names.json`, and `trails-index.json` files as a new GitHub release (`trails-v1`) on `markCwatson/atlix-land-data`.
