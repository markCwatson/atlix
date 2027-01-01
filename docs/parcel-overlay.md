# Offline Private Property Parcel Overlay

Atlix Outdoors renders private property parcel boundaries completely offline using regional **PMTiles v3** vector tile packs hosted on GitHub Releases (`markCwatson/atlix-land-data`, tag `parcels-v1`).

## Published Jurisdictions (`parcels-v1`)

| Region | Jurisdiction | Chunks | Parcels | Size (MB) | Owner Names | Source & License |
| --- | --- | ---: | ---: | ---: | --- | --- |
| `ca-bc` | British Columbia | 6 | 2,505,208 | 229.75 | No (`owner_type` only) | ParcelMap BC / GeoBC — Open Government Licence - British Columbia |
| `ca-nb` | New Brunswick | 4 | 605,467 | 94.67 | No | GeoNB / Service New Brunswick — Open Government Licence - New Brunswick |
| `us-ar` | Arkansas | 4 | 2,149,448 | 364.05 | Yes | Arkansas GIS Office (Statewide CAMP Parcels) — Arkansas Open Data (Public Domain) |
| `us-co` | Colorado (Open Counties) | 5 | 2,609,548 | 347.12 | Yes | Colorado Governor's Office of Information Technology (Public Parcels, 45 of 64 open counties incl. Kit Carson) — Colorado Public Data (State of Colorado, provided as-is) |
| `us-ct` | Connecticut | 3 | 1,320,660 | 215.00 | Yes | CT GIS Office / OPM (Statewide CAMA & Parcel Layer) — Connecticut Open Data (Public Domain) |
| `us-dc` | District of Columbia | 1 | 137,396 | 12.96 | Yes | Open Data DC / OCTO (Common Ownership Lots) — Open Data DC (CC0 / Public Domain) |
| `us-de` | Delaware | 2 | 455,811 | 41.30 | No | Delaware FirstMap (State Parcels 2.0) — Delaware Open Data (Public Domain) |
| `us-fl` | Florida | 13 | 9,830,051 | 1207.00 | Yes | Florida Department of Revenue / Florida GIO (Statewide Cadastral 2026) — Florida Public Records (Public Data) |
| `us-hi` | Hawaii | 2 | 384,035 | 34.69 | No | Hawaii State Office of Planning & Sustainable Development (DBEDT) — Hawaii Open Data (Public Domain) |
| `us-ia` | Iowa | 4 | 2,450,462 | 338.62 | Yes | Iowa Geodata (Statewide Parcels) — Iowa Open Data (Public Domain) |
| `us-id` | Idaho | 3 | 1,166,865 | 138.83 | No | Idaho Dept. of Water Resources (Public Parcels) — Idaho Open Data (Public Domain) |
| `us-in` | Indiana | 6 | 3,698,897 | 397.62 | No | Indiana Geographic Information Office (IGIO Current Parcels) — Indiana Open Data (Public Domain) |
| `us-ma` | Massachusetts | 4 | 2,197,695 | 366.02 | Yes | MassGIS (Level 3 Property Tax Parcels) — Massachusetts Open Data (Public Domain) |
| `us-md` | Maryland | 4 | 2,293,824 | 280.74 | No | Maryland iMAP / MDP / SDAT (Parcel Boundaries, MDProperty View) — Maryland Open Data (Public Data) |
| `us-me` | Maine (Organized Towns) | 3 | 708,413 | 103.65 | No | Maine GeoLibrary (Organized Towns) — Maine Open Data (Public Domain) |
| `us-mn` | Minnesota (Open Counties) | 5 | 2,714,537 | 427.17 | Yes | Minnesota Geospatial Commons (Parcels Compiled from Opt-In Open Data Counties, 60 of 87 counties) — Minnesota Open Data (Public Domain) |
| `us-ms` | Mississippi | 4 | 2,006,049 | 356.17 | Yes | Mississippi Department of Environmental Quality (MDEQ Statewide Parcels August 2024) — Mississippi Public GIS Data (Public Records) |
| `us-mt` | Montana | 4 | 921,439 | 238.29 | Yes | Montana State Library (MSDI Cadastral) — Montana Open Data (Public Domain) |
| `us-nc` | North Carolina | 8 | 5,945,205 | 1035.04 | Yes | NC OneMap (Statewide Parcels) — North Carolina Open Data (Public Domain) |
| `us-nd` | North Dakota | 3 | 739,978 | 111.01 | No (`owner_type` only) | North Dakota GIS Hub — North Dakota Open Data (Public Domain) |
| `us-ne` | Nebraska | 3 | 1,154,898 | 163.91 | No | NebraskaMap / OCIO (Statewide Parcels) — Nebraska Open Data (Public Domain) |
| `us-nh` | New Hampshire | 2 | 617,065 | 94.65 | No | NH GRANIT (UNH) Statewide Parcel Mosaic — New Hampshire Open Data (Public Domain) |
| `us-nj` | New Jersey | 6 | 3,481,240 | 310.72 | No | NJ Office of GIS (NJGIN) — New Jersey Open Data (Public Domain) |
| `us-ny` | New York | 8 | 3,827,530 | 551.12 | Yes | NYS GIS Program Office (Statewide Tax Parcels Public) — New York State Open Data (Public Domain) |
| `us-oh` | Ohio | 8 | 6,308,400 | 663.84 | No | Ohio Geographically Referenced Information Program (OGRIP Statewide Parcels) — Ohio Public Data (State of Ohio, provided as-is) |
| `us-tn` | Tennessee | 5 | 2,145,657 | 409.83 | Yes | TN STS GIS (Property Boundaries Public Use) — Tennessee Open Data (Public Domain) |
| `us-tx` | Texas | 16 | 13,614,848 | 1815.13 | Yes | Texas Geographic Information Office (TxGIO) StratMap Land Parcels (2024) — Public Data (TxGIO StratMap, CC0) |
| `us-ut` | Utah | 4 | 1,605,480 | 168.97 | No (`owner_type` only) | Utah Geospatial Resource Center (UGRC Open SGID) — Utah Open Data (CC0 / Public Domain) |
| `us-va` | Virginia | 6 | 4,178,658 | 441.22 | No | Virginia Geographic Information Network (VGIN 2026Q4) — Virginia Open Data (Public Domain) |
| `us-vt` | Vermont | 2 | 344,248 | 87.83 | Yes | Vermont Center for Geographic Information (VCGI) — Vermont Open Data (Public Domain) |
| `us-wa` | Washington | 6 | 3,321,713 | 381.91 | No | WA GeoServices / WaTech (Current Parcels 2026) — Washington Open Data (Public Domain) |
| `us-wi` | Wisconsin | 8 | 3,574,644 | 569.68 | Yes | Wisconsin State Cartographer's Office (V12 2026) — Wisconsin Open Data (Public Domain) |
| `us-wv` | West Virginia | 4 | 1,394,081 | 263.90 | Yes | WV GIS Technical Center (Tax Parcels 2026) — West Virginia Open Data (Public Domain) |
| **Total** | **33 jurisdictions** | **166** | **90,409,450** | **12262.38** | — | — |

