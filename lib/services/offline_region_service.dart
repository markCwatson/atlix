import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart'
    hide Size, ImageSource;

import '../config.dart';
import 'land_pack_service.dart';
import 'hunting_unit_pack_service.dart';
import 'trail_pack_service.dart';
import 'parcel_pack_service.dart';
import 'setback_pack_service.dart';
import 'contour_layer.dart';
import 'terrain_layers.dart';

/// Progress callback for offline tile region downloads.
typedef OfflineProgressCallback =
    void Function(
      int completedResources,
      int requiredResources,
      int completedBytes,
    );

/// A saved offline region record (persisted via Hive in the future, for now
/// just a runtime representation of what TileStore knows about).
class OfflineRegionInfo {
  final String id;
  final int completedResourceCount;
  final int requiredResourceCount;
  final int completedBytes;
  final bool isComplete;

  OfflineRegionInfo({
    required this.id,
    required this.completedResourceCount,
    required this.requiredResourceCount,
    required this.completedBytes,
    required this.isComplete,
  });

  /// Human-readable download size.
  String get sizeLabel {
    if (completedBytes < 1024) return '$completedBytes B';
    if (completedBytes < 1 << 20) return '${completedBytes >> 10} KB';
    return '${(completedBytes / (1 << 20)).toStringAsFixed(1)} MB';
  }

  double get progress => requiredResourceCount > 0
      ? completedResourceCount / requiredResourceCount
      : 0;
}

/// Service wrapping Mapbox TileStore and OfflineManager for downloading
/// map tiles (satellite/streets + land overlay) for offline use.
class OfflineRegionService {
  static const _stylePackTimeout = Duration(seconds: 90);

  TileStore? _tileStore;
  OfflineManager? _offlineManager;

  Future<void> _ensureInit() async {
    _tileStore ??= await TileStore.createDefault();
    _offlineManager ??= await OfflineManager.create();
  }

  /// Download an offline tile region for the given bounding box.
  ///
  /// [id] — unique region identifier (e.g. "ns-hunting-area-1").
  /// [bounds] — bounding box as [south, west, north, east].
  /// [minZoom] / [maxZoom] — zoom range to download.
  /// [onProgress] — called as tiles are fetched.
  /// [regionGeometry] — optional GeoJSON geometry to download instead of the
  /// [bounds] box (e.g. a corridor along a GPX route). [bounds] is still
  /// used for the land-overlay prefetch.
  ///
  /// Downloads the satellite-streets style tiles (plus the legacy setback
  /// tileset if configured); land overlay and setback packs for the area are
  /// fetched alongside.
  Future<TileRegion> downloadRegion({
    required String id,
    required List<double> bounds, // [south, west, north, east]
    int minZoom = 10,
    int maxZoom = 16,
    OfflineProgressCallback? onProgress,
    Map<String, Object?>? regionGeometry,
  }) async {
    await _ensureInit();

    // 1. Download Style Pack (style JSON, fonts, sprites) required for offline rendering
    try {
      await _offlineManager!
          .loadStylePack(
            MapboxStyles.SATELLITE_STREETS,
            StylePackLoadOptions(
              acceptExpired: true,
              glyphsRasterizationMode:
                  GlyphsRasterizationMode.IDEOGRAPHS_RASTERIZED_LOCALLY,
            ),
            null,
          )
          .timeout(_stylePackTimeout);
    } catch (e) {
      // Non-fatal: the tile region descriptors carry stylePackOptions too, so
      // the region load below still fetches the style. The timeout keeps a
      // stalled style-pack request from blocking the download indefinitely.
      debugPrint('[OfflineRegionService] Warning loading style pack: $e');
    }

    // Also fetch the land overlay data for this area, silently.
    unawaited(LandPackService.instance.prefetchBounds(bounds));
    // ...and the setback (no-hunt zone) packs.
    unawaited(SetbackPackService.instance.prefetchBounds(bounds));
    // ...and any private-property parcel packs covering the area.
    unawaited(ParcelPackService.instance.prefetchBounds(bounds));
    unawaited(HuntingUnitPackService.instance.prefetchBounds(bounds));
    unawaited(TrailPackService.instance.prefetchBounds(bounds));

    // Build the bounding-box polygon geometry (GeoJSON-like map)
    final south = bounds[0];
    final west = bounds[1];
    final north = bounds[2];
    final east = bounds[3];
    final geometry = <String, Object?>{
      'type': 'Polygon',
      'coordinates': [
        [
          [west, south],
          [east, south],
          [east, north],
          [west, north],
          [west, south],
        ],
      ],
    };

    // Tileset descriptors — satellite streets style + 3D terrain DEM +
    // contour lines + custom overlays
    final descriptors = tilesetDescriptors(
      minZoom: minZoom,
      maxZoom: maxZoom,
      setbackTileset: AppConfig.setbackTilesetId,
    );

    final loadOptions = TileRegionLoadOptions(
      geometry: regionGeometry ?? geometry,
      descriptorsOptions: descriptors,
      acceptExpired: true,
      networkRestriction: NetworkRestriction.NONE,
      metadata: {
        'name': id,
        'createdAt': DateTime.now().toIso8601String(),
        'bounds': bounds.map((b) => b.toStringAsFixed(6)).join(','),
      },
    );

    return _tileStore!.loadTileRegion(
      id,
      loadOptions,
      onProgress != null
          ? (progress) {
              onProgress(
                progress.completedResourceCount,
                progress.requiredResourceCount,
                progress.completedResourceSize,
              );
            }
          : null,
    );
  }

