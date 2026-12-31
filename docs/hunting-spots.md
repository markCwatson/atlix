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

## Backups & `.atlix` Sharing

- **Full backups**: registered as keyed domain `hunting_spots` (`hunting_spots_v1`) in `BackupDomains.keyed` and validated in `backup_validation.dart`.
- **Friend sharing (`.atlix`)**: registered in `ShareDomains`. Selecting a `hunting_spots` record automatically bundles its stand `Poi` (with `goodWinds`, photos, and folder), parking `Poi`, walk-in `GpxRoute`, all linked `Poi`s, and all embedded measurements and ballistics solutions. Local-only `visibility` flags and weapon `profileId` references are stripped on share; IDs are remapped cleanly on import without overwriting the recipient's data.
