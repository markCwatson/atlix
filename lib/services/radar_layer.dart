import 'package:hive_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;

import 'contour_layer.dart';
import 'terrain_layers.dart';

/// Pure logic and tile-URL builder for the animated North American Rain Radar
/// overlay (Pro).
///
/// Data source: Environment and Climate Change Canada (ECCC) MSC GeoMet WMS,
/// layer `RADAR_1KM_RRAI` (1 km North American composite of ~180 Canadian and
/// US NEXRAD radars, 6-minute updates over a 3-hour rolling window).
/// Licence: Open Government Licence – Canada (commercial use permitted with
/// attribution).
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
  static const attribution = 'Radar: ECCC / NOAA';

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
    final radarSet = allLayerIds.toSet();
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
