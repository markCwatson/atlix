import 'dart:math' as math;

import 'package:hive_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;

import 'contour_layer.dart';
import 'terrain_layers.dart';

/// Pure logic and tile-URL builder for the animated North American Rain Radar
/// overlay (Pro).
///
/// Data sources, shown as one radar layer:
/// * Canada (and Alaska): Environment and Climate Change Canada (ECCC) MSC
///   GeoMet WMS, layer `RADAR_1KM_RRAI` (1 km North American composite,
///   6-minute updates over a 3-hour rolling window).
///   Licence: Open Government Licence – Canada (commercial use permitted with
///   attribution).
/// * Continental US: NOAA nowCOAST WMS, layer
///   `conus_base_reflectivity_mosaic` (NWS/OAR MRMS CONUS base reflectivity,
///   1 km, ~4-minute updates, ~8-hour rolling window).
///   NWS information is in the public domain and may be used without charge
///   for any lawful purpose with attribution and without implying NOAA/NWS
///   endorsement (https://www.weather.gov/disclaimer). No API key.
///
/// Both sources are mounted for every frame and share the ECCC frame
/// timeline; nowCOAST snaps each requested time to its nearest MRMS scan
/// (its time dimension is declared `nearestValue="1"`). Only one source is
/// visible at a time, chosen from the map centre ([useUsSourceForCenter]),
/// because stacking them would darken precipitation where both have data and
/// Mapbox raster layers cannot be clipped to a polygon.
class RadarLayer {
  RadarLayer._();

  static const wmsBaseUrl = 'https://geo.weather.gc.ca/geomet';
  static const wmsLayer = 'RADAR_1KM_RRAI';
  static const prefsKey = 'rain_radar_enabled';
  static const _settingsBox = 'settings';

  /// Number of historical frames pre-mounted for smooth animation.
  static const int frameCount = 8;

  /// Minutes between consecutive animation frames (multiple of GeoMet's 6 min
  /// cadence). 8 frames × 12 min = 84 minutes of radar history.
  static const int frameStepMinutes = 12;

  static const double opacity = 0.65;
  static const double minZoom = 2.0;
  static const double maxZoom = 12.0;

  /// North American composite coverage bounds [west, south, east, north].
  static const List<double> bounds = [-145.0, 20.0, -50.0, 68.0];
  static const attribution =
      'Radar data: Environment Canada (ECCC) and NOAA/National Weather Service';

  // ── NOAA nowCOAST (continental US) ─────────────────────────────────
  static const noaaWmsBaseUrl =
      'https://nowcoast.noaa.gov/geoserver/observations/weather_radar/ows';
  static const noaaWmsLayer = 'conus_base_reflectivity_mosaic';

  /// nowCOAST CONUS mosaic coverage bounds [west, south, east, north].
  static const List<double> noaaBounds = [-130.0, 20.0, -60.0, 55.0];

  static String usSourceIdFor(int index) => 'atlix-radar-us-src-$index';
  static String usLayerIdFor(int index) => 'atlix-radar-us-layer-$index';

  static List<String> get allUsLayerIds => [
    for (var i = 0; i < frameCount; i++) usLayerIdFor(i),
  ];

  static List<String> get allUsSourceIds => [
    for (var i = 0; i < frameCount; i++) usSourceIdFor(i),
  ];

  /// Every radar layer id (ECCC + NOAA), for ordering and clean-up.
  static List<String> get allRadarLayerIds => [
    ...allLayerIds,
    ...allUsLayerIds,
  ];

  /// Builds a Mapbox `RasterSource` tile URL template for one NOAA nowCOAST
  /// CONUS frame at [frameUtc] (snapped server-side to the nearest scan).
  static String noaaTileUrlForTime(DateTime frameUtc) {
    final t = Uri.encodeQueryComponent(formatWmsTime(frameUtc));
    return '$noaaWmsBaseUrl?SERVICE=WMS&VERSION=1.3.0&REQUEST=GetMap'
        '&LAYERS=$noaaWmsLayer&STYLES=&FORMAT=image/png&TRANSPARENT=true'
        '&CRS=EPSG:3857&WIDTH=256&HEIGHT=256&BBOX={bbox-epsg-3857}&TIME=$t';
  }

