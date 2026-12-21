# Offline Private Property Parcel Overlay

Atlix Outdoors renders private property parcel boundaries completely offline using regional **PMTiles v3** vector tile packs hosted on GitHub Releases (`markCwatson/atlix-land-data`, tag `parcels-v1`).

## Published Jurisdictions (`parcels-v1`)

| Region | Jurisdiction | Chunks | Parcels | Size (MB) | Owner Names | Source & License |
| --- | --- | ---: | ---: | ---: | --- | --- |
| `ca-bc` | British Columbia | 6 | 2,505,208 | 229.75 | No (`owner_type` only) | ParcelMap BC / GeoBC — Open Government Licence - British Columbia |
| `ca-nb` | New Brunswick | 4 | 605,467 | 94.67 | No | GeoNB / Service New Brunswick — Open Government Licence - New Brunswick |
| `us-me` | Maine (Organized Towns) | 3 | 708,413 | 103.65 | No | Maine GeoLibrary — Maine Open Data (Public Domain) |
| `us-mt` | Montana | 4 | 921,439 | 238.29 | Yes | Montana State Library (MSDI Cadastral) — Montana Open Data (Public Domain) |
| `us-nd` | North Dakota | 3 | 739,978 | 111.01 | No (`owner_type` only) | North Dakota GIS Hub — North Dakota Open Data (Public Domain) |
| `us-nj` | New Jersey | 6 | 3,481,240 | 310.72 | No | NJ Office of GIS (NJGIN) — New Jersey Open Data (Public Domain) |
| `us-vt` | Vermont | 2 | 344,248 | 87.83 | Yes | Vermont Center for Geographic Information (VCGI) — Vermont Open Data (Public Domain) |
| `us-wi` | Wisconsin | 8 | 3,574,644 | 569.68 | Yes | Wisconsin State Cartographer's Office (V12 2026) — Wisconsin Open Data (Public Domain) |
| **Total** | **8 jurisdictions** | **36** | **12,880,637** | **1,745.59** | — | — |

## Architecture

1. **Build pipeline (`tools/build_parcel_tiles.py`):**
   - Downloads verified open-data parcel datasets (FileGDB, GeoPackage, or ArcGIS FeatureServer).
   - Streams features through `ogr2ogr` directly into chunked WGS84 GeoJSONSeq (no giant intermediate files on disk) and normalizes attributes to a compact schema inside the `parcels` vector tile layer:
     - `pid` — Parcel ID (e.g. Vermont `SPAN`, BC/NB `PID`, Montana `PARCELID`, NJ `PAMS_PIN`)
     - `acres` — Approximate parcel acreage
     - `owner` — Landowner name (US open-data states that publish it; omitted in Canada per PIPEDA / provincial land-registry rules)
     - `owner_type` — Property class / ownership type / title status when available
     - `address` — Street / E911 address when available
     - `county` — County, municipality, or regional district name
     - `region` — Jurisdiction code (`ca-bc`, `ca-nb`, `us-mt`, `us-wi`, ...)
   - Splits large jurisdictions into regional bounding-box chunks so mobile downloads stay reasonable.
   - Compiles each chunk with `tippecanoe` into PMTiles v3 (`z12–z14`, which Mapbox overzooms cleanly to `z22` with crisp vector lines).
   - Writes `parcels-index.json` (supporting `--merge-index` to preserve existing packs on `parcels-v1`) with each chunk's `id`, `region`, `name`, `file`, `url`, `size`, `sha256`, `bounds` (`[west, south, east, north]`), `parcels`, `has_owner`, `source`, and `license`.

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

Add a new builder function in `tools/build_parcel_tiles.py` (using `stream_ogr_to_pmtiles`) and register it in `BUILDERS`. Only include datasets whose license explicitly permits redistribution in a consumer mobile app (e.g., US state public-domain open data, Canadian Open Government Licences such as OGL-NB or OGL-BC).
