import 'dart:math' as math;
import 'dart:ui';

/// A direction on the sky stored as a horizontal-frame unit vector
/// (east, north, up) plus its azimuth/altitude, computed once per sky update
/// so per-frame projection needs no trigonometry on the object's coordinates.
class SkyVec {
  final double east;
  final double north;
  final double up;
  final double azDeg;
  final double altDeg;

  const SkyVec(this.east, this.north, this.up, this.azDeg, this.altDeg);

  factory SkyVec.fromHorizontal(double azDeg, double altDeg) {
    final az = azDeg * math.pi / 180.0;
    final alt = altDeg * math.pi / 180.0;
    final c = math.cos(alt);
    return SkyVec(c * math.sin(az), c * math.cos(az), math.sin(alt), azDeg, altDeg);
  }

  bool get belowHorizon => altDeg < 0.0;
}

/// Tangent projection around a view direction, with the view basis cached per
/// frame.
///
/// In the drawn-sky mode ([gnomonic] false) this is the original stereographic
/// projection. When the camera is live the overlay sits on the camera image,
/// which is a gnomonic (rectilinear) projection, so [gnomonic] true uses
/// x = (v . right) / cosC, y = (v . up) / cosC.
///
/// [fovDeg] is the horizontal field of view across the screen width.
class SkyProjector {
  final Size size;
  final double viewAzDeg;
  final double viewAltDeg;
  final double fovDeg;

  /// True for the camera overlay (gnomonic), false for the drawn sky
  /// (stereographic).
  final bool gnomonic;

  /// Points this close to (or behind) the plane through the viewer
  /// perpendicular to the view direction are rejected in gnomonic mode,
  /// where they would project to infinity.
  static const double gnomonicMinCos = 1e-3;

  late final double _ve, _vn, _vu;
  late final double _re, _rn;
  late final double _ue, _un, _uu;
  late final double _cx, _cy, _scale;

  SkyProjector({
    required this.size,
    required this.viewAzDeg,
    required this.viewAltDeg,
    required this.fovDeg,
    this.gnomonic = false,
  }) {
    final az0 = viewAzDeg * math.pi / 180.0;
    final alt0 = viewAltDeg * math.pi / 180.0;
    final cosAlt0 = math.cos(alt0);
    final sinAlt0 = math.sin(alt0);
    final sinAz0 = math.sin(az0);
    final cosAz0 = math.cos(az0);
    _ve = cosAlt0 * sinAz0;
    _vn = cosAlt0 * cosAz0;
    _vu = sinAlt0;
    _re = cosAz0;
    _rn = -sinAz0;
    _ue = -sinAlt0 * sinAz0;
    _un = -sinAlt0 * cosAz0;
    _uu = cosAlt0;
    _cx = size.width / 2.0;
    _cy = size.height / 2.0;
    _scale = _cx / math.tan((fovDeg / 2.0) * math.pi / 180.0);
  }

  /// Cosine of the angular distance from the view centre (1 = centre).
  double cosFromCentre(SkyVec v) => v.east * _ve + v.north * _vn + v.up * _vu;

  /// Projects [v]; null when behind the viewer. When [allowOffscreen] is
  /// false, points far outside the screen are also null.
  Offset? project(SkyVec v, {bool allowOffscreen = false, double margin = 60}) {
    final cosC = cosFromCentre(v);
    final double x, y;
    if (gnomonic) {
      if (cosC <= gnomonicMinCos) return null;
      x = (v.east * _re + v.north * _rn) / cosC;
      y = (v.east * _ue + v.north * _un + v.up * _uu) / cosC;
    } else {
      // Off-screen queries (line endpoints) keep points until they are
      // behind the camera; point queries keep the original 0.05 cutoff.
      if (cosC <= (allowOffscreen ? 0.0 : 0.05)) return null;
      final k = 2.0 / (1.0 + cosC);
      x = k * (v.east * _re + v.north * _rn);
      y = k * (v.east * _ue + v.north * _un + v.up * _uu);
    }
    final sx = _cx + x * _scale;
    final sy = _cy - y * _scale;
    if (!allowOffscreen &&
        (sx < -margin ||
            sx > size.width + margin ||
            sy < -margin ||
            sy > size.height + margin)) {
      return null;
    }
    return Offset(sx, sy);
  }

  Offset? projectHorizontal(double azDeg, double altDeg,
          {bool allowOffscreen = false, double margin = 60}) =>
      project(SkyVec.fromHorizontal(azDeg, altDeg),
          allowOffscreen: allowOffscreen, margin: margin);
}

/// Field-of-view helpers for matching the sky overlay to the camera preview.
class CameraFov {
  CameraFov._();

  /// Documented fallback for the rear wide (1x) camera's horizontal field of
  /// view in the sensor's landscape orientation, used when the platform cannot
  /// report the real value. 24 mm-equivalent lenses are about 73.7 degrees
  /// across the 36 mm long side; most phones are within a few degrees of this.
  static const double defaultLandscapeHorizontalFovDeg = 73.0;

  static double _deg(double rad) => rad * 180.0 / math.pi;
  static double _rad(double deg) => deg * math.pi / 180.0;

  /// Horizontal field of view (degrees) of the part of the camera image that
  /// is visible on screen when the preview is scaled to cover [screenSize]
  /// (portrait) without distortion.
  ///
  /// [landscapeHorizontalFovDeg] is the camera's FOV along the long side of
  /// the image. [previewSize] is the camera plugin preview size (landscape
  /// sensor dimensions, width >= height).
  static double visibleHorizontalFovDeg({
    required double landscapeHorizontalFovDeg,
    required Size previewSize,
    required Size screenSize,
  }) {
    final longSide = math.max(previewSize.width, previewSize.height);
    final shortSide = math.min(previewSize.width, previewSize.height);
    if (longSide <= 0 || shortSide <= 0 || screenSize.width <= 0 || screenSize.height <= 0) {
      return landscapeHorizontalFovDeg;
    }
    // Portrait: screen width spans the image's short side.
    final portraitImageAspect = shortSide / longSide; // width / height
    final imageHFov = 2.0 *
        _deg(math.atan(
            math.tan(_rad(landscapeHorizontalFovDeg) / 2.0) * shortSide / longSide));
    final screenAspect = screenSize.width / screenSize.height;
    if (portraitImageAspect > screenAspect) {
      // Image is wider than the screen: fit height, crop left and right.
      final visibleFraction = screenAspect / portraitImageAspect;
      return 2.0 * _deg(math.atan(math.tan(_rad(imageHFov) / 2.0) * visibleFraction));
    }
    // Image is taller than the screen: fit width, crop top and bottom.
    return imageHFov;
  }

  /// Size of the portrait camera image when scaled to cover [screenSize].
  static Size coverSize({required Size previewSize, required Size screenSize}) {
    final longSide = math.max(previewSize.width, previewSize.height);
    final shortSide = math.min(previewSize.width, previewSize.height);
    if (longSide <= 0 || shortSide <= 0) return screenSize;
    final aspect = shortSide / longSide;
    final screenAspect = screenSize.width / screenSize.height;
    if (aspect > screenAspect) {
      return Size(screenSize.height * aspect, screenSize.height);
    }
    return Size(screenSize.width, screenSize.width / aspect);
  }
}