## Architecture

1. **Build pipeline (`tools/build_parcel_tiles.py`):**
   - Downloads verified open-data parcel datasets (FileGDB, GeoPackage, or ArcGIS FeatureServer).
   - Streams features through `ogr2ogr` (or paginated ArcGIS REST FeatureServer queries) directly into chunked 2D WGS84 GeoJSONSeq (no giant intermediate files on disk) and normalizes attributes to a compact schema inside the `parcels` vector tile layer:
     - `pid` — Parcel ID (e.g. Vermont `SPAN`, BC/NB `PID`, Montana `PARCELID`, NJ `PAMS_PIN`, WV `GISPID`)
     - `acres` — Approximate parcel acreage
     - `owner` — Landowner name (US open-data states that publish it; omitted in Canada per PIPEDA / provincial land-registry rules)
     - `owner_type` — Property class / ownership type / title status when available
     - `address` — Street / E911 address when available
     - `county` — County, municipality, or regional district name
     - `region` — Jurisdiction code (`ca-bc`, `ca-nb`, `us-ar`, `us-ma`, `us-mt`, `us-wi`, `us-wv`, ...)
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
   - At zoom 16 and above, a SymbolLayer shows each parcel's pid on every offline parcel pack, hiding overlapping labels. Parcels without a pid have no label. Labels are removed and restored with the outlines when Property Lines is toggled and when the map style reloads.
   - Tapping inside a parcel runs Mapbox's local `queryRenderedFeatures` against the on-device vector tiles and displays `ParcelInfoSheet` (Owner when available, Parcel ID, Acreage, Address, Type, County/Town, Source/License, plus a quick **Drop Waypoint Here** action) with zero network requests.

