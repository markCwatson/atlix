# Atlix ML training: BioCLIP 2 teacher → MobileNetV4 student

Live log of how the Atlix wildlife / track / scat classifier is trained on the home PC. Every command below is what was actually run. Scripts live in `ml/` in this repo (copies of `D:\atlix-ml\scripts`).

## Current status
- Steps 1–5 (uv, venv, torch 2.11.0+cu128, CUDA check, BioCLIP 2 on GPU): **Done by 7:02 PM AST**
- Species list: **Done 7:00 PM AST** — 2,316 animal species (all game species present)
- Manifest: tracks (169,801 photos) + scat (91,696) **Done 7:37 PM AST**; animals (214,878 photos) **Done** before the animal downloader started at 8:31 PM AST
- Downloader (Step 8): **Done 9:35 PM AST** — tracks + scat complete; animals 165,859 of 214,878 (49,019 all-rights-reserved photos skipped, see Step 8)
- Overnight pipeline (Steps 9–14): **built and smoke-tested 8:15 PM AST, launched 8:32 PM AST**; Steps 9–11 Done, Step 12 (student) running, Steps 13–14 Pending; status file `D:\atlix-ml\logs\pipeline_status.json`
- PC sleep: already "never" on AC and battery (High performance plan) — nothing changed, original values recorded below
- Watchdog 8:56 PM AST: healthy — pipeline phase a_download running; main 243,994 / 261,497 (static ~17.5k left, ~52 photos/s, 0 failed); animal S3 part finished 8:42 PM (165,859, static 49,019 pending); D: 482 GB free
- Watchdog 10:00 PM AST: healthy. a_download done 9:35 PM AST (62.6 min); b_clean running (features about 158k / 273k, about 136 img/s). **Issue:** the 49,019 all-rights-reserved animal photos (static.inaturalist.org) were never downloaded. Both the animal-only downloader and the pipeline's 80-min static pass ended with 0 new photos, 0 failures and FINISHED in under 30 s, so their static worker threads never ran. Most likely STATIC_THREADS=0 was inherited from the launching shell (the URLs themselves return 200). Track and scat are complete (0 missing). The animal split uses the 165,859 photos on disk (train 132,693 / val 15,547 / test 17,601). **Fix (future runs):** pipeline.py now passes STATIC_THREADS>=1 to its static pass, and download.py logs static_threads and warns if it is 0 (backups *.bak202612082159; mirrored to ml/). I did not restart, because training on the current split is fine and re-downloading would need about 2 h plus a re-run of b_clean. To add those photos later: `$env:STATIC_THREADS=2; D:\atlix-ml\scripts\start_download.ps1 animal`, then re-run from b_clean.
- Watchdog 10:57 PM AST: healthy. b_clean done 10:24 PM AST (final classes: animal 2,273 / track 100 / scat 73). c_teacher fine-tune at 80,640 / 300,000 images, batch 64, ~44 img/s, loss about 1.9, ETA about 12:20 AM AST. GPU busy (9.7 GB in use); D: 445 GB free.
- Watchdog 12:04 AM AST: healthy. c_teacher fine-tune at 217,600 / 300,000 images, ~37 img/s, loss about 1.7, ETA about 12:41 AM AST. GPU 95–100%; D: 445 GB free.
- Watchdog 1:01 AM AST: healthy. c_teacher fine-tune finished 12:50 AM AST (299,520 / 300,000, loss about 1.6); now running the val evaluation (fine-tuned vs linear probe) before choosing the teacher. GPU idle at check time (~10 min into eval; workers just started) — will flag as stalled if no teacher_val.json by about 1:40 AM AST. D: 445 GB free.
- Watchdog 2:03 AM AST: healthy. c_teacher done 1:00 AM, d_softlabels done 1:49 AM; e_student running (32,000 / 1,611,184, ep 0.16, loss 3.23, 44 img/s, ETA ~597 min = about 12:00 PM AST). GPU shows 0% util at samples (data-loader/CPU bound, 9.8 GB VRAM held) but steps advance every ~2 min. D: 476 GB free.
- Watchdog 3:03 AM AST: healthy. e_student 147,200 / 1,611,184 (ep 0.73, loss 2.97), throughput dipped to ~34 img/s, ETA ~729 min (about 3:15 PM AST). GPU still 0% at samples (CPU/data-loader bound). D: 443 GB free (down ~33 GB in the last hour; watching).
- Watchdog 3:58 AM AST: healthy. e_student 224,000 / 1,611,184 (ep 1.11, loss 2.85); throughput sliding to ~29 img/s, ETA ~787 min (about 5:05 PM AST). GPU 0% at sample (CPU/data-loader bound). D: 443 GB free (stable this hour).
- Watchdog 5:04 AM AST: healthy. e_student 352,000 / 1,611,184 (ep 1.75, loss 2.69), ~30 img/s steady, ETA ~697 min (about 4:40 PM AST). D: 443 GB free.
- Watchdog 6:10 AM AST: **stalled → fixed and restarted.** e_student hung at the epoch-2 validation (~5:30 AM AST, last step 396,800): starting a second 16-worker data-loader pool for evaluation ran Windows out of commit memory (each spawned worker commits ~2–3 GB; event log "Virtual Memory Minimum Too Low" 5:33 AM, workers died with `WinError 1455 paging file is too small`), and the main process waited forever at 0% CPU/GPU. **Fix** in pipeline.py (backup `pipeline.py.bak202612090600`, mirrored to ml/): evaluation/predict loader uses `PRED_WORKERS = 6` instead of 16, and the student and predict loaders get `timeout=900` so a dead worker raises and the supervisor restarts from the checkpoint instead of hanging. **Restart:** killed the hung python (PID 14028 + workers); the running supervisor (`run_pipeline.ps1`, attempt 2) relaunched `python -u pipeline.py` at 6:04 AM AST and it resumed from student_ck.pt at 329,472 (lost ~67k samples ≈ 35 min). Verified progressing: 339,200 / 1,611,184 at 6:09 AM, ~36 img/s, ETA ~596 min. Commit memory 60 GB / 61 GB limit (pagefile auto-growing; C: 306 GB free). D: 475 GB free. Next epoch-2 eval due ≈ 6:40 AM AST.
- Watchdog 6:59 AM AST: healthy. e_student reached 396,800 / 1,611,184 at 6:44 AM (~29 img/s); epoch-2 validation running since ~6:47 AM with the 6 eval workers (all active, main process active, no low-memory events). Commit 70.5 / 71.8 GB (pagefile growing). D: 443 GB free.
- Watchdog 7:56 AM AST: healthy. Epoch-2 validation finished 7:02 AM (fix worked; val top-1 animal 5.5% / track 12.0% / scat 24.2%, up from 1.2 / 8.4 / 16.3% at epoch 1). e_student 505,600 / 1,611,184 (ep 2.51, loss 2.43), ~27 img/s, ETA ~693 min (about 7:30 PM AST). D: 443 GB free.
- Watchdog 8:56 AM AST: healthy. e_student 601,600 / 1,611,184 (ep 2.99, loss 2.47) at 8:45 AM, ~28 img/s, ETA ~595 min (about 6:40 PM AST); epoch-3 validation just started (~8:47 AM, 6 eval workers alive). GPU 25%, 5.1 GB VRAM. D: 443 GB free.
- Watchdog 10:00 AM AST: healthy. Epoch-3 validation finished 8:57 AM (val top-1 animal 13.1% / track 16.3% / scat 29.1%). e_student 736,000 / 1,611,184 (ep 3.65, loss 2.17) at 9:58 AM, ~29 img/s, ETA ~504 min (about 6:20 PM AST). D: 443 GB free.
- Watchdog 11:04 AM AST: healthy. Epoch-4 validation finished 10:46 AM (val top-1 animal 20.4% / track 21.5% / scat 31.4%). e_student 844,800 / 1,611,184 (ep 4.19, loss 1.98) at 11:01 AM, ~29 img/s, ETA ~441 min (about 6:20 PM AST). D: 443 GB free.
- Watchdog 11:58 AM AST: healthy. e_student 953,600 / 1,611,184 (ep 4.73, loss 1.92) at 11:55 AM, ~30 img/s, ETA ~370 min (about 6:05 PM AST). D: 443 GB free.
- Watchdog 12:45 PM AST: healthy. Epoch-5 validation finished 12:33 PM (val top-1 animal 25.4% / track 23.7% / scat 33.3%). e_student 1,036,800 / 1,611,184 (ep 5.15, loss 1.73) at 12:43 PM, ~30 img/s, ETA ~324 min (about 6:10 PM AST).
- Watchdog 1:02 PM AST: healthy. e_student 1,075,200 / 1,611,184 (ep 5.34, loss 1.76) at 1:01 PM, ~30 img/s, ETA ~300 min (about 6:00 PM AST). D: 443 GB free.
- Watchdog 2:12 PM AST: **restarted by Windows Update → resumed automatically.** A planned update restart (MoUsoCoreWorker, KB5135566 + .NET KB5137299) shut the PC down at 1:50 PM AST, then a second servicing restart; back up at 1:54 PM (clean shutdowns, no crash, BugCheck, WHEA or overheating; GPU 35–37 °C). The `AtlixPipeline` logon task started one supervisor at 1:55 PM (no duplicates); e_student resumed from `student_ck.pt` at 1,135,104 (checkpoint 1:32 PM, loads fine; `student_best.pt` from epoch 5 also loads). Last pre-restart log was 1,164,800 at 1:46 PM, so ~30–40k samples (~20 min) were redone plus ~15 min down/start-up (data loading was slow at first while the page file regrew after the reboot). Progressing again: 1,145,600 / 1,611,184 (ep 5.69, loss 1.75) at 2:09 PM, ~35 img/s, GPU 5 GB in use. New ETA for the last sample about 6:30 PM AST, then final val, evaluation and export (~7:15 PM AST). Windows Update was not paused (the bot shell is not elevated); pause it in Settings → Windows Update until tonight to avoid another restart.

