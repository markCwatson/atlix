# Land Overlay

The land overlay shows public and Crown land in the US and Canada, colour-coded
by managing agency. Free users see a lock on the toggle; Pro users can turn it on.

Data sources, licences and the pack build steps are in the "Land Overlay"
section of [tools/README.md](../tools/README.md). This page covers how the app
uses the packs.

## Where the data comes from

- **US:** USGS PAD-US 4.1, one pack per state plus DC.
- **Canada:** CPCAD protected areas for every province and territory, plus
  provincial Crown land for NS, NB, ON and BC, Wildlife Habitat Protection
  Act lands for SK, Manitoba provincial forests and Crown wildlife areas (partial
  coverage), and Quebec public land use plan zones (planning zones, not
  ownership, drawn pale yellow). BC, ON and QC are big, so each is split west to
  east into three packs.
- Built by `tools/build_land_tiles.py` into PMTiles files and hosted in the
  public GitHub repo [markCwatson/atlix-land-data](https://github.com/markCwatson/atlix-land-data)
  (`us/`, `ca/`, and an `index.json` listing each pack's size, sha256, bounds
  and, for split provinces, the area it covers).
- The app finds the repo through `LAND_PACKS_BASE_URL` in `.env`, set to the
  raw.githubusercontent.com URL of that repo's `main` branch.

## How the app uses it

1. Mapbox can't read PMTiles, so `lib/services/pmtiles_reader.dart` reads the
   downloaded packs and `lib/services/land_pack_service.dart` serves them to
   the map from a small tile server on `127.0.0.1`. iOS needs
   `NSAllowsLocalNetworking` in `Info.plist` for that.
2. When the overlay is switched on, the app works out which state or province
   is under the map centre (GPS if the map isn't ready) and downloads that
   pack. As the user pans into a neighbouring state or province, it downloads
   that one too. There is no picker, progress bar or message about it.
3. Pro users also get a background prefetch for their GPS position and the map
   centre on launch, on resume and after moving about 25 km, so the data is
   there before they lose signal.
4. Packs larger than 15 MB (Alaska, for example) only download in the
   background on Wi-Fi. If the user turns the overlay on in that area, it
   downloads on any connection.
5. Saving an offline map region also fetches the land packs for that area.
6. Packs stay on the phone. About once a week, when online, the app compares
   each installed pack's sha256 with `index.json` and re-downloads any that
   changed.
7. A failed download is retried quietly after 2 minutes.
8. If the overlay is on, the phone is offline and the area was never fetched,
   one snackbar per session says land boundaries will appear next time the
   phone is online. That is the only time the app mentions any of this.

## Colours

Categories come from the `manager` property: federal parks (brown), provincial
and state parks (dark green), Crown land and BLM (yellow), wildlife management
(olive), conservation (teal), military (red), national forest (green), state
land (blue), other federal (orange) and county/city (purple). The filter sheet
shows or hides each category. The colours live in `lib/screens/map/_land_overlay.dart`.

## Mapbox

Land data no longer uses Mapbox. The old Nova Scotia tileset, its
`tools/build_land_tileset.py` script, `AppConfig.landTilesetId` and the
`LAND_TILESET_ID` setting have been removed, and Nova Scotia now loads from
packs like everywhere else. The old tileset can be deleted in Mapbox Studio.
Mapbox is still used for the SDK, the satellite style, terrain DEM tiles and
the setback tileset.

## Files

| File | Purpose |
|------|---------|
| `lib/services/land_pack_service.dart` | Downloads, storage, weekly check, retry, tile server |
| `lib/services/pmtiles_reader.dart` | Reads PMTiles v3 archives |
| `lib/services/region_lookup.dart` | GPS or map centre to state or province code |
| `lib/screens/map/_land_overlay.dart` | Layers, colours, filter sheet, toggle, snackbar |
| `lib/services/offline_region_service.dart` | Fetches packs when an offline region is saved |
| `tools/build_land_tiles.py` | Builds the packs |

## Live Provincial Gap Overlays & Historical Imagery

- **Live Canadian gap overlays (`lib/services/live_land_layers.dart`)**: While Land Overlay is on, Atlix automatically activates live government ArcGIS raster layers for provinces where the offline PMTiles packs have coverage gaps — Alberta (Green Area, Grazing Leases, Military), Saskatchewan (Agricultural Crown Land & Wildlife Land), Quebec (MRNF Public Land & Wildlife Territories), PEI (Wildlife Management Areas), Nova Scotia (NovaRoc Wildlife/Parks/Sanctuaries), and Canada-wide NRCan CLSS Canada Lands / First Nation reserves. Provinces already covered offline (NS/NB/ON/BC Crown land) are not duplicated. Northwest Territories also draws GNWT Federally Managed Lands (`PlanningCadastre_LCC/MapServer` layer 18), which covers federal department lands beyond the CLSS Aboriginal Lands layer. Newfoundland and Labrador draws live Crown Titles (`lib/services/nl_crown_titles_service.dart`, `LandUseDetails/MapServer/3`) as GeoJSON fill and outline at zoom 12 and up, because that layer's `/export` raster is blank; viewport queries are bbox-snapped, paged (2,000 per page, up to 3 pages), cached for 30 minutes, and time out after 20 seconds. Tapping a drawn title reports the Crown title type and number. Grants are drawn separately in orange and labelled "Granted, now private"; leases, licences and other titles are drawn in green as Crown land. Attribution: *Crown Titles: Government of Newfoundland and Labrador*.
- **Historical Imagery (`lib/services/wayback_imagery_service.dart`, Pro)**: Select **Historical Imagery** in the Layers sheet to browse Esri World Imagery Wayback archived satellite imagery back to 2014 via a floating dark-mode date slider. The release catalog (`waybackconfig.json`) is cached locally in Hive for 7 days and fails gracefully when offline. Attribution: *Esri, Maxar, Earthstar Geographics (World Imagery Wayback)*.
