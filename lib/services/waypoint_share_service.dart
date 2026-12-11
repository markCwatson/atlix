import 'dart:io';
import 'dart:ui' show Rect;

import 'package:share_plus/share_plus.dart';

import '../models/poi.dart';
import 'saved_photo_store.dart';
import 'waypoint_share_codec.dart';

/// Opens the native share sheet for a saved waypoint: the message text with
/// the `markcwatson.dev/atlix/pin` link, plus the pin's photo when we still
/// have a readable copy of it.
class WaypointShareService {
  const WaypointShareService();

  Future<ShareResult> share(Poi poi, {Rect? origin}) async {
    final text = WaypointShareCodec.shareMessageForPoi(poi);
    final photo = await resolvePhoto(poi.photoPath);
    final params = ShareParams(
      text: text,
      subject: poi.displayName,
      files: photo == null ? null : [XFile(photo.path)],
      sharePositionOrigin: origin,
    );
    try {
      return await SharePlus.instance.share(params);
    } catch (_) {
      if (photo == null) rethrow;
      // Some targets reject attachments; fall back to the text and link.
      return SharePlus.instance.share(
        ShareParams(
          text: text,
          subject: poi.displayName,
          sharePositionOrigin: origin,
        ),
      );
    }
  }

  /// Finds the pin's photo on disk via [SavedPhotoStore.waypoints]: the
  /// stored file name under `Documents/waypoint_photos/` (or a legacy `pois/`
  /// copy), then an old full path that still exists. Returns null if the
  /// photo is gone.
  static Future<File?> resolvePhoto(
    String? photoPath, {
    SavedPhotoStore? store,
  }) async {
    if (photoPath == null || photoPath.trim().isEmpty) return null;
    try {
      final found = await (store ?? SavedPhotoStore.waypoints).find(photoPath);
      if (found != null) return found;
    } catch (_) {
      // No documents directory (tests) — try the raw path below.
    }
    if (!SavedPhotoStore.isRelative(photoPath)) {
      final direct = File(photoPath);
      if (await direct.exists()) return direct;
    }
    return null;
  }
}