- v1 finished 10:39 PM AST (Steps 12–14 Done, results below). TFLite export failed at first (UnicodeDecodeError hidden as a TypeError, see Step 14), **fixed and re-exported 10:55 PM AST**; TFLite validated (200 test photos, 100% top-1 agreement with PyTorch and ONNX). v1 export kept as the baseline in `D:\atlix-ml\export_v1`.
- **v2 run** (see *v2 plan* below): smoke-tested 11:10 PM AST; **finished 7:07 AM AST Dec 10** (all phases done, both exports validated). Results in *v2 results* below. **v2 medium shipped in the app (committed 8:00 AM AST Dec 10)** (commit `f09d49c`, build 1.0.11+10); see *v2 medium in the app*. Weakness analysis and the v3 plan: *v3 ideas*.

## Plan
1. **Teacher:** BioCLIP 2 (`hf-hub:imageomics/bioclip-2`, ViT-L/14, open_clip) fine-tuned on iNaturalist photos. Zero-shot it already scores 33% (tracks) / 51% (scat) top-1 vs 9% / 11% for the models Atlix ships today (see the earlier audit).
2. **Student:** one small MobileNetV4 (timm) distilled from the teacher's soft labels. One model, three jobs:
   - animal photo ID: game animals + North American mammals and birds,
   - track ID,
   - scat ID.
3. **Export** the student for the phone (Core ML / TFLite) and wire it into the app with the existing location filter.

## PC prerequisites
- Windows, NVIDIA RTX 4070 12 GB, driver 581.15 (`nvidia-smi`). No system CUDA toolkit needed: the PyTorch CUDA wheels bring their own runtime.
- Internet access, ~150 GB free on `D:`.
- Everything lives under `D:\atlix-ml`. The system Python (3.10) and PATH are not touched; uv is a portable exe in `D:\atlix-ml\tools\uv`.

## Folder layout
```
D:\atlix-ml\
  tools\uv\uv.exe        portable uv (no installer, no PATH change)
  .venv\                 Python 3.11 venv (uv)
  uv-cache\, uv-python\  uv package cache and the uv-managed Python 3.11
  hf-cache\              Hugging Face cache (BioCLIP 2 weights)
  scripts\               all scripts (same as ml/ in the repo)
  data\                  manifests (manifest_*.parquet / .csv.gz)
  data\images\{animal,track,scat}\<taxon_id>\<photo_id>.jpg
  logs\                  download / setup logs
```

## Step 1 — uv (portable) — Done 6:53 PM AST
```powershell
New-Item -ItemType Directory -Force D:\atlix-ml\tools,D:\atlix-ml\scripts,D:\atlix-ml\data,D:\atlix-ml\logs | Out-Null
Invoke-WebRequest https://github.com/astral-sh/uv/releases/latest/download/uv-x86_64-pc-windows-msvc.zip -OutFile D:\atlix-ml\tools\uv.zip
Expand-Archive -Force D:\atlix-ml\tools\uv.zip D:\atlix-ml\tools\uv
D:\atlix-ml\tools\uv\uv.exe --version
```
Output: `uv 0.13.13 (f213d1e48 2026-12-04 x86_64-pc-windows-msvc)`

Decision: used the portable zip instead of winget/the installer, so nothing is added to PATH and no agreements are accepted.

## Step 2 — Python 3.11 venv — Done 6:56 PM AST
uv downloads its own CPython 3.11 into `D:\atlix-ml\uv-python` (system Python 3.10 untouched) and keeps its cache on D:.
```powershell
$env:UV_CACHE_DIR='D:\atlix-ml\uv-cache'; $env:UV_PYTHON_INSTALL_DIR='D:\atlix-ml\uv-python'
D:\atlix-ml\tools\uv\uv.exe venv --python 3.11 D:\atlix-ml\.venv
D:\atlix-ml\.venv\Scripts\python.exe --version
```
Output: `Using CPython 3.11.18 ... Creating virtual environment at: D:\atlix-ml\.venv` / `Python 3.11.18`

## Step 3 — PyTorch (CUDA 12.8 wheels) + libraries — Done 7:00 PM AST
Run detached so a dropped shell can't kill it; output goes to `D:\atlix-ml\logs\pip_torch.log`.
```powershell
$env:UV_CACHE_DIR='D:\atlix-ml\uv-cache'
Start-Process -FilePath D:\atlix-ml\tools\uv\uv.exe -ArgumentList 'pip','install','--python','D:\atlix-ml\.venv\Scripts\python.exe','torch','torchvision','--index-url','https://download.pytorch.org/whl/cu128' -WindowStyle Hidden -RedirectStandardOutput D:\atlix-ml\logs\pip_torch.out.log -RedirectStandardError D:\atlix-ml\logs\pip_torch.log
```
Then the rest of the libraries from PyPI (same pattern, log in `logs\pip_libs.log`):
```powershell
Start-Process -FilePath D:\atlix-ml\tools\uv\uv.exe -ArgumentList 'pip','install','--python','D:\atlix-ml\.venv\Scripts\python.exe','open_clip_torch','timm','pillow','pandas','pyarrow','requests','aiohttp','tqdm','scikit-learn' -WindowStyle Hidden -RedirectStandardOutput D:\atlix-ml\logs\pip_libs.out.log -RedirectStandardError D:\atlix-ml\logs\pip_libs.log
D:\atlix-ml\tools\uv\uv.exe pip list --python D:\atlix-ml\.venv\Scripts\python.exe
```
Installed: torch 2.11.0+cu128, torchvision 0.26.0+cu128, open-clip-torch 4.2.2, timm 1.0.32, huggingface-hub 2.6.0, numpy 2.4.6, pandas 3.1.2, pyarrow 26.0.1, pillow 13.0.0, scikit-learn 1.9.1, requests 2.34.2, aiohttp 3.14.5, tqdm 4.70.1.

## Step 4 — CUDA check — Done 7:01 PM AST
```powershell
D:\atlix-ml\.venv\Scripts\python.exe -c "import torch;print(torch.__version__, torch.version.cuda, torch.cuda.is_available(), torch.cuda.get_device_name(0))"
```
Output: `2.11.0+cu128 12.8 True NVIDIA GeForce RTX 4070`

## Step 5 — Load BioCLIP 2 on the GPU (and cache the weights) — Done 7:02 PM AST
Script: `ml/check_env.py` (= `D:\atlix-ml\scripts\check_env.py`).
```powershell
$env:HF_HOME='D:\atlix-ml\hf-cache'
D:\atlix-ml\.venv\Scripts\python.exe D:\atlix-ml\scripts\check_env.py
```
Output:
```
torch 2.11.0+cu128 cuda 12.8 available True
gpu NVIDIA GeForce RTX 4070 12.0 GiB
open_clip 4.2.2 timm 1.0.32
bioclip-2 loaded in 28.5 s; params 428 M
image batch 32 -> (32, 768) in 2.169 s; text (2, 768)
max GPU mem 2.23 GiB
OK
```
(A harmless Hugging Face warning says symlinks need Developer Mode; the cache just stores real copies instead.)

## Step 6–7 — Species list and manifest
Script: `ml/build_manifest.py`. Metadata comes from the **iNaturalist API** (v1 `species_counts`, v2 `observations` with a `fields=` projection). Photos come from the **iNaturalist open-data S3 bucket** (`inaturalist-open-data.s3.amazonaws.com/photos/<id>/medium.<ext>`, ~500 px) or, for all-rights-reserved photos, `static.inaturalist.org` (throttled).