  /// The tilesets an offline region download includes: the satellite-streets
  /// style tiles, the 3D terrain DEM, the topographic contour lines
  /// (Mapbox Terrain v2), and the legacy setback tileset if configured.
  @visibleForTesting
  static List<TilesetDescriptorOptions> tilesetDescriptors({
    required int minZoom,
    required int maxZoom,
    String setbackTileset = '',
  }) {
    final descriptors = <TilesetDescriptorOptions>[
      TilesetDescriptorOptions(
        styleURI: MapboxStyles.SATELLITE_STREETS,
        minZoom: minZoom,
        maxZoom: maxZoom,
        pixelRatio: 2.0,
        stylePackOptions: StylePackLoadOptions(acceptExpired: true),
      ),
      // Terrain DEM tiles for offline 3D terrain and Shaded Relief
      TilesetDescriptorOptions(
        styleURI: MapboxStyles.SATELLITE_STREETS,
        minZoom: minZoom,
        maxZoom: maxZoom > 14 ? 14 : maxZoom,
        tilesets: const [ReliefLayer.demTileset],
      ),
      // Topographic contour lines (Mapbox Terrain v2 vector tiles)
      TilesetDescriptorOptions(
        styleURI: MapboxStyles.SATELLITE_STREETS,
        minZoom: minZoom,
        maxZoom: maxZoom > ContourLayer.maxDataZoom
            ? ContourLayer.maxDataZoom
            : maxZoom,
        tilesets: const [ContourLayer.contourTileset],
      ),
    ];

    // Legacy setback tileset (fallback while packs roll out), if configured
    if (setbackTileset.isNotEmpty) {
      descriptors.add(
        TilesetDescriptorOptions(
          styleURI: MapboxStyles.SATELLITE_STREETS,
          minZoom: minZoom,
          maxZoom: maxZoom,
          tilesets: ['mapbox://$setbackTileset'],
        ),
      );
    }
    return descriptors;
  }

  /// List all downloaded tile regions.
  Future<List<OfflineRegionInfo>> listRegions() async {
    await _ensureInit();
    final regions = await _tileStore!.allTileRegions();
    return regions.map((r) {
      return OfflineRegionInfo(
        id: r.id,
        completedResourceCount: r.completedResourceCount,
        requiredResourceCount: r.requiredResourceCount,
        completedBytes: r.completedResourceSize,
        isComplete: r.completedResourceCount >= r.requiredResourceCount,
      );
    }).toList();
  }

  /// The [south, west, north, east] a region was downloaded for, or null for
  /// regions saved before bounds were recorded.
  Future<List<double>?> boundsOf(String id) async {
    await _ensureInit();
    try {
      final meta = await _tileStore!.tileRegionMetadata(id);
      final raw = meta['bounds'];
      if (raw is! String) return null;
      final parts = raw.split(',').map(double.tryParse).toList();
      if (parts.length != 4 || parts.contains(null)) return null;
      return parts.cast<double>();
    } catch (_) {
      return null;
    }
  }

  /// Delete a downloaded tile region.
  Future<void> removeRegion(String id) async {
    await _ensureInit();
    await _tileStore!.removeRegion(id);
  }

  /// Clear all map data — ambient tile cache, tile regions, style packs.
  /// Everything must be re-downloaded afterwards.
  Future<void> clearAllData() async {
    await MapboxMapsOptions.clearData();
    // clearData invalidates existing TileStore/OfflineManager instances
    _tileStore = null;
    _offlineManager = null;
  }
}
