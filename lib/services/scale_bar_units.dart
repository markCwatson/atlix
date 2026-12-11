import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';

import 'units.dart';

/// Points the Mapbox scale bar at km / m (metric) or mi / ft (imperial).
/// Call when a map is created and whenever the user changes [Units].
Future<void> applyScaleBarUnits(MapboxMap map, Units units) async {
  try {
    await map.scaleBar.updateSettings(
      ScaleBarSettings(isMetricUnits: units.isMetric),
    );
  } catch (_) {
    // Cosmetic; the map may already be disposed.
  }
}