Why the API and not the S3 metadata CSVs: the CSVs have no annotations (so tracks/scat can't be found or excluded) and no place filter, and they only list CC photos.

| Category | iNat filter | Kept | Cap |
|---|---|---|---|
| animal | `place_id=97394` (North America), `taxon_id=40151` (Mammalia) and `3` (Aves), `quality_grade=research`, `without_term_value_id=23,25,26,27,28,30,31` (no Feather/Scat/Track/Bone/Molt/Egg/Hair evidence) | species with ≥30 such obs (subspecies rolled up), plus a forced game-species list (deer, elk, moose, caribou, pronghorn, sheep, goats, bison, bears, wolf/coyote/fox, cats, furbearers, rabbits/hares, squirrels, turkey, grouse/ptarmigan/quail/pheasant/partridge, woodcock/snipe, doves, ducks, geese, swans, coot, sandhill crane) | ≤100 photos/species, 1 photo/obs (the first), distinct observers first; newest 200 obs per species |
| track | `place_id=97394`, `term_id=22&term_value_id=26` (Evidence of Presence = Track), `verifiable=true`, `without_term_value_id=24` (not also Organism) | species-level obs of the 45 key species (`ml/key_species.json`) + the shipped app track classes (`ml/taxa_footprint.json`) | ≤3 photos/obs, no per-species cap |
| scat | same with `term_value_id=25` (Scat) | 45 key species + shipped app scat classes (`ml/taxa_feces.json`) | ≤3 photos/obs |

Test split by observer: `crc32(user_id) % 10 == 0` → `test`, `== 1` → `val`, otherwise `train`, so one person's photos never straddle splits. The 673 observations used in the earlier zero-shot audit (416 track + 269 scat, `ml/heldout/manifest_*.json`) are dropped from the manifest entirely, and their 506 observers are forced into `test`.

Rate limiting: requests are spaced by `INAT_MIN_INTERVAL` seconds per process (default 1.05 s); every response is cached in the work folder so a rerun resumes.

Manifest columns: `category, taxon_id, sci, common, class, obs_id, user_id, photo_id, photo_pos, url, license, observed_on, lat, lng, quality, split, file` (`file` is relative to `D:\atlix-ml\data`).

Commands (this run was executed on the bot's Linux box to keep the PC free, as three parallel processes, then the CSVs were copied to `D:\atlix-ml\data`; on the PC the equivalent is):
```powershell
$env:INAT_MIN_INTERVAL='2.0'
cd D:\atlix-ml\scripts
D:\atlix-ml\.venv\Scripts\python.exe build_manifest.py D:\atlix-ml\work D:\atlix-ml\data track
D:\atlix-ml\.venv\Scripts\python.exe build_manifest.py D:\atlix-ml\work D:\atlix-ml\data scat
D:\atlix-ml\.venv\Scripts\python.exe build_manifest.py D:\atlix-ml\work D:\atlix-ml\data animal
```
Status: species list **Done 7:00 PM AST** (2,316 species kept out of the North American mammal + bird leaf taxa; no game species missing).
Track + scat manifests **Done 7:37 PM AST**; animal manifest **In progress** (one API call per species).

| Manifest | Photos | Observations | Species | Observers | train / val / test photos | static (throttled) photos |
|---|---|---|---|---|---|---|
| `manifest_track.csv.gz` | 169,801 | 97,133 | 109 | 26,227 | 140,625 / 15,635 / 13,541 | 33,813 |
| `manifest_scat.csv.gz` | 91,696 | 60,445 | 76 | 19,967 | 76,102 / 8,058 / 7,536 | 18,568 |

Tracks: 150k mammal, 19k bird, a few hundred reptile/amphibian photos (alligator, turtles, toads are app classes). Biggest classes: raccoon 28k, white-tailed deer 20k, coyote 9.8k; thinnest: European hare 5, Botta's pocket gopher 7, wolverine scat 11 (merge or top up later).

Decision: an earlier version forced the 506 audit observers into `test`, but a few prolific trackers made that ~28% of all track photos. Now the audit observations themselves are still excluded, their observers' other photos are flagged `audit_observer=1`, and the split is the plain observer hash.

## Step 8 — Download photos (resumable) — Done 9:35 PM AST (started 7:38 PM AST)
Script: `ml/download.py` (+ `ml/start_download.ps1`). It reads every `data\manifest_*.csv.gz` present, does the first photo of each observation first, skips files that already exist (writes `.part` then renames), retries with backoff, and logs every 30 s.
- S3 open-data photos: 32 parallel connections.
- `static.inaturalist.org` photos (all-rights-reserved, not in the open-data bucket): 2 connections, throttled to 4 GB/hour (iNat's guidance is ≤5 GB/h, ≤24 GB/day).

Start / resume (safe to rerun any time; a second copy refuses to start while one is running):
```powershell
powershell -ExecutionPolicy Bypass -File D:\atlix-ml\scripts\start_download.ps1
```
Check progress:
```powershell
Get-Content D:\atlix-ml\logs\download_status.json
Get-Content D:\atlix-ml\logs\download.log -Tail 5
(Get-ChildItem D:\atlix-ml\data\images -Recurse -File).Count
```
Stop gracefully (finishes in-flight files): `New-Item D:\atlix-ml\data\STOP`. Restart: run `start_download.ps1` again (it deletes STOP first).
Failures that won't retry (404/403) are listed in `logs\download_failed.tsv`; rerunning retries everything not on disk.
When `manifest_animal.csv.gz` lands in `data\`, stop and restart the downloader so it picks it up (or start an animal-only copy: `start_download.ps1 animal`).

**Result:** the downloaders finished and the pipeline's first phase (`a_download`, 8:32 → 9:35 PM AST, 62.6 min) did the retry pass. On disk: track 169,801 / 169,801 and scat 91,696 / 91,696 (0 missing, 0 failed); animal 165,859 / 214,878. 427,218 of the 476,223 manifest photos are on disk.
**Skipped:** 49,019 all-rights-reserved animal photos (`static.inaturalist.org`) were never fetched, because the static worker threads never ran (most likely `STATIC_THREADS=0` inherited from the launching shell; the scripts now force ≥1 and warn). Training uses the photos on disk. To add them later, then redo Steps 9–14 (delete `work\feats_*.npy` too, since the photo set changes):
```powershell
$env:STATIC_THREADS=2; D:\atlix-ml\scripts\start_download.ps1 animal
```

## How the pipeline runs (Steps 9–14)
After the downloads, one unattended script runs every phase in order: `ml/pipeline.py` (phases `a_download` → `b_clean` → `c_teacher` → `d_softlabels` → `e_student` → `f_eval` → `g_export`). `a_download` is the end of Step 8; the rest are Steps 9–14 below. The supervisor `ml/run_pipeline.ps1` holds a mutex (only one copy runs), retries a crashed run up to 8 times (5 min apart), and the scheduled task `AtlixPipeline` (`ml/register_task.ps1`) starts it at logon. Each phase logs to `D:\atlix-ml\logs\phase_<name>.log` (everything also goes to `logs\pipeline.log`), leaves `D:\atlix-ml\work\state\<phase>.done` when finished (a rerun skips it), and resumes from its own checkpoint after a crash. Overall state, progress and results: **`D:\atlix-ml\logs\pipeline_status.json`**.

Before launching, the whole pipeline was smoke-tested on a tiny subset (`ATLIX_TINY=1`, output in `D:\atlix-ml\work_tiny`): all seven phases ran end to end (BioCLIP 2 features → probe → fine-tune → soft labels → MobileNetV4 → evaluation → ONNX + TFLite export, ONNX parity 1e-5, TFLite parity 1e-5 fp32 / 1e-2 fp16). Throughput measured on the 4070: BioCLIP 2 inference 260 img/s; teacher fine-tune (last 8 blocks, bf16, batch 64) 183 img/s using 4.3 GB of the 12 GB; student training (batch 128) 347 img/s.

```powershell
# start (safe to run twice: a mutex lets only one copy run; every phase resumes from its checkpoint)
powershell -ExecutionPolicy Bypass -File D:\atlix-ml\scripts\run_pipeline.ps1
# or detached:
Start-Process powershell -ArgumentList '-NoProfile','-WindowStyle','Hidden','-ExecutionPolicy','Bypass','-File','D:\atlix-ml\scripts\run_pipeline.ps1'

Get-Content D:\atlix-ml\logs\pipeline_status.json          # phase, state, progress, last error, results when done
Get-Content D:\atlix-ml\logs\pipeline.log -Tail 20          # everything
Get-Content D:\atlix-ml\logs\phase_e_student.log -Tail 5    # one phase
nvidia-smi

# run (or redo) one phase by hand: delete its .done marker and outputs first (listed in each step)
D:\atlix-ml\.venv\Scripts\python.exe D:\atlix-ml\scripts\pipeline.py e_student
# smoke test on a tiny subset (output in D:\atlix-ml\work_tiny)
$env:ATLIX_TINY='1'; D:\atlix-ml\.venv\Scripts\python.exe D:\atlix-ml\scripts\pipeline.py
```
Redoing a phase means redoing every phase after it too, since each one feeds the next.

The model has one output vector with three class slices (animal / track / scat); the app picks the slice for the mode the user is in and applies softmax within it. The app loads TFLite (`docs/ios-tflite.md`, `assets/models/*_float16.tflite`), so the TFLite file is the deliverable; Core ML was not attempted (coremltools conversion needs macOS for validation).

## Step 9 — Clean and split (`b_clean`) — Done 10:24 PM AST
**What and why:** iNaturalist "track" and "scat" photos are noisy (live animals, bones, landscapes). This step runs BioCLIP 2 once over every photo and caches the image features. It then uses them to drop track/scat photos that don't look like a track or scat, and to drop near-duplicates. Photos are split into train / val / test by observer, so test photos come from people the model never saw, and the class lists are built.
**Settings:** BioCLIP 2 features, batch 128 (`BATCH_FEAT`), 16 loader workers. Zero-shot trace filter: keep a track/scat photo if P(trace prompts) ≥ 0.35 (`TRACE_KEEP`). Near-duplicates: cosine > 0.97 within the same observer + species (`DUP_COS`). Split by observer (hash of the iNat user id): 80% train / 10% val / 10% test, the same for every category. Track/scat capped at 1,200 train / 400 val+test photos per species (`CAP_TS_TRAIN/EVAL`). A class needs ≥ 20 train photos (animal) or ≥ 25 (track/scat) (`MIN_TRAIN`).
**In:** `data\manifest_*.parquet`, `data\images\…`. **Out (`work\`):** `feats_0000…0016.npy` (feature shards), `feats_clean.npy`, `clean.parquet` (cleaned manifest with labels and split), `classes.json`, `text_emb.npy`, `clean_stats.json`.
```powershell
Remove-Item D:\atlix-ml\work\state\b_clean.done, D:\atlix-ml\work\clean.parquet, D:\atlix-ml\work\classes.json   # + feats_*.npy if the photos changed
D:\atlix-ml\.venv\Scripts\python.exe D:\atlix-ml\scripts\pipeline.py b_clean
```
**Status:** Done, 9:35 → 10:24 PM AST (49.1 min). Featurised 273,038 photos at ~136–144 img/s. Trace filter kept track 52,455 / 68,150 and scat 36,883 / 39,047; 1,690 near-duplicates dropped. Final classes: **animal 2,273** (of 2,316 species), **track 100** (of 109), **scat 73** (of 76).

| Category | Train | Val | Test |
|---|---|---|---|
| animal | 131,701 | 15,352 | 17,495 |
| track | 41,083 | 5,554 | 5,002 |
| scat | 28,614 | 3,808 | 3,801 |

## Step 10 — Teacher: BioCLIP 2 linear probe + partial fine-tune (`c_teacher`) — Done 1:00 AM AST
**What and why:** this builds the most accurate model the PC can train, the "teacher" that the small phone model will learn from. It is too big for a phone (ViT-L/14). It is trained in two ways, and the better one on `val` is kept:
1. **Linear probe:** only a new classifier head is trained on the cached Step 9 features. The head starts from BioCLIP 2's text embeddings of the species names, so it starts at zero-shot accuracy. Settings: AdamW lr 2e-3 (head) / 5e-3 (logit scale), weight decay 1e-4, 15 epochs, batch 2048, cosine schedule; the best epoch is kept.
2. **Partial fine-tune:** the last 8 transformer blocks + final norm/projection + head are trained on the photos themselves (`T_UNFREEZE=8`). Settings: AdamW (backbone lr 1e-5, head 2e-4), 3% warm-up then cosine, label smoothing 0.1, bf16 AMP, batch 64 (`T_BATCH`; it falls back to 32/24/16/8 on CUDA out-of-memory), 300,000 samples (`T_SAMPLES`), RandomResizedCrop(224, 0.4–1) + flip + colour jitter, gradient clip 1.0, checkpoint every ~32k samples.

Model: `hf-hub:imageomics/bioclip-2` (open_clip). The score is the mean of animal / track / scat val top-1.
**In:** `clean.parquet`, `feats_clean.npy`, `text_emb.npy`, photos. **Out:** `probe.pt`, `probe.json`, `teacher_ck.pt` (checkpoint), `teacher_final.pt` (chosen teacher), `teacher_val.json`.
```powershell
Remove-Item D:\atlix-ml\work\state\c_teacher.done, D:\atlix-ml\work\teacher_final.pt, D:\atlix-ml\work\teacher_ck.pt
D:\atlix-ml\.venv\Scripts\python.exe D:\atlix-ml\scripts\pipeline.py c_teacher
```
**Status:** Done, 10:24 PM → 1:00 AM AST (156.6 min). The probe finished in ~20 s (best epoch 13). Fine-tune: 10:27 PM → 12:50 AM AST, batch 64 throughout, ~35–44 img/s (not the 183 img/s of the smoke test; data loading on the CPU is the limit), final loss ~1.6. Val comparison 12:50 → 1:00 AM AST. **Chosen: fine-tune.**

| Val top-1 (top-3) | Animal | Track | Scat | Mean top-1 |
|---|---|---|---|---|
| BioCLIP 2 zero-shot | 72.6% (88.1%) | 36.6% (60.2%) | 39.1% (64.0%) | 49.4% |
| Linear probe | 80.4% (92.0%) | 44.9% (70.0%) | 53.5% (78.5%) | 59.6% |
| **Fine-tune (chosen)** | **81.2% (92.7%)** | **46.6% (71.5%)** | **57.0% (81.2%)** | **61.6%** |

## Step 11 — Soft labels (`d_softlabels`) — Done 1:49 AM AST
**What and why:** the chosen teacher scores every train photo once and stores its full output (logits), not just its top answer. The student then learns the teacher's "soft" opinion ("80% elk, 15% red deer…"), which carries much more information than a single label. Each photo is scored in 2 views (`VIEWS=2`): a clean centre crop and one seeded augmentation, the exact crop the student will later see. Logits are stored in the photo's own category slice only.
**In:** `teacher_final.pt`, `clean.parquet`, photos. **Out:** `soft_0000…0012.npy` (13 shards of 16,384 rows × 2 views, float16, ~1.8 GB).
```powershell
Remove-Item D:\atlix-ml\work\state\d_softlabels.done, D:\atlix-ml\work\soft_*.npy
D:\atlix-ml\.venv\Scripts\python.exe D:\atlix-ml\scripts\pipeline.py d_softlabels
```
**Status:** Done, 1:00 → 1:49 AM AST (48.6 min), 13 / 13 shards for the 201,398 train photos, 70–92 photos/s (2 views each).

## Step 12 — Student: MobileNetV4 distillation (`e_student`) — Done 10:09 PM AST
**What and why:** this trains the small model that ships in the app. It is one network with one output vector split into three slices (animal / track / scat). It learns mostly to match the teacher's soft labels (distillation), plus a little from the true labels.
**Settings:** timm `mobilenetv4_conv_medium.e500_r256_in1k` (ImageNet-pretrained), 224 px input (`IMG`). Loss = 0.7 · T² · KL(teacher ‖ student) + 0.3 · cross-entropy, with T = 3 (`KD_T=3`, `KD_ALPHA=0.7`), per category slice. AdamW lr 1e-3, weight decay 0.02, cosine schedule, bf16, gradient clip 5.0. Batch 128 (`S_BATCH`), 8 epochs (`S_EPOCHS`) = 1,611,184 samples; it sees the same augmented view the teacher scored. 16 train loader workers. Val after every epoch with `PRED_WORKERS=6` loader workers; train and val loaders have `timeout=900` s, so a dead worker raises an error instead of hanging. Checkpoint every ~128k samples and at each epoch end; the best epoch (mean val top-1) is saved separately.
**In:** `soft_*.npy`, `clean.parquet`, photos. **Out:** `student_ck.pt` (checkpoint), `student_best.pt`, `student_final.pt`, `student_val.json` (at the end).
```powershell
Remove-Item D:\atlix-ml\work\state\e_student.done, D:\atlix-ml\work\student_*.pt   # keep student_ck.pt to resume instead of restarting
D:\atlix-ml\.venv\Scripts\python.exe D:\atlix-ml\scripts\pipeline.py e_student
```
**Status:** Done 10:09 PM AST (493 min of run time over three supervisor attempts; final val top-1 animal 31.0% / track 26.2% / scat 35.3%). Throughput was ~24–44 img/s, not the 347 img/s of the smoke test, because data loading on the CPU is the bottleneck (GPU near idle). Loss is down from 3.26 to ~2.44.

| Epoch val top-1 (top-3) | Animal | Track | Scat | Logged |
|---|---|---|---|---|
| Epoch 1 | 1.2% (3.1%) | 8.4% (21.0%) | 16.3% (36.8%) | 3:49 AM AST |
| Epoch 2 | 5.5% (12.1%) | 12.0% (27.6%) | 24.2% (47.7%) | 7:02 AM AST |
| Epoch 3 | 13.1% (25.2%) | 16.3% (34.3%) | 29.1% (55.6%) | 8:57 AM AST |
| Epoch 4 | 20.4% (35.3%) | 21.5% (41.5%) | 31.4% (57.7%) | 10:46 AM AST |
| Epoch 5 | 25.4% (42.1%) | 23.7% (44.2%) | 33.3% (59.5%) | 12:33 PM AST |

- **Stall ~5:30 AM AST, fixed:** at the epoch-2 val (step 396,800), the val loader started a second pool of 16 workers. That ran Windows out of commit memory (`WinError 1455 paging file is too small`), and the main process hung. Fix: `PRED_WORKERS=6` for val/predict plus `timeout=900` on the loaders (backup `pipeline.py.bak202612090600`). The hung python was killed, the supervisor restarted at 6:04 AM AST (attempt 2), and training resumed from `student_ck.pt` at 329,472 (~35 min lost). The epoch-2 val then ran cleanly (6:44 → 7:02 AM AST).
- At 8:05 AM AST: 524,800 / 1,611,184 (epoch 2.61), loss 2.44, 27 img/s; logged ETA 673 min (≈ 7:20 PM AST).

## Step 13 — Evaluation (`f_eval`) — Done 10:38 PM AST
**What and why:** this gives an honest score on photos never used for training or model choice. It reports top-1 / top-3 / macro top-1 on the held-out-observer `test` split for BioCLIP 2 zero-shot, the teacher and the student. It also scores the earlier fresh audit photos (416 track / 269 scat, restricted to species in the new class lists), where the models Atlix ships today scored 9.4% / 11.5% top-1.
**In:** `teacher_final.pt`, `student_final.pt`, `feats_clean.npy`, `text_emb.npy`, `D:\atlix-ml\audit\`. **Out:** `work\results.json`; headline test top-1 in `pipeline_status.json`.
```powershell
Remove-Item D:\atlix-ml\work\state\f_eval.done
D:\atlix-ml\.venv\Scripts\python.exe D:\atlix-ml\scripts\pipeline.py f_eval
```
**Status:** Done 10:09 → 10:38 PM AST (29.7 min). Results: see *v1 results* in the v2 plan below.

## Step 14 — Export to TFLite / ONNX (`g_export`) — Done 10:55 PM AST
**What and why:** this turns the student into files the phone app can load. Outputs: ONNX (opset 17), parity-checked against PyTorch with onnxruntime; TFLite float16 via WSL Ubuntu (`ml/export_tflite_wsl.sh`, litert-torch + ai-edge-quantizer; best effort, it never fails the pipeline); and a class map with each category's offset/length plus the input preprocessing (shorter side to 224 bicubic, centre-crop 224, RGB 0–1, timm mean/std).
**In:** `student_final.pt`, `classes.json`. **Out (`D:\atlix-ml\export\`):** `atlix_student_float16.tflite`, `atlix_student.onnx`, `atlix_student.pt`, `atlix_classes.json`, `export_info.json`, `README.md`.
```powershell
Remove-Item D:\atlix-ml\work\state\g_export.done
D:\atlix-ml\.venv\Scripts\python.exe D:\atlix-ml\scripts\pipeline.py g_export
```
**Status:** First run 10:38 → 10:39 PM AST: ONNX fine (parity 9.5e-06), but the log said `TFLite export failed: TypeError('can only concatenate str (not "NoneType") to str')`.
**Cause:** `pipeline.py` ran the WSL conversion with `subprocess.run(..., capture_output=True, text=True)`. On Windows `text=True` decodes the output with the ANSI code page (cp1252). The UTF-8 output from TensorFlow/litert (progress bars, `█`) raised a UnicodeDecodeError in the reader thread, so `r.stdout`/`r.stderr` came back as `None`, and the log line `r.stdout + r.stderr` threw the TypeError. The conversion itself had worked; only the Python side lost track of it.
**Fix** (backup `pipeline.py.bak202612092255`, box copy synced): `encoding='utf-8', errors='replace'` plus `PYTHONUTF8=1` in the child env, and a None-safe log line. Re-ran only `g_export` 10:54 → 10:55 PM AST: `export_info.json` now has `"tflite": true`.
**Validation** (`D:\atlix-ml\work\tflite_check\`): 200 test photos (67 animal / 67 track / 66 scat), same preprocessing for all. TFLite input `[1,3,224,224]` float32, output `[1,2446]` = 2,273 + 100 + 73 classes from `atlix_classes.json`. Top-1 agreement within the category slice: **TFLite vs PyTorch 100%** (200/200, every category), ONNX vs PyTorch 100%. Max abs logit diff: TFLite 0.043 (mean 0.0018, float16 weights), ONNX 2.9e-05. Top-1 accuracy on these 200: 41.5% for both.

| v1 export file (`D:\atlix-ml\export`, copied to `export_v1`) | Size |
|---|---|
| `atlix_student_float16.tflite` | 23.4 MB |
| `atlix_student.onnx` | 46.2 MB |
| `atlix_student.pt` | 46.7 MB |
| `atlix_classes.json` | 327 KB |
| `results.json`, `export_info.json`, `README.md` | 2.7 KB, 0.2 KB, 1.5 KB |


## v2 plan (decided 10:56 PM AST, Mark)

### v1 results (held-out-observer test split, top-1 / top-3)
| Model | Animal (17,495) | Track (5,002) | Scat (3,801) | Audit track (403) | Audit scat (267) |
|---|---|---|---|---|---|
| BioCLIP 2 zero-shot | 73.1% / 87.5% | 34.8% / 57.2% | 40.5% / 64.5% | 35.2% / 57.3% | 49.4% / 69.3% |
| Teacher (BioCLIP 2 fine-tuned) | 81.5% / 92.1% | 46.4% / 70.3% | 57.6% / 80.4% | 45.4% / 68.0% | 59.6% / 80.2% |
| **v1 student** (MobileNetV4 conv-medium, 224 px) | **33.3%** / 49.7% | **26.7%** / 49.3% | **36.8%** / 61.2% | 17.1% / 34.0% | 28.1% / 50.2% |
| Models Atlix ships today | – | – | – | 9.4% top-1 (all 416) | 11.5% top-1 (all 269) |

**Why v1 isn't shipping:** the student keeps well under half of the teacher's animal accuracy (33% vs 82%) and is about 20–30 points behind it on tracks and scat (on the audit photos it is under 40% of the teacher's score). It still beats the shipped models on tracks and scat, but it is far below BioCLIP zero-shot on animals. The gap is mostly a training-budget problem, not a capacity problem. v1 only ran 8 epochs, and val top-1 was still climbing about 3–5 points per epoch when it stopped (animal 20.4 → 25.4 → 31.0% at epochs 4 / 5 / 8). Epochs were slow (~30 img/s, about 2 h each) because every step read random full-size JPEGs from the `D:` drive, which is a SATA **HDD** (TOSHIBA DT01ACA100), so the GPU sat near idle. The student also only had 2 teacher views per photo and a 224 px input.

### The five changes, and why
1. **Train much longer, cosine LR, early stopping on val.** v1 hadn't plateaued. v2 allows up to 35 epochs with a cosine schedule (1-epoch linear warm-up, then cosine down to 1% of the peak). It checks the val score (mean top-1 over animal / track / scat, same as v1) after every epoch and keeps the best epoch. It stops after 5 epochs without a gain above 0.1 point, but never before epoch 8. Weights are averaged with an EMA (decay 0.9998), and the EMA copy is what gets evaluated and exported.
2. **Run the teacher once, cache its outputs, and make epochs cheap.** This has two parts:
   - (a) A **packed photo cache**: every clean photo (252,410, all splits) is re-encoded once at shorter side 320 px, JPEG q85, into 31 contiguous shard files (`D:\atlix-ml\work_v2\cache\cache_XXXX.bin` + `.idx.npy`, ~11 GB). That turns HDD random reads into one sequential read, and the shards are read through once at the start of each training phase so Windows keeps them in RAM.
   - (b) **Cached teacher views**: for each of the 201,398 train photos the fine-tuned teacher scores 5 fixed views: the centre crop plus 4 augmentations (random-resized crop with scale 0.35–1, flip, brightness / contrast / saturation jitter). The augmentations are seeded per (photo_id, view) with a self-contained NumPy RNG, so the student sees the exact crop the teacher scored. Each view keeps the teacher's top-128 logits within the photo's category slice; tracks (100) and scat (73) keep all of theirs. They are stored as int16 index + float16 value in `D:\atlix-ml\work_v2\tk_XXXX.npz` (~0.5 GB). Embeddings are not cached, because the loss only uses logits.

   Augmentation stays sensible: each epoch picks one of the 5 cached views per photo at random, and the training rows get re-shuffled every epoch.
3. **Two students in sequence** (one GPU job at a time): `mobilenetv4_conv_small.e3600_r256_in1k` (small, ~5.7M params with the 2,446-class head, ImageNet-trained at 256 px), then `mobilenetv4_conv_medium.e500_r256_in1k` (medium, ~11.7M params, same backbone as v1). Note: v1 was *medium*, not small. Small gives the app a ~11 MB option, and medium shows what the extra epochs and resolution buy over v1.
4. **Location prior.** It counts research-grade iNaturalist observations from the training manifests (train observers only, so no test leakage), one per observation, on a **2° lat/lon grid** (90 × 180 cells) per species and category. It then applies 3×3 neighbourhood smoothing (weights 1 / 0.5 / 0.25). The app combines it as `score_c = log softmax(image logits)_c + w · log((n_c + α·g_c) / (N_cell + α))`, where n is the species count in the cell, N the cell total and g the global species frequency. α (0.5–32) and w (0–1.5) are tuned on val rows with coordinates, separately per model. With no location, the plain softmax is used. Shipped as `atlix_geo_prior.bin` (CSR per category: uint32 cell pointers, uint16 class, float16 count; ~1.1 MB) plus `atlix_geo_prior.json` (grid, byte layout, α, w, global prior), with the combining rule in each export README.
5. **Higher input resolution: 288 px** (v1: 224). Both backbones were ImageNet-trained at 256 px and are usually tested at 288–320. 288 gives tracks and scat (often small in wide shots) ~65% more pixels while keeping phone latency reasonable. The batch is capped at 128, and on CUDA OOM it falls back to 96 → 64 → 48 and resumes from the last checkpoint. The teacher always sees the same crop downsampled to 224 px (its native size).

### Exact configuration (`D:\atlix-ml\scripts\pipeline_v2.py`, copy in `ml/`)
| Setting | v2 |
|---|---|
| Students | small `mobilenetv4_conv_small.e3600_r256_in1k`, medium `mobilenetv4_conv_medium.e500_r256_in1k` (timm, ImageNet-pretrained) |
| Input | 288 × 288; eval/app: shorter side → 288 bicubic, centre-crop, timm mean/std |
| Loss | 0.7 · T² · KL(teacher top-k soft targets ‖ student, T = 2) + 0.3 · CE(hard label, label smoothing 0.1), per category slice (`kd_ce_loss`) |
| Optimiser | AdamW, peak lr **1e-3 (small) / 7.5e-4 (medium)**, weight decay **0.02** (not on norms / biases), grad clip 5, bf16 autocast, channels-last. *(First launch used 2e-3 / 1.5e-3 and wd 0.05: that collapsed, see the run log.)* |
| Regularisation | drop-path 0.05 (small) / 0.1 (medium), EMA 0.999 (was 0.9998). Each epoch both the raw and the EMA model are validated; the better one is kept as `best` and exported |
| Schedule | max **30** epochs × 201,398 photos (was 35); 1-epoch warm-up, cosine to 1%; early stop patience 5 (min 8 epochs) |
| Batch | 128 (OOM fallback 96 / 64 / 48) |
| Photo cache location | `C:\atlix-fast\cache` (NVMe copy of `work_v2\cache`, 9.9 GB, marker `copy.done`; `pipeline_v2.py` uses it when the marker exists, else falls back to the D: copy) |
| Loaders | train: 12 worker processes; val/test/teacher: 12 threads in-process (no second worker pool, so no repeat of the v1 commit-memory hang) |
| Teacher cache | 5 views × top-128 logits, `work_v2\tk_*.npz`; full centre-crop teacher logits for val/test in `work_v2\teacher_{val,test}.npy` |
| Checkpoints | `work_v2\student_<name>_ck.pt` every 1,500 steps and every epoch; `_best.pt` (best val EMA), `_final.pt` |
| Location prior | 2° grid, 3×3 smoothing, train observers only; α ∈ {0.5, 2, 8, 32}, w ∈ {0 … 1.5} tuned on val |

**Phases** (each leaves `work_v2\state\<phase>.done`; logs `D:\atlix-ml\logs\phase_v2*.log`, status `logs\pipeline_v2_status.json`):
`v2a_cache` (rows + packed cache) → `v2b_geo` (location prior) → `v2c_teacher` (cached teacher views) → `v2d_small` → `v2e_medium` → `v2f_eval` → `v2g_export`.

**Supervisor:** the same pattern as v1. `run_pipeline_v2.ps1` (mutex `Global\atlix-pipeline-v2`, up to 8 attempts with 5 min between, log `logs\pipeline_v2.log`) is started at logon by the scheduled task `AtlixPipelineV2` (`register_task_v2.ps1`), so a reboot resumes from the last checkpoint. Smoke test: `$env:ATLIX_V2_TINY='1'; python pipeline_v2.py` (336 photos, output in `D:\atlix-ml\work_v2_tiny`). It passed end to end at 11:10 PM AST: cache, prior, teacher, both students, eval, ONNX and TFLite export, and validation.

### Outputs
- `D:\atlix-ml\export_v2_small\` and `D:\atlix-ml\export_v2_medium\`: `atlix_student.onnx`, `atlix_student_float16.tflite` (validated against PyTorch on 200 test photos; the threshold is ≥99% top-1 agreement), `atlix_student.pt`, `atlix_classes.json`, `atlix_geo_prior.bin` / `.json`, `results.json` (v1 format plus `student_v1_baseline`, `geo_prior`, `export` sizes and latency), `export_info.json`, `README.md`.
- `D:\atlix-ml\work_v2\results_v2_summary.json`: all models side by side, with and without the prior.
- `D:\atlix-ml\export_v1\`: the v1 baseline (unchanged copy of `export\`).

### How success is judged
- Test top-1 / top-3 per category for v2 small and v2 medium against the v1 student and the teacher. To keep it fair, all of these are re-scored on the same cached photos with a centre crop. The v1 full-photo numbers above stay as the record.
- The same metrics with the location prior, on test rows that have coordinates (α and w picked on val only).
- The audit sets (403 track / 267 scat fresh photos) for the v2 students, against v1 and the shipped 9.4% / 11.5%.
- Size (MB) and CPU latency (batch 1, median of 50: ONNX Runtime 4 threads on Windows, TFLite XNNPACK 4 threads in WSL). These are desktop numbers (i7-14700F); a phone will be slower, but the ratios hold.
- TFLite top-1 agreement with PyTorch must be ≥99% on 200 test photos.
- Rough bar for "worth shipping": the student closes at least half the v1 student→teacher gap on animals (≥ ~57% top-1), with tracks and scat ≥ v1 + 5 points. Whether to ship is Mark's call.

### Expected timing
Original estimate (11:20 PM AST): finish ~5:05–6:40 AM. **Revised 3:45 AM AST after the small-student collapse (below):**
- cache (done 12:10 AM), prior (done), teacher views (done 2:03 AM; it took 112 min, not 75)
- v2d_small: restarted 3:36 AM, ~1,140 img/s, ~3 min per epoch + ~50 s val (raw + EMA); at most 30 epochs → done by ~5:35 AM, earlier if early stopping triggers
- v2e_medium: ~900 img/s expected, ~3.7 min + val per epoch → done by ~8:00 AM at the latest
- v2f_eval + v2g_export: ~25 min → **expected finish ~6:30–8:30 AM AST**

### v2 run log
- 11:12 PM AST: launched through the scheduled task `AtlixPipelineV2` (supervisor attempt 1). `v2a_cache` is running: 252,410 rows, all with coordinates, ~120 img/s, ETA ~11:50 PM AST.
- 3:26 AM AST: **small student collapsed** (watchdog). Val top-1 epoch 1: animal 0.12% / track 4.7% / scat 5.0%; epochs 2–3: track 2.3%, scat 2.1% (constant class). Train loss stuck at ~16–17 from epoch 0.3. Also slow: 109–125 img/s, GPU idle, D: (HDD) at 100%. I stopped `AtlixPipelineV2` and its Python (nothing else touched) and moved `student_small_ck.pt`, `student_small_best.pt` and the log to `D:\atlix-ml\work_v2\collapsed_small_20261210\`. The cache, prior and teacher outputs were kept.
  - **Checked and fine:** (1) *Alignment:* for 600 random train photos × random views I re-ran the live teacher on the cached image and compared with the cached top-k: top-1 identical for 600/600, logit difference 0.0, and the teacher's top-1 matches the label 92% (animal) / 56% (track) / 71% (scat), so cache images, labels, class ids and teacher top-k all line up (index `p` → row `tr[p]` → cache shard, labels and `TI/TV[p, view]`). (2) *Loss:* with student logits = the scattered teacher top-k, KL = 0.000; +N(0,1) noise gives KL 0.47; uniform gives 10.56; one gradient step lowers the loss. Temperature, top-k scatter into the 2,446-slot output, label smoothing and CE are correct (the first loss number is only large because it was CE with the teacher's own entropy (~4 nats × T² × 0.7) included; it is now logged as a true KL).
  - **Root cause (verified by A/B):** the learning rate. 2,048-photo overfit test, small student, 400 steps, batch 128: at **peak lr 2e-3** (the setting used) loss only moved 15.4 → 14.5 (KL·T²) and train top-1 was 1.2% / 5.5% / 8.1% (animal / track / scat); at **lr 1e-3** the KL went 15.4 → 1.0 and train top-1 was 71% / 56% / 68%. The 2e-3 + wd 0.05 AdamW recipe knocks the pretrained MobileNetV4-small into a flat region. Contributing: the EMA (decay 0.9998, about 5,000 steps) lagged far behind the raw weights, so the val numbers were of a nearly untrained average.
  - **Why it was slow:** the packed photo cache was on D: (SATA HDD). 12 loader workers did random reads of ~45 KB chunks, which is ~120 IOPS = ~120 img/s with the GPU idle; the 10 GB sequential warm-up did not stay in the page cache.
  - **Fixes** (`pipeline_v2.py`, backup `pipeline_v2.py.bak202612100335`, repo `ml/` copy updated): peak lr 1e-3 (small) / 7.5e-4 (medium), wd 0.02 (as v1), EMA 0.999, raw model evaluated every epoch with EMA as a second eval (better one kept), max epochs 30, KD logged as a true KL, and the photo cache copied to `C:\atlix-fast\cache` (NVMe, 55 s). Diagnostics are in `ml/diag_v2.py` (`align`, `loss`, `overfit`). Teacher top-k tensors are loaded into RAM at start, so they needed no move.
  - **Throughput:** 125 img/s → ~1,140 img/s (about 9×); GPU 71%, the CPU is now the limit (JPEG decode and augmentation).
- 3:36 AM AST: relaunched through the same task/supervisor; `v2d_small` restarted from scratch. **Epoch 1 validation (3:40 AM): raw 8.4% / 9.9% / 19.8% (animal / track / scat), EMA 17.0% / 12.6% / 25.8%** (kept EMA, score 0.185), against 0.12 / 4.7 / 5.0% before and v1's 1.2 / 8.4 / 16.3% at epoch 1. Training loss 6.1 and falling.

### v2 results (finished 7:07 AM AST, Dec 10)
Timeline: v2d_small 3:37 → 4:51 AM (30 epochs, best val score 0.425), v2e_medium 4:51 → 7:01 AM (30 epochs, best val score 0.503), v2f_eval 7:01 → 7:06 AM, v2g_export 7:06 → 7:07 AM. Supervisor log ends `ALL V2 PHASES DONE` / `supervisor v2: finished OK`. Source: `work_v2\results_v2_summary.json`, `logs\pipeline_v2_status.json`.

**Held-out-observer test split, top-1 / top-3** (all re-scored on the same packed cache, centre crop; v1 at 224 px, v2 at 288 px, teacher at 224 px; every test row has coordinates):

| Model | Animal (17,495) | Track (5,002) | Scat (3,801) |
|---|---|---|---|
| Teacher | 80.8% / 91.6% | 46.1% / 70.4% | 56.8% / 78.6% |
| v1 student (re-scored) | 32.9% / 49.5% | 26.8% / 49.2% | 37.1% / 61.0% |
| **v2 small** | 54.5% / 71.1% | 32.3% / 55.7% | 42.7% / 67.4% |
| **v2 medium** | **64.5%** / 80.1% | **40.4%** / 64.2% | **48.0%** / 73.2% |

**With the location prior** (α, w tuned on val per model):

| Model (α, w) | Animal | Track | Scat |
|---|---|---|---|
| Teacher (2, 0.6) | 87.2% / 95.0% | 51.1% / 75.1% | 60.7% / 83.1% |
| v1 student (0.5, 0.8) | 51.3% / 68.8% | 31.5% / 57.2% | 43.3% / 69.0% |
| **v2 small** (0.5, 0.6) | 68.4% / 82.4% | 38.6% / 62.7% | 49.6% / 74.5% |
| **v2 medium** (2, 0.6) | **76.4%** / 88.1% | **46.1%** / 71.1% | **54.5%** / 79.0% |

**Audit photos, top-1 / top-3** (no prior; 403 track / 267 scat in our classes):

| Model | Audit track | Audit scat |
|---|---|---|
| Models Atlix ships today | 9.4% top-1 (all 416) | 11.5% top-1 (all 269) |
| v1 student | 17.1% / 34.0% | 28.1% / 50.2% |
| v2 small | 24.6% / 43.9% | 33.0% / 58.4% |
| v2 medium | 32.3% / 53.6% | 38.6% / 62.6% |
| Teacher (v1 run) | 45.4% / 68.0% | 59.6% / 80.2% |

**Size and CPU latency** (desktop i7-14700F, batch 1, 4 threads; phone will be slower):

| Model | Params | TFLite fp16 | ONNX | TFLite latency | ONNX latency | TFLite vs PyTorch top-1 agreement (200 photos) |
|---|---|---|---|---|---|---|
| v1 (medium, 224 px) | – | 23.4 MB | 46.2 MB | not measured | not measured | 100% |
| v2 small (288 px) | 5.63 M | 11.4 MB | 22.5 MB | 1.77 ms | 2.3 ms | 99.5% (animal 100%, track 98.5%, scat 100%); max abs diff 0.056 |
| v2 medium (288 px) | 11.57 M | 23.4 MB | 46.2 MB | 6.95 ms | 6.54 ms | 100% (every category); max abs diff 0.019 |

Location prior file: `atlix_geo_prior.bin` 1.1 MB (plus `.json`) in each export. Both exports passed the ≥99% check (`export_validation_ok` true for small and medium).

**Against the "worth shipping" bar:** medium clears it (animal 64.5% ≥ ~57%; track 40.4% and scat 48.0% are +13.6 / +10.9 points over re-scored v1). Small misses the animal bar (54.5%) but clears tracks (+5.5) and scat (+5.6). Medium closes about 66% of the v1→teacher gap on animals without the prior.

**Warnings seen:** `RuntimeWarning: overflow encountered in cast` at `pipeline_v2.py:395` during eval (saving predicted logits as float16; only the cached `logits_*.npy` files are affected, as the scores are computed from the float32 values). Deprecation notices only for the legacy TorchScript ONNX exporter and `ai-edge-quantizer` (now LiteRT Quantizer); jax ran on CPU in WSL. None affected the results.

### v2 medium in the app (Dec 10, build 1.0.11+10)
Mark, 7:40 AM AST: "Ship medium then let's think about how to improve it further." Shipped in atlix commit `f09d49c` (replaces the footprint and feces YOLO detectors; adds an *Animal photo* option; location prior applied when the map has a location). App details: `docs/track-id.md`.

- **Runtime fix:** the litert-torch export keeps 128 of its 163 weight buffers outside the flatbuffer. The app's runtime (TensorFlowLiteC 2.12 via `tflite_flutter` 0.11) can't read those: tflite-runtime 2.13 on the PC fails with `Input tensor 156 lacks data`, with or without XNNPACK, while the app's plant model runs. `ml/ship/inline_buffers.py` re-serialises the model with every buffer inline (23,371,156 bytes). The inlined file on tflite-runtime 2.13: 200/200 top-1 agreement with PyTorch on the export-check inputs, max abs logit diff 0.0194. `export_v2_medium` itself is unchanged; the app copy is `work_v2\ship\app_assets\`.
- **Sanity check, 12 test photos** (4 per category, seed 7; `ml/ship/pick_samples.py`, `pc_ref.py`; fixtures in the app repo `test/fixtures/track_id/`):
  - App ranking + location prior (Dart) on the PC's logits: top-1 matches the PC on 12/12 without and 12/12 with the prior (and the same top-5 with the prior).
  - App preprocessing (Dart port of Pillow's bicubic resize): per-channel means within 0.02 of the PC on 12/12; per-photo mean abs tensor difference 0.005–0.017 (JPEG decoders differ).
  - PC TFLite on the app's own tensors: top-1 matches 12/12 without the prior and 11/12 with it (animal_772668817, a Yellow-breasted Chat that both get wrong: PC with prior Canada Warbler, app tensor with prior Hispid Pocket Gopher).
  - App's real runtime (iPhone 17 Pro Max simulator, TensorFlowLiteC 2.12): the model loads, input `[1, 3, 288, 288]`, top-1 without the prior matches the PC on 12/12 (`integration_test/track_model_test.dart`).
- **Audit photos through the shipped TFLite with the app's preprocessing** (no prior; `analysis\audit_medium_tflite.json`): track 31.3% / 53.6% top-1 / top-3 (403 photos), scat 38.6% / 62.6% (267). PyTorch on the GPU gave 32.3% / 53.6% and 38.6% / 62.6%.

## v3 ideas (analysis Dec 10, no training run)
Source: `D:\atlix-ml\work_v2\analysis\medium_weakness.json` (`analyze_medium.py`, cached `logits_medium_test.npy` + `teacher_test.npy`, α 2 / w 0.6) and `audit_medium_tflite.json`. All test rows have coordinates; "with prior" unless marked.

### Where v2 medium is weak
| | Animal | Track | Scat |
|---|---|---|---|
| Test rows / classes with test rows | 17,495 / 2,258 | 5,002 / 93 | 3,801 / 62 |
| Top-1 plain → with prior | 64.5% → 76.4% | 40.4% → 46.1% | 48.1% → 54.5% (summary file: 48.0% plain) |
| Teacher with prior | 87.2% | 51.1% | 60.7% |
| Macro top-1 (mean per class) | 76.0% | **27.2%** | **33.8%** |
| Classes at 0% top-1 | 46 | **30 of 93** | **19 of 62** |
| Top-5 with prior | 91.5% | 80.2% | 85.9% |
| Errors the teacher gets right | **57.0%** | 24.8% | 27.0% |
| Errors with the true label in the top 5 | 63.8% | 63.3% | 69.1% |
| Errors within the same genus | 22.4% | 3.7% | 5.7% |
| Train photos per class (min / median / max) | 20 / 61 / 92 | 26 / 268 / 1,154 | 25 / 157 / 1,184 |
| Spearman(class top-1, log train photos) | 0.06 | 0.72 | 0.69 |

**1. Long tail on tracks and scat (biggest problem).** Top-1 by training photos per class (with prior / plain):

| Train photos | Track classes, test rows, top-1 | Scat classes, test rows, top-1 |
|---|---|---|
| 20–49 | 13, 45, 4.4% / 4.4% | 6, 53, 7.5% / 18.9% |
| 50–99 | 9, 55, 7.3% / 12.7% | 9, 169, 10.7% / 16.6% |
| 100–199 | 15, 160, 8.1% / 10.6% | 18, 263, 15.6% / 19.4% |
| 200–499 | 21, 564, 25.4% / 28.4% | 8, 249, 49.8% / 45.0% |
| 500–999 | 25, 2,508, 52.4% / 44.1% | 5, 489, 72.0% / 69.1% |
| ≥1,000 | 10, 1,670, 49.6% / 43.8% | 16, 2,578, 59.4% / 50.0% |

Below 200 training photos, tracks score 4–8% and scat 8–16%. **The location prior makes rare classes worse**: it helps classes with ≥500 photos but lowers every track bin under 500 and every scat bin under 200 (scat 20–49: 18.9% → 7.5%). The model's errors flow into a few big classes. Wrong predictions per class: track Common Raccoon 225, White-tailed Deer 201, Red Fox 169, Coyote 161; scat Coyote 348, American Black Bear 169, White-tailed Deer 147. Audit failures follow the same pattern: the median training count of the true class is 238 for track misses vs 680 for hits, and 173 vs 765 for scat.

**2. Track and scat confusions are across families, not near-species.** Only 3.7% / 5.7% of errors are in the same genus. Top pairs (both directions, test): track Eastern Gray ↔ American Red Squirrel 49, Coyote ↔ Red Fox 44, Virginia Opossum ↔ Common Raccoon 40, River Otter ↔ American Mink 40, Moose ↔ White-tailed Deer 35, White-tailed Deer ↔ Wild Boar 33; scat Coyote ↔ Bobcat 50, Wapiti ↔ Mule Deer 46, Common Raccoon ↔ American Black Bear 40, White-tailed Deer ↔ Eastern Cottontail 40, Ringtail ↔ Gray Fox 38. Audit misses: Eastern Fox → Eastern Gray Squirrel 4, Fisher → Red Fox scat 5. Classes at 0% with ≥10 test photos include, for track, Pronghorn, Burrowing Owl, Mountain Goat, Hispid Cotton Rat, Eastern Fox Squirrel and Ring-necked Pheasant; for scat, Domestic Dog (25 test photos), Virginia Opossum (21), Northern Flicker, Domestic Cat and Eastern Gray Squirrel.

**3. The teacher caps tracks and scat.** The teacher itself is at 51.1% / 60.7% (macro 34.3% / 42.0%), and it gets only a quarter of medium's track/scat errors right. Distilling harder can't add much here; the teacher and the data have to improve.

**4. Animals: distillation gap, not data.** Training photos per class are capped (20–92), so accuracy barely depends on count (Spearman 0.06). The student is 10.8 points under the teacher (76.4% vs 87.2%), and the teacher gets 57.0% of the student's errors right. The rest are look-alikes: Wedge-tailed ↔ Galapagos Shearwater 19, Black-vented ↔ Galapagos Shearwater 11, Iceland ↔ American Herring Gull 7, Calliope ↔ Broad-tailed Hummingbird 7, storm-petrels; bats (Pallas's Long-tongued Bat and Honduran Yellow-shouldered Bat 9.1%, Townsend's Big-eared Bat 20%).

### Ranked v3 plan
Gains are estimates to be checked, not measurements. Costs are on this PC (RTX 4070).

| # | Idea | Grounded in | Expected gain | Cost |
|---|---|---|---|---|
| 1 | **Fix the prior and the class bias post-hoc**: tune α and w **per category** on val (today one w = 0.6 for all three), flatten the prior (counts^p) and add logit adjustment (subtract τ·log class prior from track/scat scores), tuned on val. | Prior lowers every track bin < 500 and scat bin < 200; errors pile into 5–7 big classes; 30 + 19 classes at 0% | Track/scat macro top-1 up clearly (rare bins are at 4–16%); top-1 roughly flat to slightly up; no change to the model file, only `atlix_geo_prior.json` values and a small app change | Minutes on CPU on the cached `logits_medium_val/test.npy`; no training. A small app update |
| 2 | **More track and scat photos for the 37 track and 33 scat classes under 200 training photos** (and the audit's worst species): add older years, more observers, and research-grade "evidence of organism" photos of these taxa; re-run cleaning with the same held-out observers. | Spearman 0.72 / 0.69; < 200 photos → 4–16% top-1 | The biggest lever for track/scat; classes that move from < 200 to 200–499 photos have scored 25–50% in v2 | Hours of downloading (Step 8 pipeline), then one overnight run of teacher + student |
| 3 | **Stronger teacher for tracks and scat**: fine-tune more BioCLIP 2 blocks (or the whole ViT-L/14 at low LR) on track/scat only, with class-balanced sampling; regenerate soft labels for those rows. | Teacher only 51.1% / 60.7% (macro 34.3% / 42.0%); 75% of student errors are also teacher errors | Raises the ceiling the student is distilled toward; track/scat are the weakest jobs | One GPU night (12 GB VRAM: needs gradient checkpointing / small batch); soft labels for ~0.4 M rows |
| 4 | **Close the animal distillation gap**: more cached teacher views per photo (NVIEWS 5 → 10), a longer schedule, or feature distillation; keep medium at 288 px. | Student 76.4% vs teacher 87.2%; teacher right on 57.0% of student errors | Part of the 10.8-point gap on animals | One overnight run (cache grows ~2×; check C: NVMe space first) |
| 5 | **App: show "look-alikes" from the top 5**, and say when the top two are close. | True label in the top 5 for 63–69% of errors; top-5 is 80.2% / 85.9% / 91.5% | Better user outcome now, with no model change | Small app change |
| 6 | **Ask for a second photo or angle** when confidence is low (tracks especially), and average the two predictions. | Track top-1 46.1% vs top-5 80.2% | Unmeasured; test on the audit set first | Small app change + an offline check on the audit photos |

Order: 1 and 5 first (no training, cheap). Then 2 + 3 together in one overnight run (data plus teacher, since track/scat are capped by both). Then 4.

## Pipeline files and PC settings
### Work folder (`D:\atlix-ml\work`)
`clean.parquet` (cleaned manifest with labels), `classes.json`, `text_emb.npy`, `feats_*.npy` (BioCLIP 2 features), `probe.pt`, `teacher_ck.pt` / `teacher_final.pt`, `soft_*.npy` (teacher logits), `student_ck.pt` / `student_best.pt` / `student_final.pt`, `results.json`. Export: `D:\atlix-ml\export\` (`atlix_student_float16.tflite`, `atlix_student.onnx`, `atlix_student.pt`, `atlix_classes.json`, `README.md`, `results.json`).

### PC power settings (so it keeps running overnight)
Recorded 8:00 PM AST before any change: active plan **High performance** (`8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c`); *Sleep after* AC 0 / DC 0 (never), *Hibernate after* AC 0 / DC 0 (never), hybrid sleep on, wake timers AC on. Already "never", so nothing was changed. To restore Windows' usual behaviour: `powercfg /change standby-timeout-ac 30` (and `hibernate-timeout-ac`, or switch plan with `powercfg /setactive SCHEME_BALANCED`).

## Remaining TODO
- v1 reviewed (student far below the teacher) → v2 run (longer training, cached teacher views, 288 px, two students, location prior); see *v2 plan*.
- v2 done 7:07 AM AST Dec 10 (see *v2 results*). Mark picked medium; **shipped in the app** (commit `f09d49c`, build 1.0.11+10) with the location prior for every category.
- v3: see *v3 ideas* (start with the no-training items 1 and 5).
- Core ML export (not done).

## Reproducing from scratch
1. Steps 1–5 above on a fresh PC (only `uv.exe` is downloaded by hand; everything else is uv/pip). Also `uv pip install onnx onnxruntime onnxscript` and, for TFLite, the WSL Ubuntu venv that `ml/export_tflite_wsl.sh` creates on first use.
2. Copy `ml/*` from this repo to `D:\atlix-ml\scripts` (`ml/heldout/` too; the audit photos live in `D:\atlix-ml\audit\`).
3. Run the three `build_manifest.py` commands (Step 6–7). iNat data changes daily, so counts will differ slightly.
4. Run `start_download.ps1` (Step 8; check the animal static photos actually download, see Step 8), then `run_pipeline.ps1`, which runs Steps 9–14 unattended (see *How the pipeline runs*).
5. Check the teacher choice in `work\teacher_val.json` (Step 10), the per-epoch student val in `logs\phase_e_student.log` (Step 12), `work\results.json` (Step 13), and the files in `D:\atlix-ml\export\` (Step 14).
