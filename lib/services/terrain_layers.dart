import 'package:hive_flutter/hive_flutter.dart';

import 'contour_layer.dart';

/// Pure logic and constants for terrain & imagery overlays:
///   * [ReliefLayer] — Shaded relief (hillshade) from Mapbox Terrain DEM v1
///     (free, global, works offline in downloaded regions).
///   * [SlopeLayer] — Lidar-derived slope angle from USGS 3DEP (US public
///     domain) and NRCan HRDEM Mosaic (Canada Open Government Licence, 1–2 m
///     lidar) (Pro).
///   * [NaipImageryLayer] — High-resolution 0.6 m US aerial imagery from
///     USGS/USDA NAIP (US public domain) (Pro).
///
/// The map code in `lib/screens/map/_terrain_overlays.dart` builds the Mapbox
/// style sources and layers from these definitions.

const String _settingsBox = 'settings';

Future<bool> _loadBoolPref(String key) async {
  try {
    final box = Hive.isBoxOpen(_settingsBox)
        ? Hive.box(_settingsBox)
        : await Hive.openBox(_settingsBox);
    return box.get(key) == true;
  } catch (_) {
    return false;
  }
}

Future<void> _saveBoolPref(String key, bool enabled) async {
  try {
    final box = Hive.isBoxOpen(_settingsBox)
        ? Hive.box(_settingsBox)
        : await Hive.openBox(_settingsBox);
    await box.put(key, enabled);
  } catch (_) {
    // Storage unavailable: choice won't survive restart.
  }
}

/// Topographic shaded relief (hillshade) overlay.
///
/// Uses the same `mapbox://mapbox.mapbox-terrain-dem-v1` tileset that
/// [OfflineRegionService] already downloads for offline 3D terrain, so shaded
/// relief works offline in any downloaded region at zero extra storage cost.
class ReliefLayer {
  ReliefLayer._();

  static const demTileset = 'mapbox://mapbox.mapbox-terrain-dem-v1';
  static const sourceId = 'atlix-relief-dem-src';
  static const layerId = 'atlix-relief-hillshade';
  static const prefsKey = 'shaded_relief_enabled';

  /// Exaggeration tuned so drains, creek beds, saddles and benches pop over
  /// satellite imagery without washing out labels or contours.
  static const double exaggeration = 0.72;
  static const double illuminationDirection = 315.0;
  static const int shadowColor = 0xFF0A0F14;
  static const int highlightColor = 0xFFFFFBF0;
  static const int accentColor = 0xFF1F2933;

  static const layerIds = [layerId];

  /// True for a base-map label (symbol) layer, which terrain shading should
  /// stay beneath so place, road and water names remain readable.
  static bool isBaseLabelLayer(String id, String type) =>
      type == 'symbol' &&
      !ContourLayer.layerIds.contains(id) &&
      !ContourLayer.isAppLayer(id, type);

  /// Inserts shaded relief below slope layers, contour lines, base-map labels
  /// and all app / annotation layers so terrain shading sits cleanly beneath
  /// them.
  static String? insertBelowLayerId(
    List<({String id, String type})> layersBottomToTop,
  ) {
    for (final l in layersBottomToTop) {
      if (l.id == layerId) continue;
      if (SlopeLayer.layerIds.contains(l.id) ||
          ContourLayer.layerIds.contains(l.id) ||
          isBaseLabelLayer(l.id, l.type) ||
          ContourLayer.isAppLayer(l.id, l.type)) {
        return l.id;
      }
    }
    return null;
  }

  static Future<bool> loadEnabled() => _loadBoolPref(prefsKey);
  static Future<void> saveEnabled(bool enabled) =>
      _saveBoolPref(prefsKey, enabled);
}

/// Lidar-derived slope-angle overlay (Pro).
///
/// Combines two commercial-OK government services:
///   * USGS 3DEP Elevation `Slope Map` (US Federal public domain)
///   * NRCan HRDEM Mosaic `dtm-slope` WMS (Open Government Licence – Canada,
///     1–2 m lidar where available, transparent outside HRDEM coverage)
class SlopeLayer {
  SlopeLayer._();

  static const usgsSourceId = 'atlix-slope-usgs-src';
  static const usgsLayerId = 'atlix-slope-usgs';
  static const nrcanSourceId = 'atlix-slope-nrcan-src';
  static const nrcanLayerId = 'atlix-slope-nrcan';

  static const prefsKey = 'slope_angle_enabled';

  /// USGS 3DEP dynamic Slope Map via EPSG:3857 bounding-box tile template.
  static const usgsTileUrl =
      'https://elevation.nationalmap.gov/arcgis/rest/services/3DEPElevation/'
      'ImageServer/exportImage?bbox={bbox-epsg-3857}&bboxSR=3857&imageSR=3857'
      '&size=256,256&format=png32&transparent=true'
      '&renderingRule=%7B%22rasterFunction%22%3A%22Slope%20Map%22%7D&f=image';

