# Hunting Spots

A **Hunting Spot** (`HuntingSpot`, stored in Hive box `hunting_spots_v1`) is a first-class container for everything around a hunting stand or blind, following the same persistence, backup, and `.atlix` sharing architecture as Hikes and Camping Trips.

## Data Model (`lib/models/hunting_spot.dart`)

Each `HuntingSpot` references:
- **`standPoiId`** (required): the hunt-from `Poi` (`tree_stand`, `stand`, `blind`, `prepped_tree`, or `coyote_stand`). Good wind directions remain on `Poi.goodWinds` for backward compatibility with existing wind cones, Best Stands Now, and backups.
- **`parkingPoiId`** (optional): a parking `Poi`.
- **`walkInRouteId`** (optional): a walk-in `GpxRoute`.
- **`linkedPoiIds`**: deduplicated list of associated `Poi` ids (tracks, scrapes, trail cams, food plots, etc.).
- **`measurements`**: list of `SpotMeasurement` (2+ map points, total meters, optional bearing).
- **`ballisticSolutions`**: list of `SpotBallisticSolution` (range, angle, elevation & wind corrections, rifle name, optional shooter/target map coordinates).
- **`visibility`** (`HuntingSpotVisibility`): per-spot map layer toggles (`showScentCone`, `showGoodWindTicks`, `showWalkInRoute`, `showParking`, `showLinkedPois`, `showMeasurements`, `showBallistics`).

## Automatic Migration

`HuntingSpotService.migrateExistingStands(pois, routes)` runs idempotently when waypoints load:
- Every existing stand/blind `Poi` without a `HuntingSpot` automatically gets one with deterministic id `spot_<standPoiId>`.
- Any existing walk-in `GpxRoute` with `targetPoiId == standPoi.id` is automatically attached as `walkInRouteId`.
- Deleting a stand `Poi` deletes its `HuntingSpot`; deleting a parking or linked `Poi` (or a walk-in route) prunes the reference cleanly.
- Migration reads waypoints and routes directly from storage. Automatically choosing among several routes prefers a walk-in route, then the newest one; the other routes remain saved. A route the user explicitly removed stays removed.
- Automatic synchronization never deletes an orphaned spot. `HuntingSpotService.loadVisible` hides spots whose stand is missing, and they reappear if the stand is restored. Changing a stand to another waypoint type also keeps its spot data.

## Backups & `.atlix` Sharing

- **Full backups**: registered as keyed domain `hunting_spots` (`hunting_spots_v1`) in `BackupDomains.keyed` and validated in `backup_validation.dart`.
- **Friend sharing (`.atlix`)**: registered in `ShareDomains`. Selecting a `hunting_spots` record automatically bundles its stand `Poi` (with `goodWinds`, photos, and folder), parking `Poi`, walk-in `GpxRoute`, all linked `Poi`s, and all embedded measurements and ballistics solutions. Local-only `visibility` flags and weapon `profileId` references are stripped on share; IDs are remapped cleanly on import without overwriting the recipient's data.

## Import Merging

There is one hunting spot per stand. When an imported or merged spot refers to a stand that already has a spot, its linked waypoints, measurements and ballistics are combined with the existing spot. The existing spot keeps its id, visibility and previously chosen single values. Sharing a spot includes only that spot's own assets and the metadata of their folders.

## On-Map Good Wind Selector & Stand Editor Controls (Part B)

- **On-Map Good Wind Selector (`MapGoodWindOverlay`, `_spot_wind_pick.dart`)**:
  - Selecting good wind directions now happens directly on the live map around the stand pin instead of inside the waypoint editor, so every compass direction is visible in context over the real terrain.
  - The translucent 8-sector ring (`N`, `NE`, `E`, `SE`, `S`, `SW`, `W`, `NW`) locks to the stand's projected screen coordinate and rotates with `-mapBearingDeg` so North always aligns with true map North.
  - Selected sectors highlight translucent green with inward wind chevrons (showing wind blowing FROM that sector toward the stand); an amber rim marker shows the current wind direction when known.
- **Stand Editor Hunting Spot Section (`waypoint_editor_sheet.dart`)**:
  - For all stand/blind waypoint types, the inline `GoodWindPicker` is replaced by a **Hunting Spot** section with summaries and action buttons for **Good Winds (Set/Edit on map)**, **Walk-in Route (Set/Change)**, and **Parking Spot (Set/Change)**.
  - Setting a parking spot lets the hunter either tap the map to drop a new `parking` waypoint and link it, choose an existing waypoint, or clear the link.
  - Saving a planned walk-in route automatically attaches it to `HuntingSpot.walkInRouteId`.

## Linked POIs, Saved Measurements & Ballistics (Part C)

- **Linking Waypoints (`hunting_spot_pickers.dart`, `_poi.dart`, `_stand_wind.dart`)**:
  - Any non-stand waypoint's detail sheet offers **Link to Hunting Spot** (or displays the names of spots it is linked to), opening a multi-select sheet of hunting spots.
  - Any stand's detail card offers **Linked POIs** to check/uncheck tracks, scrapes, trail cams, food plots, or other POIs associated with that spot.
- **Saving Distance Measurements (`MeasurePanel`, `_hiker_tools.dart`)**:
  - Once 2+ points are measured, `MeasurePanel` shows a bookmark button (**Save to Hunting Spot**) that picks a spot, prompts for an optional label, and appends a `SpotMeasurement` (points, elevations, total meters, bearing).
- **Saving Ballistics Calculations (`BallisticCalculatorScreen`, `SolutionCard`, `_stand_wind.dart`)**:
  - Both the standalone **Ballistic Calculator** (`Save to Hunting Spot`) and the map **Solution Card** (`Save to Spot`, also capturing shooter/target map coordinates) save a `SpotBallisticSolution` to the chosen `HuntingSpot`.

## Stands Page → Hunting Spot Map Card (Part D)

- Selecting a stand on **Tools → Stands (Best Stands Now)** closes the tools menu and opens **`HuntingSpotMapCard`** (`lib/widgets/stands/hunting_spot_map_card.dart`, `lib/screens/map/_hunting_spot_map.dart`).
- **Camera focus**: fits the map camera to the bounding box of all visible spot assets (stand, parking, walk-in route, linked POIs, saved measurements, and ballistics shot lines).
- **Conditions summary**: shows current wind speed/direction, wind suitability status badge, downwind scent drift direction, today's Deer or Coyote hunt forecast score, and local sunrise/sunset times.
- **Layer controls**: one-tap **Show All / Hide All** chip plus individual persisted toggles for **Cone**, **Ticks**, **Walk-in**, **Parking**, **POIs**, **Measures**, and **Shots**, rendered live on the map via Mapbox GeoJSON layers.
- **Expandable Assets drawer**: lists walk-in route, parking spot, linked waypoints (with Manage), saved measurements, and saved ballistics solutions, plus quick buttons for **Edit Winds**, **Refocus**, and **Export Hunting Spot (`.atlix`)**.