## Adding More States or Provinces

Add a new builder function in `tools/build_parcel_tiles.py` (using `stream_ogr_to_pmtiles` or `stream_arcgis_rest_to_pmtiles`) and register it in `BUILDERS`. Only include datasets whose license explicitly permits redistribution in a consumer mobile app (e.g., US state public-domain open data, Canadian Open Government Licences such as OGL-NB or OGL-BC).

## Skipped Jurisdictions (Licence / Coverage Audit — Dec 2026)

Atlix only publishes parcel packs whose licence explicitly permits commercial redistribution in a paid consumer app (no purchased datasets, no unlicensed public-record scraping). All remaining missing US states (20) and Canadian provinces/territories (11) were audited and skipped for the following reasons:

### Missing US States (20 skipped)
- **AL, AZ, CA, GA, IL, KY, LA, MO, NV, NM, OK, OR, RI, SC, SD**: No free statewide open parcel layer; parcels are county-by-county (some fee-based or restricted).
- **AK**: Alaska DNR `AK_Parcels` aggregates 20 local boroughs/municipalities only (Unorganized Borough largely missing) and does not publish an explicit commercial-redistribution open licence.
- **KS**: Partial statewide coverage only and requires registration/account.
- **MI**: No statewide public parcel layer.
- **PA**: PASDA `PA_Parcels` is an incomplete county mosaic with no explicit commercial-redistribution open licence in its service metadata.
- **WY**: Statewide parcel service publishes no explicit licence text permitting commercial redistribution.

### Missing Canadian Provinces & Territories (11 skipped)
- **ON**: Ontario Parcel (Teranet / MNRF) is explicitly marked restricted ("This data is not and will not be made available... commercially licensed data with restricted usage").
- **AB**: AltaLIS / SPIN2 cadastral parcels require a paid commercial licence.
- **SK**: ISC Surface Cadastral is under a restricted/commercial licence.
- **MB**: No open commercial-redistribution statewide parcel layer (Teranet Manitoba / MLI restricted).
- **QC**: Cadastre du Québec licence for commercial app redistribution is unconfirmed / fee-based.
- **NS**: Now supported live via Service Nova Scotia NSPRD (`PLAN/PLAN_NSPRD_WM84/MapServer/0`, yellow outlines + PID labels + tap/long-press identify with Crown land check and Property Online lookup hint) and registered as `ca-ns` in `tools/build_parcel_tiles.py` (owner names remain private via Property Online).
- **PE**: Now supported live via Government of PEI (`property_parcels/MapServer/0`, yellow outlines + PID labels + GeoLinc Plus lookup hint) and registered as `ca-pe` in `tools/build_parcel_tiles.py`.
- **NL, YT, NT, NU**: No open territory-/province-wide private-property parcel boundary dataset under a commercial-redistribution licence.

## Canadian Coverage Matrix (Crown Land & Property Lines)

