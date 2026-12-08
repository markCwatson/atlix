class AppConfig {
  /// Loaded at compile time via --dart-define-from-file=.env
  static const String mapboxPublicToken = String.fromEnvironment(
    'MAPBOX_PUBLIC_TOKEN',
  );

  /// Mapbox tileset ID for the public/Crown land overlay.
  /// Set via --dart-define or .env after uploading the tileset to Mapbox Studio.
  /// Example: "yourusername.land_overlay"
  static const String landTilesetId = String.fromEnvironment(
    'LAND_TILESET_ID',
    defaultValue: '',
  );

  /// Mapbox tileset ID for the hunting setback (no-hunt zone) overlay.
  /// Built from buffered building footprints. Set via --dart-define or .env.
  /// Example: "yourusername.ns_setback_overlay"
  static const String setbackTilesetId = String.fromEnvironment(
    'SETBACK_TILESET_ID',
    defaultValue: '',
  );

  /// Base URL of the free static host holding the per-region public land
  /// packs (`index.json` + `us-XX.pmtiles`) built by
  /// `tools/build_land_tiles.py`, e.g. a public Cloudflare R2 bucket or a
  /// GitHub Release download URL. Set via --dart-define or .env.
  static const String landPacksBaseUrl = String.fromEnvironment(
    'LAND_PACKS_BASE_URL',
    defaultValue: '',
  );
}
