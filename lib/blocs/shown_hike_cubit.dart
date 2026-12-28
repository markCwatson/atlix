import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../models/hike_track.dart';

/// The saved hike currently drawn on the main map, or none.
///
/// Only the track's id, name and size take part in equality, so renaming
/// the shown hike (same id) still emits and updates the map pill.
class ShownHikeState extends Equatable {
  final HikeTrack? track;
  const ShownHikeState([this.track]);

  @override
  List<Object?> get props => [
    track?.id,
    track?.name,
    track?.points.length,
    track?.caloriesKcal,
  ];
}

/// Which saved hike is shown on the main map. One at a time, and separate
/// from [HikeTrackCubit], which only records live hikes.
class ShownHikeCubit extends Cubit<ShownHikeState> {
  ShownHikeCubit() : super(const ShownHikeState());

  /// The shown hike, else null.
  HikeTrack? get track => state.track;

  /// Draw [track] on the main map, replacing any hike already shown.
  void show(HikeTrack track) => emit(ShownHikeState(track));

  /// Take the shown hike off the map.
  void hide() {
    if (state.track != null) emit(const ShownHikeState());
  }

  bool isShown(String id) => state.track?.id == id;

  /// A saved hike was edited (renamed): update it if it is the shown one.
  void refresh(HikeTrack updated) {
    if (isShown(updated.id)) emit(ShownHikeState(updated));
  }

  /// A saved hike was deleted: take it off the map if it was shown.
  void removeIfDeleted(String id) {
    if (isShown(id)) hide();
  }
}