| Province / Territory | Crown / Public Land (Existing + Live Gaps) | Property Lines / Parcels (Existing + Live) |
| --- | --- | --- |
| **Nova Scotia (NS)** | Existing offline PMTiles (`ca-ns`: CPCAD + NS Crown Land) + Live NovaRoc Wildlife/Parks/Sanctuaries (`NovaRoc/MapServer`) | **NEW** Offline PMTiles (`ca-ns-west`, `ca-ns-central`, `ca-ns-east`) from Service Nova Scotia NSPRD, published on `parcels-v1`; live NSPRD raster + identify (`PLAN/PLAN_NSPRD_WM84/MapServer/0`, yellow outlines, PID labels, Crown/Private check, acreage, Property Online lookup hint) is used only where the offline pack is not installed. Tapping an offline NS parcel checks the installed offline NS land pack for Crown vs private status and shows the Property Online hint |
| **New Brunswick (NB)** | Existing offline PMTiles (`ca-nb`: CPCAD + GeoNB Crown Land) | Existing offline PMTiles (`ca-nb`: GeoNB SNB Parcels, 605k parcels) |
| **Prince Edward Island (PE)** | Existing offline PMTiles (`ca-pe`: CPCAD) + **NEW** Live PEI Wildlife Management Areas (`GeoLinc_Wildlife_Management_Area/MapServer`) | **NEW** Offline PMTiles (`ca-pe`) from Government of PEI property parcels, published on `parcels-v1`; live PEI raster + identify (`property_parcels/MapServer/0`, PID labels, GeoLinc Plus lookup hint) is used only where the offline pack is not installed |
| **Newfoundland & Labrador (NL)** | Existing offline PMTiles (`ca-nl`: CPCAD) + **NEW** Live NL Crown Titles (`LandUseDetails/MapServer/3`, GeoJSON fill/line at zoom 12+) with tap/long-press identify of title type and number | No public province-wide parcel MapServer found (checked NL GeoHub & `gov.nl.ca/landuseatlasmaps`); Crown Titles show Crown-issued title boundaries only |
| **Quebec (QC)** | Existing offline PMTiles (`ca-qc`: CPCAD + PATP zones) + **NEW** Live MRNF Public Land (`Forets/STF_WMS/MapServer` layers 44–52) & Wildlife Territories (`Territoire/TRQ_WMS/MapServer`) | No open public parcel MapServer accessible (checked `appli.foncier.gouv.qc.ca/.../DocumenTerre_CadstQC/MapServer` → HTTP 403 restricted; Cadastre du Québec requires commercial auth) |
| **Ontario (ON)** | Existing offline PMTiles (`ca-on`: CPCAD + Ontario LIO Crown Land) | No public parcel service exists (checked `ws.lioservices.lrc.gov.on.ca` & Ontario GeoHub — Ontario Parcel is exclusively sold by Teranet / MPAC) |
| **Manitoba (MB)** | Existing offline PMTiles (`ca-mb`: CPCAD + MB Provincial Forests & Wildlife Lands) | **NEW** Offline PMTiles (`ca-mb-south`, `ca-mb-north`) built from Manitoba assessment roll polygons (`ROLL_ENTRY/FeatureServer/0`), published on `atlix-land-data` release `parcels-v1` |
| **Saskatchewan (SK)** | Existing offline PMTiles (`ca-sk`: CPCAD + WHPA) + **NEW** Live SK Agricultural Crown Land (`CrownLand_AG/MapServer` layer 2) & SK Planning Wildlife Lands (`Planning/MapServer` layers 7, 14) | No open public parcel service exists (checked `gis.saskatchewan.ca` & ISC — Surface Cadastral is sold exclusively by ISC) |
| **Alberta (AB)** | Existing offline PMTiles (`ca-ab`: CPCAD) + **NEW** Live AB Green Area (`land_green_white_area_public/MapServer`), Grazing Leases (`recaccess_grazing/MapServer`), & Military (`recaccess_military/MapServer`) | **NEW**: Live Alberta Township System (ATS) legal land grid (`alberta_township_system/MapServer`); surveyed private ownership parcels are sold exclusively by AltaLIS / SPIN2 |
| **British Columbia (BC)** | Existing offline PMTiles (`ca-bc`: CPCAD + BC Crown Land) | Existing offline PMTiles (`ca-bc`: ParcelMap BC, 2.5M parcels) |
| **Yukon (YT)** | Existing offline PMTiles (`ca-yt`: CPCAD) + **NEW** Live NRCan CLSS Canada Lands (`CLSS_Administrative_Boundaries/MapServer`) | **NEW**: Live GeoYukon Surveyed Land & Subdivisions (`GeoYukon/GY_LandTenure/MapServer` layers 21, 22) |
| **Northwest Territories (NT)** | Existing offline PMTiles (`ca-nt`: CPCAD) + Live NRCan CLSS Canada Lands + **NEW** Live GNWT Federally Managed Lands (`PlanningCadastre_LCC/MapServer` layer 18) | No territorial private parcel service found; CLSS covers surveyed Canada Lands where available |
| **Nunavut (NU)** | Existing offline PMTiles (`ca-nu`: CPCAD) + **NEW** Live NRCan CLSS Canada Lands | Covered by NRCan CLSS Canada Lands; no separate territorial private parcel MapServer published |