  /// Simplified outline of the continental United States, [lon, lat],
  /// following the Pacific coast, the 49th-parallel border (including the
  /// Northwest Angle), the Great Lakes / St. Lawrence / Maine borders, the
  /// Atlantic and Gulf coasts and the Mexican border. Used only to choose
  /// which radar source to show, so small deviations near the border are
  /// harmless: both sources carry cross-border precipitation.
  static const List<List<double>> conusOutline = [
    [-124.73, 48.38],
    [-123.32, 48.16],
    [-123.12, 48.55],
    [-123.25, 49.00],
    [-95.15, 49.00],
    [-95.15, 49.38],
    [-94.82, 49.38],
    [-94.82, 49.00],
    [-89.50, 48.00],
    [-86.50, 47.00],
    [-84.70, 46.50],
    [-83.90, 45.95],
    [-82.42, 45.35],
    // St. Clair River, Lake St. Clair and Detroit River: Ontario (Sarnia,
    // Windsor, Amherstburg) lies on the east bank, so the line stays just
    // east of the Michigan shore.
    [-82.415, 43.00],
    [-82.55, 42.62],
    [-82.75, 42.45],
    [-83.005, 42.36],
    [-83.035, 42.33],
    [-83.08, 42.20],
    [-83.13, 42.05],
    [-83.10, 41.75],
    [-82.40, 41.68],
    [-81.40, 41.62],
    [-81.00, 41.40],
    [-78.90, 42.85],
    [-79.07, 43.27],
    [-76.50, 43.90],
    [-74.70, 45.01],
    [-71.50, 45.01],
    [-71.08, 45.30],
    [-70.70, 45.43],
    [-70.25, 46.42],
    [-69.23, 47.46],
    [-67.79, 47.07],
    [-67.79, 45.60],
    [-66.95, 44.80],
    [-69.00, 43.30],
    [-70.50, 41.30],
    [-73.50, 40.20],
    [-75.30, 38.00],
    [-75.90, 35.20],
    [-78.50, 33.00],
    [-80.50, 31.50],
    [-81.30, 29.50],
    [-80.00, 26.00],
    [-80.50, 24.70],
    [-82.00, 24.40],
    [-83.00, 27.50],
    [-84.50, 29.50],
    [-87.00, 29.80],
    [-89.50, 28.70],
    [-92.00, 29.20],
    [-94.50, 29.00],
    [-97.00, 27.50],
    [-97.38, 25.84],
    [-99.20, 26.50],
    [-101.40, 29.77],
    [-103.20, 28.97],
    [-104.90, 30.60],
    [-106.53, 31.78],
    [-108.21, 31.78],
    [-108.21, 31.33],
    [-111.07, 31.33],
    [-114.72, 32.72],
    [-117.12, 32.53],
    [-118.50, 33.20],
    [-120.60, 34.40],
    [-122.00, 36.60],
    [-123.00, 38.00],
    [-124.10, 40.30],
    [-124.40, 43.00],
    [-123.95, 45.60],
    [-124.10, 46.90],
  ];

