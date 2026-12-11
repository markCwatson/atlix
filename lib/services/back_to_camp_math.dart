import 'pin_directions_math.dart';

/// A lat/lon breadcrumb (decoupled from HikePoint so the math is testable).
typedef LatLon = ({double lat, double lon});

/// Reverse-breadcrumb guidance: how to walk back along the recorded trail.
class ReverseGuidance {
  /// Distance back along the breadcrumbs to the target, in yards
  /// (current spot → nearest crumb → … → crumb nearest the target → target).
  final double trailYards;

  /// The next breadcrumb to walk towards (a little ahead on the trail).
  final LatLon next;

  /// Bearing (0–360°, true north) from the current spot to [next].
  final double nextBearing;

  /// Straight-line distance from the current spot to [next], in yards.
  final double nextYards;

  /// Distance from the current spot to the nearest breadcrumb, in yards.
  final double offTrackYards;

  /// True when [offTrackYards] exceeds [BackToCampMath.offTrackThresholdYards].
  final bool isOffTrack;

  const ReverseGuidance({
    required this.trailYards,
    required this.next,
    required this.nextBearing,
    required this.nextYards,
    required this.offTrackYards,
    required this.isOffTrack,
  });
}

/// Bearing / distance helpers for the Back to Truck / Camp HUD.
class BackToCampMath {
  const BackToCampMath._();

  /// Further than this from the trail counts as off track.
  static const offTrackThresholdYards = 50.0;

  /// How far along the trail the "next" breadcrumb is picked, so the arrow
  /// doesn't jitter between crumbs a couple of yards apart.
  static const lookAheadYards = 35.0;

  static double distanceYards(LatLon a, LatLon b) =>
      PinDirectionsMath.distanceYards(a.lat, a.lon, b.lat, b.lon);

  static double bearing(LatLon from, LatLon to) =>
      PinDirectionsMath.bearingDegrees(from.lat, from.lon, to.lat, to.lon);

  /// Angle (0–360°) to rotate an up-pointing arrow so it points at the
  /// target: target bearing minus the direction the screen/phone faces.
  /// [facingDegrees] is the device heading (or map bearing); null = north up.
  static double arrowRotationDegrees(double bearing, double? facingDegrees) {
    final r = bearing - (facingDegrees ?? 0);
    return (r % 360 + 360) % 360;
  }

  /// Reverse guidance along [crumbs] (oldest first) back to [target], or
  /// null when there are fewer than two usable crumbs.
  static ReverseGuidance? reverseGuidance({
    required List<LatLon> crumbs,
    required LatLon current,
    required LatLon target,
  }) {
    final pts = crumbs
        .where((p) => p.lat.isFinite && p.lon.isFinite)
        .toList(growable: false);
    if (pts.length < 2) return null;

    var iNear = 0; // crumb nearest the hiker
    var tNear = 0; // crumb nearest the target
    var dNear = double.infinity;
    var dTarget = double.infinity;
    for (var i = 0; i < pts.length; i++) {
      final dc = distanceYards(current, pts[i]);
      if (dc < dNear) {
        dNear = dc;
        iNear = i;
      }
      final dt = distanceYards(target, pts[i]);
      if (dt < dTarget) {
        dTarget = dt;
        tNear = i;
      }
    }

    final step = tNear >= iNear ? 1 : -1;
    var along = 0.0;
    var nextIdx = iNear;
    var lookAheadDone = false;
    for (var i = iNear; i != tNear; i += step) {
      along += distanceYards(pts[i], pts[i + step]);
      if (!lookAheadDone) {
        nextIdx = i + step;
        if (along >= lookAheadYards) lookAheadDone = true;
      }
    }

    final offTrack = dNear > offTrackThresholdYards;
    // Off track: head back to the nearest crumb first.
    final next = offTrack ? pts[iNear] : pts[nextIdx];
    // At the target end of the trail already: point at the target itself.
    final nextPoint = (!offTrack && nextIdx == iNear && iNear == tNear)
        ? target
        : next;

    return ReverseGuidance(
      trailYards: dNear + along + dTarget,
      next: nextPoint,
      nextBearing: bearing(current, nextPoint),
      nextYards: distanceYards(current, nextPoint),
      offTrackYards: dNear,
      isOffTrack: offTrack,
    );
  }
}
