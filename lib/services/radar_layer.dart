import 'dart:math' as math;

import 'package:hive_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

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
///   1 km, ~4-minute updates, ~6-hour rolling window).
///   NWS information is in the public domain and may be used without charge
///   for any lawful purpose with attribution and without implying NOAA/NWS
///   endorsement (https://www.weather.gov/disclaimer). No API key.
///
/// Both sources are mounted for every frame and share the ECCC frame
/// timeline; each NOAA frame uses the nearest published MRMS scan from
/// nowCOAST's capabilities. If those capabilities are unavailable, nowCOAST
/// snaps the requested time itself. Only one source is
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
    // Preserve the seconds of an actual MRMS scan.
    final u = frameUtc.toUtc();
    final exact =
        '${formatWmsTime(u).substring(0, 17)}'
        '${u.second.toString().padLeft(2, '0')}Z';
    final t = Uri.encodeQueryComponent(exact);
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
    [-123.32, 48.16],
    [-123.12, 48.55],
    [-123.25, 49.00],
    [-95.15, 49.00],
    [-95.15, 49.38],
    [-94.82, 49.38],
    [-94.82, 49.00],
    // Northwest Angle to the St. Lawrence: international boundary through the
    // Great Lakes and the St. Lawrence River (Natural Earth 1:50m).
    [-94.713, 48.863],
    [-94.705, 48.808],
    [-94.675, 48.774],
    [-94.621, 48.743],
    [-94.414, 48.704],
    [-94.055, 48.659],
    [-93.852, 48.607],
    [-93.804, 48.549],
    [-93.708, 48.525],
    [-93.564, 48.537],
    [-93.464, 48.561],
    [-93.378, 48.617],
    [-93.258, 48.629],
    [-93.155, 48.625],
    [-93.052, 48.620],
    [-92.996, 48.612],
    [-92.837, 48.568],
    [-92.733, 48.532],
    [-92.583, 48.465],
    [-92.501, 48.435],
    [-92.461, 48.366],
    [-92.415, 48.277],
    [-92.348, 48.277],
    [-92.299, 48.329],
    [-92.172, 48.338],
    [-92.005, 48.302],
    [-91.858, 48.198],
    [-91.647, 48.105],
    [-91.518, 48.058],
    [-91.387, 48.059],
    [-91.221, 48.105],
    [-91.043, 48.194],
    [-90.916, 48.209],
    [-90.840, 48.201],
    [-90.797, 48.131],
    [-90.744, 48.105],
    [-90.607, 48.113],
    [-90.320, 48.099],
    [-90.092, 48.118],
    [-90.040, 48.078],
    [-89.994, 48.015],
    [-89.901, 47.995],
    [-89.775, 48.015],
    [-89.551, 48.000],
    [-89.456, 47.996],
    [-89.273, 48.020],
    [-89.186, 48.047],
    [-89.063, 48.094],
    [-88.899, 48.156],
    [-88.612, 48.264],
    [-88.378, 48.303],
    [-88.161, 48.225],
    [-87.987, 48.157],
    [-87.921, 48.130],
    [-87.744, 48.061],
    [-87.494, 47.962],
    [-87.208, 47.848],
    [-86.922, 47.735],
    [-86.672, 47.636],
    [-86.496, 47.567],
    [-86.429, 47.540],
    [-86.234, 47.460],
    [-86.040, 47.380],
    [-85.846, 47.300],
    [-85.652, 47.220],
    [-85.458, 47.140],
    [-85.264, 47.060],
    [-85.070, 46.980],
    [-84.876, 46.900],
    [-84.827, 46.767],
    [-84.779, 46.637],
    [-84.666, 46.543],
    [-84.562, 46.457],
    [-84.502, 46.462],
    [-84.440, 46.498],
    [-84.402, 46.503],
    [-84.337, 46.505],
    [-84.280, 46.520],
    [-84.192, 46.550],
    [-84.149, 46.543],
    [-84.125, 46.527],
    [-84.123, 46.503],
    [-84.128, 46.484],
    [-84.150, 46.445],
    [-84.115, 46.371],
    [-84.108, 46.289],
    [-84.088, 46.227],
    [-84.029, 46.147],
    [-83.978, 46.085],
    [-83.913, 46.073],
    [-83.763, 46.109],
    [-83.669, 46.123],
    [-83.616, 46.117],
    [-83.525, 46.059],
    [-83.480, 46.024],
    [-83.469, 45.995],
    [-83.593, 45.817],
    [-83.397, 45.729],
    [-83.179, 45.633],
    [-82.919, 45.518],
    [-82.760, 45.448],
    [-82.551, 45.347],
    [-82.515, 45.204],
    [-82.485, 45.084],
    [-82.447, 44.916],
    [-82.407, 44.744],
    [-82.368, 44.573],
    [-82.327, 44.392],
    [-82.281, 44.192],
    [-82.241, 44.015],
    [-82.197, 43.822],
    [-82.138, 43.571],
    [-82.190, 43.474],
    [-82.305, 43.263],
    [-82.408, 43.073],
    [-82.417, 43.017],
    [-82.488, 42.740],
    [-82.545, 42.625],
    [-82.645, 42.558],
    [-82.744, 42.493],
    [-82.868, 42.385],
    [-83.004, 42.332],
    [-83.073, 42.300],
    [-83.110, 42.251],
    [-83.150, 42.142],
    [-83.142, 41.976],
    [-83.030, 41.833],
    [-82.866, 41.753],
    [-82.690, 41.675],
    [-82.439, 41.675],
    [-82.213, 41.779],
    [-81.974, 41.889],
    [-81.761, 41.987],
    [-81.507, 42.103],
    [-81.278, 42.209],
    [-81.028, 42.247],
    [-80.683, 42.300],
    [-80.248, 42.366],
    [-80.036, 42.441],
    [-79.762, 42.539],
    [-79.446, 42.651],
    [-79.174, 42.749],
    [-79.037, 42.802],
    [-78.939, 42.864],
    [-78.915, 42.909],
    [-78.921, 42.935],
    [-78.946, 42.961],
    [-78.981, 42.981],
    [-79.012, 42.997],
    [-79.026, 43.017],
    [-79.029, 43.062],
    [-79.048, 43.087],
    [-79.066, 43.106],
    [-79.059, 43.278],
    [-79.083, 43.331],
    [-79.172, 43.467],
    [-79.002, 43.527],
    [-78.846, 43.583],
    [-78.720, 43.625],
    [-78.458, 43.631],
    [-78.215, 43.631],
    [-77.879, 43.630],
    [-77.597, 43.629],
    [-77.267, 43.627],
    [-77.073, 43.627],
    [-76.820, 43.629],
    [-76.696, 43.785],
    [-76.586, 43.924],
    [-76.465, 44.058],
    [-76.249, 44.214],
    [-76.186, 44.242],
    [-76.151, 44.304],
    [-76.020, 44.363],
    [-75.876, 44.417],
    [-75.819, 44.468],
    [-75.792, 44.497],
    [-75.401, 44.772],
    [-75.179, 44.899],
    [-74.996, 44.970],
    [-74.857, 45.004],
    [-74.762, 44.999],
    [-74.70, 45.01],
    [-71.50, 45.01],
    [-71.08, 45.30],
    [-70.70, 45.43],
    [-70.25, 46.42],
    [-69.23, 47.46],
    [-67.79, 47.07],
    [-67.79, 45.60],
    // Atlantic and Gulf coasts: keep the outline offshore so coastal US
    // towns and islands use NOAA.
    [-66.95, 44.80],
    [-66.88, 44.75],
    [-67.20, 44.30],
    [-68.20, 43.80],
    [-68.80, 43.30],
    [-69.60, 41.60],
    [-69.60, 40.90],
    [-71.50, 40.80],
    [-73.50, 40.00],
    [-75.00, 37.80],
    [-75.10, 35.10],
    [-76.30, 34.20],
    [-78.50, 33.00],
    [-80.30, 31.50],
    [-80.50, 29.50],
    [-79.80, 27.00],
    [-79.80, 25.50],
    [-80.50, 24.20],
    [-82.20, 24.10],
    [-83.20, 27.20],
    [-84.50, 29.10],
    [-87.00, 29.60],
    [-89.00, 28.50],
    [-92.00, 28.80],
    [-94.50, 28.70],
    [-96.50, 27.30],
    [-96.85, 25.84],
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
    // Pacific coast, offshore; ends at the Strait of Juan de Fuca.
    [-117.12, 32.53],
    [-117.60, 32.45],
    [-119.00, 32.90],
    [-121.00, 33.80],
    [-122.20, 36.40],
    [-123.50, 38.00],
    [-124.60, 40.30],
    [-125.00, 43.00],
    [-124.60, 45.60],
    [-125.00, 47.00],
    [-125.00, 48.42],
    [-124.65, 48.42],
    [-124.40, 48.36],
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
    // Normalise longitudes from repeated world copies of the map.
    if (lon > 180 || lon < -180) {
      lon = ((lon + 180) % 360) - 180;
    }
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
    final match = RegExp(r'<Dimension[^>]*name="time"[^>]*default="([^"]+)"')
        .firstMatch(xml);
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

  /// Published MRMS scan times for the CONUS layer. Other nowCOAST mosaics
  /// (Alaska, Hawaii, ...) have their own time dimensions and are ignored.
  static List<DateTime> parseNoaaTimesFromCapabilities(String xml) {
    try {
      final doc = XmlDocument.parse(xml);
      for (final layer in doc.descendantElements) {
        if (layer.name.local != 'Layer') continue;
        final name = layer.childElements
            .where((e) => e.name.local == 'Name')
            .map((e) => e.innerText.trim());
        if (!name.contains(noaaWmsLayer)) continue;
        for (final dim in layer.childElements) {
          if (dim.name.local != 'Dimension' ||
              dim.getAttribute('name') != 'time') {
            continue;
          }
          final times = <DateTime>[];
          for (final value in dim.innerText.split(',')) {
            final text = value.trim();
            final parsed = DateTime.tryParse(text);
            if (parsed != null) times.add(parsed.toUtc());
          }
          if (times.isEmpty) {
            final fallback = DateTime.tryParse(
              dim.getAttribute('default') ?? '',
            );
            if (fallback != null) times.add(fallback.toUtc());
          }
          times.sort();
          return times;
        }
      }
    } catch (_) {
      // Malformed capabilities: let the server choose the nearest scan.
    }
    return const [];
  }

  /// Fetches NOAA's published scan times. An empty list means offline or
  /// unavailable, in which case tile requests keep the ECCC frame times.
  static Future<List<DateTime>> fetchNoaaFrameTimes({
    http.Client? client,
  }) async {
    try {
      final uri = Uri.parse(
        '$noaaWmsBaseUrl?SERVICE=WMS&VERSION=1.3.0&REQUEST=GetCapabilities',
      );
      final resp = await (client != null ? client.get(uri) : http.get(uri))
          .timeout(const Duration(seconds: 4));
      if (resp.statusCode == 200) {
        return parseNoaaTimesFromCapabilities(resp.body);
      }
    } catch (_) {
      // Fall back to server-side nearest-time matching.
    }
    return const [];
  }

  /// The published NOAA scan closest to [frameUtc]. nowCOAST returns a blank
  /// image when the requested time is roughly 20 minutes or more outside its
  /// available range, so out-of-range frames are clamped to the first or last
  /// available scan. Ties choose the earlier scan.
  static DateTime matchNoaaFrameTime(
    DateTime frameUtc,
    List<DateTime> available,
  ) {
    if (available.isEmpty) return frameUtc;
    var best = available.first;
    var bestDiff = (best.difference(frameUtc)).abs();
    for (final t in available.skip(1)) {
      final diff = (t.difference(frameUtc)).abs();
      if (diff < bestDiff || (diff == bestDiff && t.isBefore(best))) {
        best = t;
        bestDiff = diff;
      }
    }
    return best.toUtc();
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
