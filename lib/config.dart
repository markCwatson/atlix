class AppConfig {
  /// Loaded at compile time via --dart-define-from-file=.env
  static const String mapboxPublicToken = String.fromEnvironment(
    'MAPBOX_PUBLIC_TOKEN',
  );

  /// Mapbox tileset ID for the hunting setback (no-hunt zone) overlay.
  /// Built from buffered building footprints. Set via --dart-define or .env.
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
}
