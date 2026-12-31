import 'package:uuid/uuid.dart';

import '../../models/gpx_route.dart';
import '../../models/hike_track.dart';

/// Builds a followable back-track [GpxRoute] that leads the user back out
/// along the exact path they walked in. Works 100% offline from recorded GPS
/// points.
class BacktrackRoute {
  static const _uuid = Uuid();

  const BacktrackRoute._();

  /// Reverses a completed [HikeTrack] into a back-track route.
  /// Returns null when the hike has fewer than 2 points.
  static GpxRoute? fromHike(
    HikeTrack track, {
    String? id,
    DateTime? now,
  }) {
    final label = track.name.trim().isEmpty
        ? 'Back-track'
        : 'Back-track: ${track.name.trim()}';
    return fromPoints(track.points, name: label, id: id, now: now);
  }

  /// Reverses an in-progress or saved list of [HikePoint]s into a back-track
  /// route from the current end back to the start.
  static GpxRoute? fromPoints(
    List<HikePoint> points, {
    String? name,
    String? id,
    DateTime? now,
  }) {
    if (points.length < 2) return null;
    final reversed = [
      for (var i = points.length - 1; i >= 0; i--)
        GpxPoint(
          lat: points[i].lat,
          lon: points[i].lon,
          elevationMeters: points[i].altitudeMeters == 0
              ? null
              : points[i].altitudeMeters,
          time: points[i].timestamp,
        ),
    ];
    final t = now ?? DateTime.now();
    return GpxRoute(
      id: id ?? _uuid.v4(),
      name: (name != null && name.trim().isNotEmpty)
          ? name.trim()
          : 'Back-track',
      description: 'Reversed path to walk back out to your starting point.',
      segments: [reversed],
      importedAt: t,
      isWalkIn: true,
    );
  }
}
