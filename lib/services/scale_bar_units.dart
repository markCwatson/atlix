import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';

import 'units.dart';

/// Keeps the native Mapbox scale bar hidden (Atlix draws its own zoom-only
/// scale bar on the main map). Always sends `enabled: false` so a units
/// change can never bring the native bar back. Call when a map is created
/// and whenever the user changes [Units].
Future<void> applyScaleBarUnits(MapboxMap map, Units units) async {
  try {
    await map.scaleBar.updateSettings(
      ScaleBarSettings(enabled: false, isMetricUnits: units.isMetric),
    );
  } catch (_) {
    // Cosmetic; the map may already be disposed.
  }
}
