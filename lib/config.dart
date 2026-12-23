class AppConfig {
  /// Loaded at compile time via --dart-define-from-file=.env
  static const String mapboxPublicToken = String.fromEnvironment(
    'MAPBOX_PUBLIC_TOKEN',
  );

  /// Legacy Mapbox tileset ID for the hunting setback (no-hunt zone) overlay
  /// (Nova Scotia only, 2019 Microsoft footprints, `zone_type` property).
  /// Only used as a fallback where no setback PMTiles pack is installed yet.
  /// Example: "yourusername.ns_setback_overlay"
  static const String setbackTilesetId = String.fromEnvironment(
    'SETBACK_TILESET_ID',
    defaultValue: '',
  );

  /// Base URL of the static host holding the public land packs built by
  /// `tools/build_land_tiles.py`: the root of the atlix-land-data repo, whose
  /// `index.json` lists every pack as `us/us-XX.pmtiles` or
  /// `ca/ca-XX.pmtiles`. Set via --dart-define or .env.
  static const String landPacksBaseUrl = String.fromEnvironment(
    'LAND_PACKS_BASE_URL',
    defaultValue: '',
  );

  /// URL of `setback-manifest.json`, which lists the per-state/province
  /// setback PMTiles packs (`ca-ns.pmtiles`, `us-me.pmtiles`, ...) and the
  /// building-data vintage. Built monthly from Overture Maps and published
  /// on the atlix-land-data GitHub Releases under the rolling
  /// `setbacks-latest` tag. Set to an empty string to disable packs.
  static const String setbackManifestUrl = String.fromEnvironment(
    'SETBACK_MANIFEST_URL',
    defaultValue:
        'https://github.com/markCwatson/atlix-land-data/releases/download/setbacks-latest/setback-manifest.json',
  );

  /// URL of `parcels-index.json`, which lists downloadable private-property
  /// parcel boundary PMTiles chunks (`us-vt-north.pmtiles`, `ca-nb-nw.pmtiles`,
  /// ...) with bounding boxes, sha256 hashes, and attribution metadata.
  /// Published on the atlix-land-data GitHub Releases under `parcels-v1`.
  /// Set to an empty string to disable parcel packs.
  static const String parcelIndexUrl = String.fromEnvironment(
    'PARCEL_INDEX_URL',
    defaultValue:
        'https://github.com/markCwatson/atlix-land-data/releases/download/parcels-v1/parcels-index.json',
  );

  /// URL of `hunting-units-index.json`, which lists downloadable wildlife
  /// management unit / hunting zone PMTiles packs (`ca-on.pmtiles`,
  /// `ca-ab.pmtiles`, ...) with bounding boxes, sha256 hashes, and attribution
  /// metadata. Published on the atlix-land-data GitHub Releases under
  /// `hunting-units-v1`. Set to an empty string to disable hunting unit packs.
  static const String huntingUnitIndexUrl = String.fromEnvironment(
    'HUNTING_UNIT_INDEX_URL',
    defaultValue:
        'https://github.com/markCwatson/atlix-land-data/releases/download/hunting-units-v1/hunting-units-index.json',
  );

  /// URL of `trails-index.json`, which lists downloadable trail and woods-track
  /// PMTiles packs (`ca-ns.pmtiles`, `us-vt.pmtiles`, ...) and companion
  /// offline named-trail search files. Published on the atlix-land-data GitHub
  /// Releases under `trails-v1`. Set to an empty string to disable trail packs.
  static const String trailIndexUrl = String.fromEnvironment(
    'TRAIL_INDEX_URL',
    defaultValue:
        'https://github.com/markCwatson/atlix-land-data/releases/download/trails-v1/trails-index.json',
  );
}
