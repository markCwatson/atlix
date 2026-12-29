part of 'map_screen.dart';

// ignore_for_file: invalid_use_of_protected_member, library_private_types_in_public_api

/// Animal track identification methods for [_MapScreenState].
extension _MapScreenTrackId on _MapScreenState {
  void _startCapture(
    BuildContext sheetContext,
    TraceType traceType,
    ImageSource source,
  ) {
    Navigator.pop(sheetContext);
    _closeMapMenu();
    context.read<TrackCubit>().capture(
      traceType,
      source: source,
      latitude: _effectiveLat,
      longitude: _effectiveLon,
      hikeId: context.read<HikeTrackCubit>().activeHikeId,
    );
  }

  void _openSavedTracks(BuildContext context) {
    // Dismiss any open bottom sheet first
    Navigator.of(
      context,
      rootNavigator: true,
    ).popUntil((route) => route is! PopupRoute);
    Navigator.of(this.context).push(
      MaterialPageRoute(
        builder: (_) => BlocProvider.value(
          value: this.context.read<TrackCubit>(),
          child: const SavedTracksScreen(),
        ),
      ),
    );
  }
}
