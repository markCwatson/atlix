import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../blocs/shown_hike_cubit.dart';
import '../blocs/units_cubit.dart';

/// Centered pill on the main map while a saved hike is shown: name and
/// distance (in the user's units). Tap the body to re-fit the camera to the
/// hike; the X takes it off the map. Place it directly in the map's Stack.
class ShownHikePillLayer extends StatelessWidget {
  /// Distance from the top of the screen.
  final double top;

  /// Called when the pill body is tapped (fit the camera to the hike).
  final VoidCallback onFit;

  const ShownHikePillLayer({super.key, required this.top, required this.onFit});

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<ShownHikeCubit>();
    return BlocBuilder<ShownHikeCubit, ShownHikeState>(
      builder: (context, st) {
        final hike = st.track;
        if (hike == null) return const SizedBox.shrink();
        final distance = context.units.distance(hike.totalDistanceMeters);
        return Positioned(
          top: top,
          left: 12,
          right: 12,
          child: Center(
            child: Material(
              key: const ValueKey('shown-hike-pill'),
              color: Colors.black87,
              shape: const StadiumBorder(side: BorderSide(color: Colors.teal)),
              clipBehavior: Clip.antiAlias,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: InkWell(
                      key: const ValueKey('shown-hike-fit'),
                      onTap: onFit,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.directions_walk,
                              color: Colors.teal,
                              size: 16,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                '${hike.name} · $distance',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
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
                    tooltip: 'Remove hike from map',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: cubit.hide,
                    icon: const Icon(
                      Icons.close,
                      color: Colors.white70,
                      size: 16,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
