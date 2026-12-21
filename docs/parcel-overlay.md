# Offline Private Property Parcel Overlay

Atlix Outdoors renders private property parcel boundaries completely offline using regional **PMTiles v3** vector tile packs hosted on GitHub Releases (`markCwatson/atlix-land-data`, tag `parcels-v1`).

## Architecture

1. **Build pipeline (`tools/build_parcel_tiles.py`):**
   - Downloads verified open-data parcel datasets.
   - Normalizes attributes to a compact schema inside the `parcels` vector tile layer:
     - `pid` — Parcel ID (e.g. Vermont `SPAN`, New Brunswick `PID`)
     - `acres` — Approximate parcel acreage
     - `owner` — Landowner name (US open-data states only; omitted in Canada per PIPEDA / provincial land-registry rules)
     - `owner_type` — Property class / title status when available
     - `address` — Street / E911 address when available
     - `county` — County or municipality name
     - `region` — Jurisdiction code (`us-vt`, `ca-nb`, ...)
   - Splits large jurisdictions into regional bounding-box chunks so mobile downloads stay small.
   - Compiles each chunk with `tippecanoe` into PMTiles v3 (`z12–z14`, which Mapbox overzooms cleanly to `z22` with crisp vector lines).
   - Writes `parcels-index.json` with each chunk's `id`, `region`, `name`, `file`, `url`, `size`, `sha256`, `bounds` (`[west, south, east, north]`), `parcels`, `has_owner`, `source`, and `license`.

2. **On-device storage & tile server (`lib/services/parcel_pack_service.dart`):**
   - Fetches and caches `parcels-index.json` from `AppConfig.parcelIndexUrl` (overrideable via `PARCEL_INDEX_URL` in `.env` / `--dart-define`).
   - Resolves which chunks intersect the current map viewport, GPS position, or saved offline region bounding box (`OfflineRegionService.downloadRegion`).
   - Registers installed `.pmtiles` packs on `LandPackService.instance.externalArchives` with the `parcel-` prefix so they are served from the shared `127.0.0.1` loopback HTTP server — 100% offline in the field.
   - Performs weekly `sha256` refresh checks and defers large background downloads (> 15 MB) until Wi-Fi.

3. **Map rendering & offline tap sheet (`lib/screens/map/_parcel_overlay.dart`):**
   - Toggleable **Property Lines** button in the left map toolbar.
   - Draws a crisp red `LineLayer` (`#EF4444`, `minZoom: 12`) over a nearly transparent `FillLayer` (`fillOpacity: 0.01`).
   - Tapping inside a parcel runs Mapbox's local `queryRenderedFeatures` against the on-device vector tiles and displays `ParcelInfoSheet` (Owner when available, Parcel ID, Acreage, Address, Type, County/Town, Source/License, plus a quick **Drop Waypoint Here** action) with zero network requests.

## Adding More States or Provinces

Add a new builder function in `tools/build_parcel_tiles.py` and register it in `BUILDERS`. Only include datasets whose license explicitly permits redistribution in a consumer mobile app (e.g., US state public-domain open data, Canadian Open Government Licences such as OGL-NB or OGL-BC).
