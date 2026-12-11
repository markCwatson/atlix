import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';

import 'waypoint_share_codec.dart';

/// Listens for incoming Universal Links / App Links / `atlix://pin` links
/// and emits the waypoints they carry.
///
/// `AppLinks.uriLinkStream` delivers the launch link (cold start) as well as
/// links received while the app is running (warm resume). Links that aren't
/// waypoint share links, or that carry invalid coordinates, are ignored.
class WaypointLinkService {
  WaypointLinkService({Stream<Uri>? uriStream}) : _uriStream = uriStream;

  final Stream<Uri>? _uriStream;

  Stream<SharedWaypoint> get waypoints {
    Stream<Uri> source;
    try {
      source = _uriStream ?? AppLinks().uriLinkStream;
    } catch (e) {
      // Platforms without the plugin (e.g. unit tests) simply get no links.
      debugPrint('WaypointLinkService: app links unavailable: $e');
      return const Stream.empty();
    }
    return source
        .map(WaypointShareCodec.parse)
        .where((w) => w != null)
        .cast<SharedWaypoint>()
        .handleError((Object e) {
          debugPrint('WaypointLinkService: link stream error: $e');
        });
  }
}
