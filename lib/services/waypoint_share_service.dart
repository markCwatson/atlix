import 'dart:io';
import 'dart:ui' show Rect;

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/poi.dart';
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

  /// Finds the pin's photo on disk. Handles both full paths (older pins) and
  /// paths whose app container moved after an update, by falling back to the
  /// same file name in the app's `pois/` photo folder. Returns null if the
  /// photo is gone.
  static Future<File?> resolvePhoto(String? photoPath) async {
    if (photoPath == null || photoPath.trim().isEmpty) return null;
    final direct = File(photoPath);
    if (await direct.exists()) return direct;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final name = photoPath.split(RegExp(r'[\\/]')).last;
      final local = File('${docs.path}/pois/$name');
      if (await local.exists()) return local;
    } catch (_) {
      // No documents directory (tests) — share text only.
    }
    return null;
  }
}
