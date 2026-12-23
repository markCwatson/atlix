# Changelog

Notable changes to Atlix Outdoors. Build numbers are the `+N` part of the
`pubspec.yaml` version; each one was uploaded to TestFlight.

## 1.0.29 (build 42) - 2026-12-23

### Map layers

- New offline Trails & Woods Tracks overlay: trail packs for the visible area download automatically and stay available offline (OpenStreetMap trails, USDA Forest Service National Forest trails, and Nova Scotia topographic trails and woods tracks).
- Tap a trail to open its sheet with the trail type, the whole named trail length, surface, and climb and elevation for the tapped segment, plus the trail's data source.
- Trail search (long-press the Trails button) searches named trails in downloaded packs and saved hikes.
- Saved hikes can be followed as a personal trail from the saved hike tracks list.
- Trail data credits (from each pack's own metadata) are added to the map attribution, and the trail sheet shows the source credit.
- New offline Hunting Units overlay with unit boundaries and labels for ON, AB, BC, SK, MB, NB and NS, and for Michigan, Nebraska, Kentucky and Vermont. Tap a unit to see its unit, name, type, agency and source, and drop a waypoint there.
- Land overlay adds Quebec public land use plan zones and Manitoba provincial forests and Crown wildlife lands.
- Long Land Overlay category labels now wrap instead of overflowing.

## 1.0.24 (build 29) - 2026-12-13

### Map HUD

- Mapbox scale bar no longer runs off the right edge on iPhone: it now sits in the bottom row to the right of the Mapbox wordmark, with the (i) attribution button bottom-right.
- Left and right map button columns now sit at the same height, above the bottom row (the AI button no longer covers the Mapbox wordmark).
- Changing units keeps the scale bar in place.

## 1.0.23 (build 28) - 2026-12-13

### Map HUD

- Rifle/shotgun profile pill moved up to the top-left, right under the safe area.
- Map scale bar moved to the bottom-right corner, below the right-hand map buttons.
- Compass always shows at the top-right (no longer fades out facing north), so the weather pill sits under it consistently.

### Rifle profiles: calibres and rifles

- Calibre is now picked from a searchable cartridge list instead of typed: each entry shows the SAAMI/CIP bullet diameter (in and mm) and category, and the diameter is locked to the cartridge and used in the ballistic solution (stability and spin drift).
- Picking a rifle preset lists that rifle's chamberings first.
- "Custom calibre" for wildcats requires a name and a bullet diameter between 0.170" and 0.750".
- Saved profiles with typed calibres migrate automatically; unrecognised text opens as a custom calibre with the old estimate to confirm.
- Catalog grows to 50 calibres (adds .204 Ruger, .22 WMR, .17 WSM, .17 Mach 2, .22 Hornet, .222 Rem, .220 Swift, .224 Valkyrie, 6mm ARC, .260 Rem, 6.5x55, .280 AI, 7.62x39, .300 Savage, .303 British, .257/.300 Wby Mag, .300 RUM, .338 Lapua, .35 Whelen, .375 H&H, .360 Buckhammer, .400 Legend, .444 Marlin), 35 rifle presets and 423 Hornady/Federal factory loads.

## 1.0.22 (build 27) - 2026-12-13

### Field Manual diagrams

- Redrew and corrected the diagrams for all 28 Field Manual guides so each guide has 6 steps and 6 matching panels.
- Technical accuracy fixes (knots, tourniquet placement, lean-to reflector fire, Dakota fire hole, sun and stars navigation) and clearer labels.
- Thin-ice thickness guidance now uses Canadian Red Cross figures (15 / 20 / 25 cm).

## 1.0.21 (build 26) - 2026-12-12

### Rifle and ammo presets

- Offline rifle and factory-ammo preset catalog: pick a rifle preset or a factory load (Hornady and Federal published data) to prefill the rifle profile; every field stays editable.
- Bullet diameter and default twist now come from a SAAMI caliber table for 26 calibers.

## 1.0.20 (build 25) - 2026-12-12

### Field Manual, waypoints and map

- Offline Woodsman / Survival Field Manual: 28 illustrated guides (first aid, shelter, fire, water, knots, navigation and signaling, regional hazards and foraging), filtered by bioregion and season, with search and a link into Plant ID.
- Waypoints: all 97 onX icon types in 9 categories, multiple photos per waypoint, and a choice of icon colour.
- Show a saved hike on the main map, with a pill to re-centre or remove it.
- Weather pill no longer covers the compass; dedicated wind pill restored.

## 1.0.19 (build 24) - 2026-12-12

### Setback zones by region

- Setback zones now come from per-state/province PMTiles packs built from Overture Maps 2026-11-18.0 (Nova Scotia first), with per-jurisdiction rules and a warning when the building data is out of date.

## 1.0.18 (build 23) - 2026-12-12

### Waypoint details fix

- The waypoint details sheet no longer fills the whole screen. It is capped at
  85% of the screen height below the status bar, with a drag handle and a close
  button, and its content scrolls down to Delete Pin. Tap the map above it to
  dismiss.

## 1.0.17 (build 22) - 2026-12-11

### Move waypoints

- Move Waypoint in a pin's details: drag the pin or tap the map to put it in a
  new spot, then Save or Cancel. Route points can be dragged too.

### Pick the spot for an ID waypoint

- Add waypoint from an identification result now returns to the map so you
  can pick where it goes (tap the map, tap a pin, or use My location) before
  saving. The identification photo is kept on the waypoint.

### Clean trip exit

- Finishing a hike from a trip (Save or Discard), stopping a followed route, or discarding mid-hike now clears everything: no leftover bottom route bar, top trip pill, or red/purple route lines.
- Show on map is now one clear pill: Trip preview, with Start and close. The route bar no longer stacks with it.

## 1.0.12 (build 17) - 2026-12-11

### Point-to-point ballistics, cleaner map, Atlix name

- Point-to-point ballistics: set any point on the map as the shooter (the
  new Shooter button, or Set shooter on the Target Solution / Pattern card)
  and long-press a target to calculate from there. Long-pressing still
  calculates from your current location by default. Move the target, swap
  shooter and target, or tap Use GPS to go back. Terrain elevation is
  sampled at both points for the shot angle and density altitude.
- Removed the on-screen + / - zoom buttons (pinch to zoom).
- Home-screen name is now Atlix; in-app text says Atlix Outdoors.

## 1.0.11 (build 15) - 2026-12-11

### Activity profiles, waypoint upgrades and hiking tools

- Activity Profiles: choose All, Hunting, or Hiking & Camping to tailor the
  toolbar and tools.
- Waypoint Photos & Editor: photo, icon and description up front, and
  waypoint photos are never lost.
- Waypoint Sharing: share a pin as a markcwatson.dev/atlix/pin link and
  import shared waypoints in the app.
- Trip & Field Journal: a per-hike field journal timeline of waypoints and AI
  IDs, plus Trips with grouped hikes, places and packing checklists.
- Backcountry Essentials: sun, moon and overnight weather on waypoints, a
  Back to Truck / Camp HUD, and shareable trip plans.
- Hiker AI & Measure: drop a pin from plant and animal IDs, poison plant
  cautions, and a Measure Distance tool with elevation.
- GPX Routes: import, view, export and download offline maps along GPX
  routes, with an elevation profile, and export saved hikes as GPX.

## 1.0.11 (build 14) - 2026-12-10

### Saved identification photos no longer disappear

- Saved plant, animal, footprint and scat photos could stop showing after an
  app update, because records stored an absolute path that changes when iOS
  moves the app container. Photos are now kept in the app's own
  `identification_photos` folder and records store only the file name.
- Existing saved identifications are migrated automatically on first launch
  (photos are found by file name and moved into the new folder).
- Deleting an identification (or Delete All) deletes its stored photo copy;
  stray photos nobody references are cleaned up at startup.
- If a photo is truly gone, the detail screen shows a "Photo no longer
  available" placeholder instead of a blank image.

## 1.0.11 (build 13) - 2026-12-10

### Toolbar reorg and Android support

- One AI button replaces the Plant and Animal buttons: New Identification
  (Plant, Animal photo, Footprint, Scat) and Saved Identifications. The
  History button is gone; Saved Hikes live in Hike, weather profiles in Wind,
  and Offline Maps is a new button on the right-hand tools.
- Saved lists (identifications, hikes, weather profiles) are free for
  everyone. New Identification and Start New Hike are Pro and show the paywall
  to free users.
- Android/Google Play groundwork (signing, permissions flow, Play billing
  offers, offline download hardening). iOS behaviour and paywall text are
  unchanged.

## 1.0.11 (build 12) - 2026-12-10

### Shotgun ballistics fixes (parity check with markcwatson.dev)

- Pellet trajectory: the RK4 position update now uses the start-of-step
  velocity. Time of flight and drop were slightly off before (40 yd #6 lead
  at 1330 fps: 0.1304 s -> 0.1289 s, velocity 709 -> 712 fps). The rifle
  solver already did this correctly.
- New shotgun profiles and the built-in 12 ga #6 default target Duck instead
  of Coyote (which gave a 0 yd range for birdshot). Buckshot defaults to
  Deer (built-in 00 Buck: 22.7 yd). Choosing a shot size on a new profile
  updates the target until you pick one yourself.
- Effective range is 0 when the load can't be effective on the chosen game
  (per-pellet energy too low, or too few pellets to deliver the vital
  energy), instead of falling back to the energy-limited range. The map
  shows "Not effective on <game>" instead of a circle.

## 1.0.11 (build 11) - 2026-12-10

- ML runtime moved from `tflite_flutter` 0.11 (TensorFlowLiteC 2.12) to
  `flutter_litert` 4.3.0 (TensorFlow Lite 2.21). Android `minSdk` is now 24.
  No model files changed.

## 1.0.11 (build 10) - 2026-12-10

### New species model with location prior

- Track ID now uses the Atlix v2 model (MobileNetV4-Conv-Medium, 288 px,
  BioCLIP 2 teacher) instead of the two AnimalClue YOLO detectors. One model
  covers footprints (100 species), scat (73) and a new **Animal photo**
  option (2,273 species).
- The map location re-ranks results with a 2-degree location prior; with no
  location the plain model is used. Test top-1 with / without the prior:
  animal 76.4 / 64.5%, track 46.1 / 40.4%, scat 54.5 / 48.0%.
- Results show the top 5 species for the whole photo (no boxes). Saved YOLO
  results still open with their boxes. Retake keeps the location.
- The TFLite file is re-serialised with inline weights so the iOS runtime
  (TensorFlowLiteC 2.12) can load it; checked on a simulator against the PC
  on 12 test photos. See `docs/track-id.md` and `docs/ml-training.md`.

## 1.0.11 (build 9) - 2026-12-07

### Canada land overlay and Mapbox cleanup

- Canadian land packs in `atlix-land-data/ca/`: CPCAD protected areas for
  every province and territory, plus Crown land for NS, NB, ON and BC and
  Wildlife Habitat Protection Act lands for SK. BC and ON are split west to
  east into three packs each. `LAND_PACKS_BASE_URL` now points at the repo
  root instead of `us/`.
- Nova Scotia loads from packs like everywhere else. The old Mapbox land
  tileset pipeline is gone: `tools/build_land_tileset.py`,
  `AppConfig.landTilesetId` and `LAND_TILESET_ID`. Mapbox is still used for
  the SDK, satellite style, terrain DEM and the setback tileset.
- `NOTICE` and `atlix-land-data/ca/NOTICE` carry the open-licence credits.

### Add Waypoint sheet and directions

- Tapping the map opens an onX-style Add Waypoint sheet: name, Recently Used
  types, a searchable grid of 52 types, and typed orange teardrop pins with
  name labels. Pins have an Edit Waypoint option, and existing pins are
  migrated (originals backed up under `pins_pre_waypoint_types`).
- The sheet shows distance and bearing to the point and a Directions button
  that offers Apple Maps or Google Maps, with "Remember my choice" and a
  browser fallback when the Google app isn't installed. Saved waypoints use
  the same chooser. The toolbar pick mode was removed.
- Icons are from game-icons.net (CC BY 3.0), Phosphor and Tabler (MIT),
  credited in `NOTICE` and in the app. `tools/waypoint_icons/` regenerates them.

### Docs

- New `docs/waypoints.md`, `CHANGELOG.md`, and a rewritten
  `docs/land-overlay.md`. Updated plant ID, rifle, shotgun, monetisation,
  deployment, hike tracking, terrain and setback docs for today's work.

## 1.0.11 (builds 4 to 8) - 2026-12-07

### Land overlay (build 8, `5dccf7b`)

- Public land for all 50 US states and DC from USGS PAD-US 4.1 (Fee layer,
  public domain). Built into one PMTiles file per state by
  `tools/build_land_tiles.py` and hosted for free in the public GitHub repo
  `markCwatson/atlix-land-data`. Nothing new is uploaded to Mapbox.
- No picker and no download UI. Turning the overlay on fetches the state
  under the map centre (or GPS), and panning fetches neighbouring states.
  Failed downloads are retried quietly after 2 minutes.
- Pro users get a background prefetch for their GPS position and the map
  centre on launch, on resume and after moving about 25 km. Packs over 15 MB
  wait for Wi-Fi unless the overlay is on in that area.
- Saving an offline map region also fetches the land packs for that area.
- Packs are kept on the phone. About once a week, when online, the app
  re-downloads any pack whose sha256 in `index.json` changed.
- If the overlay is on, the phone is offline and the area was never fetched,
  a single snackbar per session says land boundaries will appear next time
  the phone is online.
- Mapbox can't read PMTiles, so `lib/services/pmtiles_reader.dart` reads the
  packs and `lib/services/land_pack_service.dart` serves them on a
  127.0.0.1 tile server. `NSAllowsLocalNetworking` was added to
  `Info.plist` for this.
- New `.env` key `LAND_PACKS_BASE_URL` points at the pack host.
- New US colour categories: BLM, national forest, NPS, state land, state
  parks, other federal and county/city.

### Plant ID (builds 5 to 7, `2c54279`, `48314ef`, `2657db7`)

- Preprocessing now matches training: EXIF orientation, box-average resize
  of the short side to 256, then a 224x224 centre crop. It runs in a
  background isolate.
- Reranked scores are clamped to 0..1.
- New wildlife forage list (`assets/models/plant_forage.json`, 106
  species), each entry checked against USDA FEIS, USDA PLANTS, USFS Silvics
  or a state wildlife agency guide, with the source title and URL.
- Species regions are now derived from iNaturalist research-grade
  observation counts per state and province.
- GPS to state/province uses simplified Natural Earth boundaries
  (`assets/models/region_polygons.bin`, built by
  `tools/build_region_polygons.py`) instead of overlapping bounding boxes.
- Plant part weighting is now 1.2 for a matching part and 0.8 otherwise.
  Flower and bark parts come from `tools/plant_parts_taxonomy.json`.
- Results below 0.4 show a low-confidence warning and a "Not sure? Pick the
  best match" row with the top three candidates.

### Ballistics and device support (`0a73cee`)

- Fixed the density altitude calculation.
- Spin drift (Miller stability plus Litz drift) is added to windage, with
  default twist rates by calibre.
- The last RK4 step is interpolated to the exact target distance.
- The free tier uses a standard atmosphere at the shooter's elevation
  instead of sea level.
- Shotgun pellets now use an RK4 point-mass solver with the sphere drag
  table (TableGS x 0.83) instead of an exponential decay. Game target
  thresholds were updated, and TSS density is 18.00 g/cm3.
- The iOS app is iPhone only (no iPad).

### Subscriptions (`db2f910`, `bf3a3bd`, `0dbcf54`)

- Real StoreKit purchase flow restored (App Store rejection fix), with the
  Guideline 3.1.2 disclosures, EULA and privacy policy links, and a retry
  when the store is unavailable.
- Monthly plan `atlix_pro_monthly` at $2.99/month and a new yearly plan
  `atlix_pro_yearly` at $19.99/year (shown as "Save 44%" and selected by
  default). Both have a 1-week free trial.
- Also in the rejection fix: a privacy manifest, non-personalised ads,
  location error handling and an iOS 15.0 deployment target.

### Offline maps and hike tracking (`bf3a3bd`, build 4 `0a2d240`)

- Offline regions download zoom 10 to 16, the style pack and terrain DEM
  tiles. Regions are capped at a 0.20 degree span to stay under Mapbox's
  tile limit. Weather and elevation fail gracefully offline.
- Hike recording keeps tracking in the background on iOS, and an
  in-progress hike is saved so it can be recovered.
