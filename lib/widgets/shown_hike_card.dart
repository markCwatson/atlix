import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../blocs/hike_calorie_prefs_cubit.dart';
import '../blocs/shown_hike_cubit.dart';
import '../blocs/units_cubit.dart';
import '../models/hike_track.dart';
import '../services/hike_calorie_calculator.dart';
import 'map_menu_layers.dart';

/// Colour of a saved hike drawn on the main map, and of its card accents.
/// Orange, clearly different from the teal line and dots of a hike that is
/// being recorded right now, so the two can't be confused when both are on
/// the map.
const Color shownHikeOverlayColor = Colors.orange;

/// The stats shown on the saved-hike card on the main map, already
/// formatted in the user's units. Pure so it is unit testable.
class ShownHikeCardStats {
  final String duration;
  final String distance;
  final String elevGain;
  final String elevLoss;
  final String calories;

  const ShownHikeCardStats({
    required this.duration,
    required this.distance,
    required this.elevGain,
    required this.elevLoss,
    required this.calories,
  });

  /// Same calorie rule as the Hike Summary: the stored estimate, or a fresh
  /// USARIEM LCDA estimate for legacy hikes saved before calories existed.
  factory ShownHikeCardStats.of(BuildContext context, HikeTrack hike) {
    final units = context.units;
    final kcal =
        hike.caloriesKcal ??
        HikeCalorieCalculator.estimateSavedTrack(
          hike,
          context.hikeCalorieProfile,
        ).totalKcal;
    return ShownHikeCardStats(
      duration: hike.formattedDuration,
      distance: units.distance(hike.totalDistanceMeters, precise: true),
      elevGain: units.elevation(hike.elevationGainMeters),
      elevLoss: units.elevation(hike.elevationLossMeters),
      calories: HikeCalorieCalculator.formatKcal(kcal),
    );
  }
}

/// Small card at the bottom of the main map while a saved hike is shown:
/// a Back button (returns to the saved hike page), the hike name, an X
/// (takes the hike off the map and leaves the normal map), and one row of
/// stats: duration, distance, elevation gain / loss and estimated gross
/// calories. Tapping the name or stats re-fits the camera to the hike.
/// Place it directly in the map's Stack.
class ShownHikeCardLayer extends StatelessWidget {
  /// Distance from the bottom of the map area.
  final double bottom;

  /// Called when the card body is tapped (fit the camera to the hike).
  final VoidCallback onFit;

  /// Called when Back is tapped (open the saved hike page).
  final VoidCallback onBack;

  const ShownHikeCardLayer({
    super.key,
    required this.bottom,
    required this.onFit,
    required this.onBack,
  });

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<ShownHikeCubit>();
    return BlocBuilder<ShownHikeCubit, ShownHikeState>(
      builder: (context, st) {
        final hike = st.track;
        if (hike == null) return const SizedBox.shrink();
        final stats = ShownHikeCardStats.of(context, hike);
        return Positioned(
          bottom: bottom,
          left: 12,
          right: 12,
          child: MapMenuCard(stackOrder: MapCardOrder.detail, child: Center(heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Material(
                key: const ValueKey('shown-hike-card'),
                color: Colors.black87,
                elevation: 4,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: const BorderSide(color: shownHikeOverlayColor),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        TextButton.icon(
                          key: const ValueKey('shown-hike-back'),
                          onPressed: onBack,
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.orangeAccent,
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(0, 34),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: const Icon(Icons.arrow_back, size: 16),
                          label: const Text(
                            'Back',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                        Expanded(
                          child: InkWell(
                            key: const ValueKey('shown-hike-fit'),
                            onTap: onFit,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(
                                    Icons.directions_walk,
                                    color: shownHikeOverlayColor,
                                    size: 15,
                                  ),
                                  const SizedBox(width: 5),
                                  Flexible(
                                    child: Text(
                                      hike.name,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          key: const ValueKey('shown-hike-close'),
                          tooltip: 'Close: remove hike from map',
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints(
                            minWidth: 36,
                            minHeight: 34,
                          ),
                          padding: EdgeInsets.zero,
                          onPressed: cubit.hide,
                          icon: const Icon(
                            Icons.close,
                            color: Colors.white70,
                            size: 18,
                          ),
                        ),
                      ],
                    ),
                    InkWell(
                      onTap: onFit,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                        child: LayoutBuilder(
                          builder: (context, constraints) => FittedBox(
                            fit: BoxFit.scaleDown,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minWidth: constraints.maxWidth,
                              ),
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceEvenly,
                                children: [
                                  _stat(
                                    'shown-hike-duration',
                                    Icons.timer_outlined,
                                    stats.duration,
                                  ),
                                  _stat(
                                    'shown-hike-distance',
                                    Icons.straighten,
                                    stats.distance,
                                  ),
                                  _stat(
                                    'shown-hike-elevation',
                                    Icons.terrain,
                                    '↑${stats.elevGain} ↓${stats.elevLoss}',
                                  ),
                                  _stat(
                                    'shown-hike-calories',
                                    Icons.local_fire_department,
                                    stats.calories,
                                    color: Colors.orangeAccent,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )),
        );
      },
    );
  }

  Widget _stat(String key, IconData icon, String text, {Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color ?? Colors.white54),
          const SizedBox(width: 3),
          Text(
            text,
            key: ValueKey(key),
            maxLines: 1,
            style: const TextStyle(color: Colors.white, fontSize: 12),
          ),
        ],
      ),
    );
  }
}