  /// True when [lon], [lat] is inside [conusOutline] (ray casting).
  static bool isInContinentalUs(double lat, double lon) {
    final poly = conusOutline;
    var inside = false;
    for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      final xi = poly[i][0], yi = poly[i][1];
      final xj = poly[j][0], yj = poly[j][1];
      final intersects =
          ((yi > lat) != (yj > lat)) &&
          (lon < (xj - xi) * (lat - yi) / (yj - yi) + xi);
      if (intersects) inside = !inside;
    }
    return inside;
  }

  /// Approximate distance in degrees from [lat], [lon] to the nearest edge
  /// of [conusOutline]. Longitude differences are scaled by cos(latitude)
  /// so the result is in latitude-equivalent degrees.
  static double distanceToConusOutlineDegrees(double lat, double lon) {
    final poly = conusOutline;
    final kx = math.cos(lat * math.pi / 180.0);
    final px = lon * kx, py = lat;
    var best = double.infinity;
    for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      final ax = poly[j][0] * kx, ay = poly[j][1];
      final bx = poly[i][0] * kx, by = poly[i][1];
      final dx = bx - ax, dy = by - ay;
      final len2 = dx * dx + dy * dy;
      var t = len2 == 0 ? 0.0 : ((px - ax) * dx + (py - ay) * dy) / len2;
      t = t.clamp(0.0, 1.0);
      final cx = ax + t * dx, cy = ay + t * dy;
      final d = math.sqrt((px - cx) * (px - cx) + (py - cy) * (py - cy));
      if (d < best) best = d;
    }
    return best;
  }

  /// Hysteresis margin, in degrees, for [useUsSourceForCenter].
  static const double sourceSwitchMarginDegrees = 0.3;

  /// Whether the NOAA US source should be shown for a map centred at
  /// [lat], [lon]. When [currentlyUs] is given and the centre is within
  /// [sourceSwitchMarginDegrees] of the outline, the current source is held,
  /// which avoids flicker while the centre sits near the border.
  static bool useUsSourceForCenter(
    double lat,
    double lon, {
    bool? currentlyUs,
  }) {
    final inside = isInContinentalUs(lat, lon);
    if (currentlyUs == null || inside == currentlyUs) return inside;
    if (distanceToConusOutlineDegrees(lat, lon) <= sourceSwitchMarginDegrees) {
      return currentlyUs;
    }
    return inside;
  }

  static String sourceIdFor(int index) => 'atlix-radar-src-$index';
  static String layerIdFor(int index) => 'atlix-radar-layer-$index';

  static List<String> get allLayerIds => [
    for (var i = 0; i < frameCount; i++) layerIdFor(i),
  ];

  static List<String> get allSourceIds => [
    for (var i = 0; i < frameCount; i++) sourceIdFor(i),
  ];

  /// Rounds [utc] down to the nearest 6-minute boundary matching GeoMet's
  /// publication cadence.
  static DateTime floorToSixMinutes(DateTime utc) {
    final u = utc.toUtc();
    final flooredMin = (u.minute ~/ 6) * 6;
    return DateTime.utc(u.year, u.month, u.day, u.hour, flooredMin);
  }

  /// Fallback latest available frame time when GetCapabilities is unreachable:
  /// 12 minutes behind [nowUtc], floored to the 6-minute cadence.
  static DateTime fallbackLatestTime(DateTime nowUtc) =>
      floorToSixMinutes(nowUtc.toUtc().subtract(const Duration(minutes: 12)));

  /// Chronological list of [count] UTC frame timestamps ending at [latestUtc].
  static List<DateTime> buildFrameTimes(
    DateTime latestUtc, {
    int count = frameCount,
    int stepMinutes = frameStepMinutes,
  }) {
    final latest = floorToSixMinutes(latestUtc);
    return [
      for (var i = count - 1; i >= 0; i--)
        latest.subtract(Duration(minutes: i * stepMinutes)),
    ];
  }

  /// Formats [utc] as `YYYY-MM-DDTHH:MM:00Z` for WMS `TIME=`.
  static String formatWmsTime(DateTime utc) {
    final u = utc.toUtc();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${u.year.toString().padLeft(4, '0')}-${two(u.month)}-'
        '${two(u.day)}T${two(u.hour)}:${two(u.minute)}:00Z';
  }

  /// Builds a Mapbox `RasterSource` tile URL template for a single radar frame.
  static String tileUrlForTime(DateTime frameUtc) {
    final t = Uri.encodeQueryComponent(formatWmsTime(frameUtc));
    return '$wmsBaseUrl?SERVICE=WMS&VERSION=1.3.0&REQUEST=GetMap'
        '&LAYERS=$wmsLayer&STYLES=&FORMAT=image/png&TRANSPARENT=true'
        '&CRS=EPSG:3857&WIDTH=256&HEIGHT=256&BBOX={bbox-epsg-3857}&TIME=$t';
  }

  /// Extracts the latest published timestamp from GeoMet's GetCapabilities XML
  /// (`<Dimension name="time" ... default="2026-12-31T00:36:00Z">`).
  static DateTime? parseLatestTimeFromCapabilities(String xml) {
    final match = RegExp(
      r'<Dimension[^>]*name="time"[^>]*default="([^"]+)"',
    ).firstMatch(xml);
    if (match == null) return null;
    return DateTime.tryParse(match.group(1)!)?.toUtc();
  }

  /// Queries GeoMet GetCapabilities for the latest published radar timestamp,
  /// falling back to [fallbackLatestTime] on timeout or network error.
  static Future<DateTime> fetchLatestFrameTime({
    http.Client? client,
    DateTime Function()? clock,
  }) async {
    final now = (clock ?? DateTime.now)().toUtc();
    try {
      final uri = Uri.parse(
        '$wmsBaseUrl?SERVICE=WMS&VERSION=1.3.0&REQUEST=GetCapabilities'
        '&LAYER=$wmsLayer',
      );
      final resp = await (client != null ? client.get(uri) : http.get(uri))
          .timeout(const Duration(seconds: 4));
      if (resp.statusCode == 200) {
        final parsed = parseLatestTimeFromCapabilities(resp.body);
        if (parsed != null) return floorToSixMinutes(parsed);
      }
    } catch (_) {
      // Offline or slow capabilities response: use deterministic fallback.
    }
    return fallbackLatestTime(now);
  }

  /// Places radar frames above satellite/relief/slope/contours and below
  /// base-map labels, app overlays & annotations so names, waypoints, routes
  /// and tracks stay readable.
  static String? insertBelowLayerId(
    List<({String id, String type})> layersBottomToTop,
  ) {
    final radarSet = allRadarLayerIds.toSet();
    for (final l in layersBottomToTop) {
      if (radarSet.contains(l.id)) continue;
      if (ReliefLayer.isBaseLabelLayer(l.id, l.type) ||
          ContourLayer.isAppLayer(l.id, l.type)) {
        return l.id;
      }
    }
    return null;
  }

  static Future<bool> loadEnabled() async {
    try {
      final box = Hive.isBoxOpen(_settingsBox)
          ? Hive.box(_settingsBox)
          : await Hive.openBox(_settingsBox);
      return box.get(prefsKey) == true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> saveEnabled(bool enabled) async {
    try {
      final box = Hive.isBoxOpen(_settingsBox)
          ? Hive.box(_settingsBox)
          : await Hive.openBox(_settingsBox);
      await box.put(prefsKey, enabled);
    } catch (_) {}
  }
}
