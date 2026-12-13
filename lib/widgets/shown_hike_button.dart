import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../blocs/shown_hike_cubit.dart';
import '../models/hike_track.dart';
import 'app_notification.dart';

/// Full-width "Show on Main Map" / "Remove from Map" button for a saved
/// hike. Showing hands off to [onShown] (normally: go back to the map).
class ShownHikeButton extends StatelessWidget {
  final HikeTrack track;
  final VoidCallback onShown;

  const ShownHikeButton({
    super.key,
    required this.track,
    required this.onShown,
  });

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ShownHikeCubit, ShownHikeState>(
      builder: (context, st) {
        final shown = st.track?.id == track.id;
        // A hike needs at least two points to draw a line.
        final drawable = track.points.length >= 2;
        return FilledButton.icon(
          key: const ValueKey('shown-hike-button'),
          style: FilledButton.styleFrom(
            backgroundColor: shown ? Colors.grey[700] : Colors.teal,
            foregroundColor: Colors.white,
            minimumSize: const Size(double.infinity, 48),
          ),
          onPressed: !shown && !drawable
              ? null
              : () {
                  final cubit = context.read<ShownHikeCubit>();
                  if (shown) {
                    cubit.hide();
                    AppNotification.success(context, 'Hike removed from map');
                  } else {
                    cubit.show(track);
                    onShown();
                  }
                },
          icon: Icon(shown ? Icons.layers_clear_outlined : Icons.map_outlined),
          label: Text(shown ? 'Remove from Map' : 'Show on Main Map'),
        );
      },
    );
  }
}
