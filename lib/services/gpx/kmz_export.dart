import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../models/gpx_route.dart';
import '../../models/hike_track.dart';
import '../../models/waypoint_types.dart';
import '../../models/poi.dart';
import '../../screens/map/waypoint_pin_renderer.dart';
import '../hike_track_service.dart';
import '../poi_service.dart';
import '../waypoint_folder_service.dart';
import 'gpx_route_service.dart';
import 'kmz_writer.dart';

/// Builds and shares KMZ exports (Google Earth) of waypoints, saved hike
/// tracks and routes.
class KmzExport {
  const KmzExport._();

  static int _rgb(Color c) => c.toARGB32() & 0xFFFFFF;

  static KmzWaypoint waypoint(Poi p, {Map<String, String> folderNames = const {}}) =>
      KmzWaypoint(
        name: p.displayName,
        lat: p.latitude,
        lon: p.longitude,
        typeId: p.waypointType.id,
        typeLabel: p.waypointType.label,
        colorRgb: _rgb(p.color),
        note: p.note,
        folder: p.folderId == null ? null : folderNames[p.folderId],
        tags: p.tags,
        time: p.timestamp,
      );

  static KmzLine hike(HikeTrack t) => KmzLine(
    name: t.name,
    description:
        '${(t.totalDistanceMeters / 1000).toStringAsFixed(2)} km · '
        'climb ${t.elevationGainMeters.round()} m',
    colorRgb: 0x00B8D4,
    time: t.startTime,
    segments: [
      [
        for (final p in t.points) (p.lon, p.lat, p.altitudeMeters),
      ],
    ],
  );

  static KmzLine route(GpxRoute r) => KmzLine(
    name: r.name,
    description: r.description,
    colorRgb: r.isWalkIn ? 0xFFD600 : 0xFF6D00,
    time: r.importedAt,
    segments: [
      for (final s in r.segments)
        [for (final p in s) (p.lon, p.lat, p.elevationMeters)],
    ],
    waypoints: [
      for (final w in r.waypoints)
        KmzWaypoint(
          name: w.name ?? 'Waypoint',
          lat: w.lat,
          lon: w.lon,
          typeId: 'location',
          typeLabel: 'Waypoint',
          colorRgb: 0xEF6C00,
          note: w.description,
          time: w.time,
        ),
    ],
  );

  /// Renders the pin PNG for each waypoint type and colour used.
  static Future<Map<String, Uint8List>> renderIcons(
    Iterable<KmzWaypoint> waypoints, {
    Future<Uint8List> Function(KmzWaypoint)? render,
  }) async {
    final out = <String, Uint8List>{};
    final byKey = <String, KmzWaypoint>{};
    for (final w in waypoints) {
      byKey.putIfAbsent(w.iconKey, () => w);
    }
    for (final e in byKey.entries) {
      try {
        if (render != null) {
          out[e.key] = await render(e.value);
        } else {
          final img = await WaypointPinRenderer.render(
            WaypointTypes.byId(e.value.typeId),
            pixelRatio: 2,
            color: Color(0xFF000000 | e.value.colorRgb),
          );
          out[e.key] = img.png;
        }
      } catch (_) {
        // Fall back to a plain pin in the KML.
      }
    }
    return out;
  }


  static Future<Uint8List> build({
    required String name,
    List<KmzWaypoint> waypoints = const [],
    List<KmzLine> tracks = const [],
    List<KmzLine> routes = const [],
    Future<Uint8List> Function(KmzWaypoint)? render,
  }) async {
    final icons = await renderIcons([
      ...waypoints,
      for (final l in [...tracks, ...routes]) ...l.waypoints,
    ], render: render);
    return KmzWriter.kmz(
      name: name,
      waypoints: waypoints,
      tracks: tracks,
      routes: routes,
      iconPngs: icons,
    );
  }

  /// Everything saved on this phone: waypoints, hike tracks and routes.
  static Future<Uint8List> buildAll() async {
    final pois = await PoiService().loadAll();
    final folders = await WaypointFolderService().loadAll();
    final folderNames = {for (final f in folders) f.id: f.name};
    final hikes = await HikeTrackService().loadAll();
    final routes = await GpxRouteService().loadAll();
    return build(
      name: 'Atlix export',
      waypoints: [
        for (final p in pois) waypoint(p, folderNames: folderNames),
      ],
      tracks: [for (final h in hikes) hike(h)],
      routes: [for (final r in routes) route(r)],
    );
  }

  /// Writes [bytes] to a temp file and opens the share sheet.
  static Future<void> share(
    BuildContext context,
    String name,
    Uint8List bytes,
  ) async {
    final box = context.findRenderObject() as RenderBox?;
    final origin = box != null && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/${KmzWriter.fileNameFor(name)}');
    await file.writeAsBytes(bytes, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile(file.path, mimeType: 'application/vnd.google-earth.kmz'),
        ],
        subject: name,
        sharePositionOrigin: origin,
      ),
    );
  }
}
