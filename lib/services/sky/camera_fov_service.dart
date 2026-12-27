import 'package:flutter/services.dart';

import 'sky_projection.dart';

/// Reads the rear camera's horizontal field of view from the platform
/// (ios/Runner/AppDelegate.swift, MainActivity.kt). Returns null when the
/// platform cannot report it; callers then use
/// [CameraFov.defaultLandscapeHorizontalFovDeg].
class CameraFovService {
  CameraFovService._();

  static const MethodChannel channel =
      MethodChannel('dev.markcwatson.atlix/camera_fov');

  static Future<double?> backCameraLandscapeHorizontalFovDeg() async {
    try {
      final v = await channel.invokeMethod<num>('backCameraFovDeg');
      if (v == null) return null;
      final d = v.toDouble();
      // Sanity range for phone cameras.
      if (d.isNaN || d < 30 || d > 140) return null;
      return d;
    } catch (_) {
      return null;
    }
  }
}
