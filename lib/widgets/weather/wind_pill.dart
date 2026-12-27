import 'package:flutter/material.dart';

import '../../blocs/units_cubit.dart';
import '../../models/weather_profile.dart';
import 'location_weather_sheet.dart';

/// Margin (pt) of the Mapbox compass from the safe-area top and right edge.
/// Set explicitly on iOS and Android so the HUD math below is predictable.
const double kMapCompassMargin = 8;

/// Approximate diameter (pt) of the native Mapbox compass ornament.
const double kMapCompassSize = 40;

/// Offset (pt) below the safe-area top for the top-right HUD column
/// (weather pill, wind pill, trip/hike pills). Aligns with the top-left
/// compass margin now that the compass lives top-left.
const double kTopRightHudTopOffset = kMapCompassMargin;

/// Top position of the top-right HUD column for the given safe-area
/// [padding] (`MediaQuery.of(context).padding`).
double topRightHudTop(EdgeInsets padding) =>
    padding.top + kTopRightHudTopOffset;

/// Compact pill for the active ballistics wind (overlay or manual):
/// `[arrow] 13 km/h W` in the user's speed units, plus ✎ for manual wind.
class WindPill extends StatelessWidget {
  final double speedMph;

  /// Direction the wind blows FROM (meteorological bearing, degrees).
  final double bearingDeg;
  final bool manual;
  final VoidCallback? onTap;

  const WindPill({
    super.key,
    required this.speedMph,
    required this.bearingDeg,
    this.manual = false,
    this.onTap,
  });

  /// Pill text, e.g. `13 km/h W` or `8 mph NW ✎`.
  static String label(
    BuildContext context, {
    required double speedMph,
    required double bearingDeg,
    bool manual = false,
  }) =>
      '${context.units.speedFromMph(speedMph)} '
      '${WeatherProfile.compassLabel(bearingDeg)}${manual ? ' ✎' : ''}';

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const ValueKey('wind-pill'),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.black87,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            WindArrow(
              directionDeg: bearingDeg,
              size: 13,
              color: Colors.lightBlueAccent,
            ),
            const SizedBox(width: 5),
            Text(
              label(
                context,
                speedMph: speedMph,
                bearingDeg: bearingDeg,
                manual: manual,
              ),
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}