  /// NRCan HRDEM Mosaic lidar slope WMS (1–2 m bare-earth DTM).
  ///
  /// The older `/ows/elevation` path now answers with a 308 redirect to this
  /// wrapper endpoint; tile loaders don't reliably follow redirects, so the
  /// final URL is used directly.
  static const nrcanTileUrl =
      'https://datacube.services.geo.ca/wrapper/ogc/elevation-hrdem-mosaic'
      '?SERVICE=WMS&VERSION=1.3.0'
      '&REQUEST=GetMap&LAYERS=dtm-slope&STYLES=slope_color&FORMAT=image/png'
      '&TRANSPARENT=true&CRS=EPSG:3857&WIDTH=256&HEIGHT=256'
      '&BBOX={bbox-epsg-3857}';

  static const List<double> usgsBounds = [-179.0, 18.0, -52.0, 72.0];
  static const List<double> nrcanBounds = [-141.0, 41.5, -52.0, 83.0];

  static const double usgsOpacity = 0.50;
  static const double nrcanOpacity = 0.55;
  static const double minZoom = 8.0;
  static const double maxZoom = 16.0;

  static const attribution = 'Slope: USGS 3DEP / NRCan HRDEM';

  /// Bottom-to-top layer order: USGS 3DEP base, NRCan 1–2 m lidar on top
  /// where available.
  static const layerIds = [usgsLayerId, nrcanLayerId];
  static const sourceIds = [usgsSourceId, nrcanSourceId];

  /// USGS 3DEP "Slope Map" colours, sampled from rendered tiles and compared
  /// with slope computed from the same DEM (flat cream → brown cliffs).
  static const List<({String label, int color})> usgsLegendStops = [
    (label: '0°', color: 0xFFF8F4C4),
    (label: '10°', color: 0xFFFFBE00),
    (label: '20°', color: 0xFFFE7200),
    (label: '30°+', color: 0xFFA24A1B),
  ];

  /// NRCan HRDEM slope colours, from the service's published legend
  /// (legend_elevation_slope_color.png).
  static const List<({String label, int color})> nrcanLegendStops = [
    (label: '0°', color: 0xFF000000),
    (label: '5°', color: 0xFFC022FE),
    (label: '15°', color: 0xFFF2E600),
    (label: '30°', color: 0xFFF28C1E),
    (label: '48°+', color: 0xFFE02020),
  ];

  /// True when [lat]/[lon] is inside the NRCan HRDEM bounding box, where the
  /// Canadian lidar slope is drawn on top of the USGS layer.
  static bool inNrcanBounds(double lat, double lon) =>
      lon >= nrcanBounds[0] &&
      lat >= nrcanBounds[1] &&
      lon <= nrcanBounds[2] &&
      lat <= nrcanBounds[3];

  /// Inserts slope layers below contour lines, base-map labels and app /
  /// annotation layers, and above shaded relief.
  static String? insertBelowLayerId(
    List<({String id, String type})> layersBottomToTop,
  ) {
    for (final l in layersBottomToTop) {
      if (layerIds.contains(l.id)) continue;
      if (ContourLayer.layerIds.contains(l.id) ||
          ReliefLayer.isBaseLabelLayer(l.id, l.type) ||
          ContourLayer.isAppLayer(l.id, l.type)) {
        return l.id;
      }
    }
    return null;
  }

  static Future<bool> loadEnabled() => _loadBoolPref(prefsKey);
  static Future<void> saveEnabled(bool enabled) =>
      _saveBoolPref(prefsKey, enabled);
}

/// High-resolution US aerial imagery from USDA/USGS NAIP (Pro).
///
/// Uses The National Map `USGSImageryOnly` cached XYZ tiles (0.6 m natural
/// color orthophotos across the contiguous US, US Federal public domain).
class NaipImageryLayer {
  NaipImageryLayer._();

  static const sourceId = 'atlix-naip-imagery-src';
  static const layerId = 'atlix-naip-imagery';
  static const prefsKey = 'naip_imagery_enabled';

  static const tileUrl =
      'https://basemap.nationalmap.gov/arcgis/rest/services/'
      'USGSImageryOnly/MapServer/tile/{z}/{y}/{x}';

  /// Contiguous United States coverage bounds [west, south, east, north].
  static const List<double> bounds = [-125.0, 24.0, -66.5, 49.5];
  static const double minZoom = 6.0;
  static const double maxZoom = 16.0;
  static const attribution = 'Imagery: USGS / USDA NAIP';

  static const layerIds = [layerId];

  /// Places NAIP imagery right above the base satellite raster so road lines,
  /// map labels, shaded relief, slope, contours, and all app layers render
  /// cleanly on top of the high-resolution orthophotos.
  static String? insertBelowLayerId(
    List<({String id, String type})> layersBottomToTop,
  ) {
    for (final l in layersBottomToTop) {
      if (l.id == layerId) continue;
      if (l.type == 'background' || l.type == 'raster') continue;
      return l.id;
    }
    return null;
  }

  static Future<bool> loadEnabled() => _loadBoolPref(prefsKey);
  static Future<void> saveEnabled(bool enabled) =>
      _saveBoolPref(prefsKey, enabled);
}
