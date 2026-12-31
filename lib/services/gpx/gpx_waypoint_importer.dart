import 'package:uuid/uuid.dart';

import '../../models/gpx_route.dart';
import '../../models/poi.dart';
import '../../models/waypoint_colors.dart';
import '../../models/waypoint_folder.dart';
import '../../models/waypoint_types.dart';
import '../poi_service.dart';
import '../waypoint_folder_service.dart';
import 'gpx_parser.dart';

/// Summary of importing a GPX file (onX Hunt, HuntStand, or standard GPX).
class GpxImportSummary {
  final int waypointsImported;
  final int waypointsSkippedDuplicates;
  final int routesImported;
  final String? folderName;

  const GpxImportSummary({
    required this.waypointsImported,
    required this.waypointsSkippedDuplicates,
    required this.routesImported,
    this.folderName,
  });

  String describe() {
    final parts = <String>[];
    if (waypointsImported > 0) {
      parts.add(
        '$waypointsImported waypoint${waypointsImported == 1 ? '' : 's'}',
      );
    }
    if (routesImported > 0) {
      parts.add('$routesImported route${routesImported == 1 ? '' : 's'}');
    }
    if (parts.isEmpty) {
      return waypointsSkippedDuplicates > 0
          ? 'All $waypointsSkippedDuplicates waypoint${waypointsSkippedDuplicates == 1 ? '' : 's'} already exist.'
          : 'Nothing new to import.';
    }
    final base = 'Imported ${parts.join(' and ')}';
    return (folderName != null && folderName!.isNotEmpty && waypointsImported > 0)
        ? '$base into "$folderName"'
        : base;
  }
}

/// Imports GPX waypoints and routes exported from onX Hunt, HuntStand, or
/// standard GPX tools into Atlix (works 100% offline).
class GpxWaypointImporter {
  static const _uuid = Uuid();

  const GpxWaypointImporter._();

  /// Maps an onX Hunt / HuntStand / Garmin symbol string to an Atlix
  /// [WaypointTypes] id.
  static String mapSymbolToTypeId(String? rawSymbol, {String? name}) {
    final candidates = [
      if (rawSymbol != null && rawSymbol.trim().isNotEmpty) rawSymbol.trim(),
      if (name != null && name.trim().isNotEmpty) name.trim(),
    ];
    for (final raw in candidates) {
      final lower = raw.toLowerCase();
      // High-frequency hunting aliases from onX Hunt & HuntStand
      if (lower.contains('tree stand') ||
          lower.contains('treestand') ||
          lower.contains('ladder stand') ||
          lower.contains('hang-on') ||
          lower.contains('climber')) {
        if (WaypointTypes.isKnown('tree_stand')) return 'tree_stand';
      }
      if (lower.contains('ground blind') ||
          lower.contains('box blind') ||
          lower.contains('blind')) {
        if (WaypointTypes.isKnown('ground_blind')) return 'ground_blind';
      }
      if (lower.contains('trail cam') ||
          lower.contains('trail camera') ||
          lower.contains('camera')) {
        if (WaypointTypes.isKnown('trail_camera')) return 'trail_camera';
        if (WaypointTypes.isKnown('trail_cam')) return 'trail_cam';
      }
      if (lower.contains('parking') || lower.contains('truck') || lower.contains('trailhead')) {
        if (WaypointTypes.isKnown('parking')) return 'parking';
        if (WaypointTypes.isKnown('truck')) return 'truck';
      }
      if (lower.contains('camp')) {
        if (WaypointTypes.isKnown('camp')) return 'camp';
        if (WaypointTypes.isKnown('campsite')) return 'campsite';
      }
      if (lower.contains('food plot')) {
        if (WaypointTypes.isKnown('food_plot')) return 'food_plot';
      }
      if (lower.contains('water') || lower.contains('creek') || lower.contains('spring')) {
        if (WaypointTypes.isKnown('water')) return 'water';
        if (WaypointTypes.isKnown('water_source')) return 'water_source';
      }
      if (lower.contains('scrape')) {
        if (WaypointTypes.isKnown('scrape')) return 'scrape';
      }
      if (lower.contains('rub')) {
        if (WaypointTypes.isKnown('rub')) return 'rub';
      }
      if (lower.contains('bedding') || lower.contains('bed')) {
        if (WaypointTypes.isKnown('bedding')) return 'bedding';
      }
      if (lower.contains('blood')) {
        if (WaypointTypes.isKnown('blood')) return 'blood';
      }
      if (lower.contains('feeder')) {
        if (WaypointTypes.isKnown('feeder')) return 'feeder';
      }
      if (lower.contains('gate') || lower.contains('access')) {
        if (WaypointTypes.isKnown('gate')) return 'gate';
      }

      // Direct match against Atlix's own WaypointTypes catalogue
      if (rawSymbol != null && raw == rawSymbol.trim()) {
        for (final t in WaypointTypes.all) {
          if (t.id == lower || t.label.toLowerCase() == lower) {
            return t.id;
          }
        }
      }
    }
    return WaypointTypes.defaultId;
  }

  /// Imports [bundle] into [poiService], [folderService], and (when provided)
  /// saves routes through [saveRoute].
  static Future<GpxImportSummary> importBundle(
    GpxImportBundle bundle, {
    required PoiService poiService,
    required WaypointFolderService folderService,
    Future<void> Function(GpxRoute route)? saveRoute,
    String? targetFolderName,
    DateTime? now,
  }) async {
    final ts = now ?? DateTime.now();
    var routesCount = 0;
    if (saveRoute != null) {
      for (final r in bundle.routes) {
        await saveRoute(r);
        routesCount++;
      }
    }

    if (bundle.waypoints.isEmpty) {
      return GpxImportSummary(
        waypointsImported: 0,
        waypointsSkippedDuplicates: 0,
        routesImported: routesCount,
      );
    }

    final existingPois = await poiService.loadAll();
    final existingFolders = await folderService.loadAll();
    final folderByLower = <String, WaypointFolder>{
      for (final f in existingFolders) f.name.toLowerCase(): f,
    };

    Future<String> ensureFolder(String name) async {
      final clean = name.trim();
      final key = clean.toLowerCase();
      final existing = folderByLower[key];
      if (existing != null) return existing.id;
      final created = WaypointFolder(
        id: _uuid.v4(),
        name: clean,
        createdAt: ts,
      );
      await folderService.save(created);
      folderByLower[key] = created;
      return created.id;
    }

    final defaultFolderName =
        (targetFolderName != null && targetFolderName.trim().isNotEmpty)
        ? targetFolderName.trim()
        : bundle.name;
    String? defaultFolderId;

    var imported = 0;
    var skipped = 0;
    String? primaryFolderName;

    for (final w in bundle.waypoints) {
      final wName = w.name?.trim();
      final isDup = existingPois.any(
        (p) =>
            (p.latitude - w.lat).abs() < 1e-5 &&
            (p.longitude - w.lon).abs() < 1e-5 &&
            (p.name?.trim().toLowerCase() ?? '') ==
                (wName?.toLowerCase() ?? ''),
      );
      if (isDup) {
        skipped++;
        continue;
      }

      String? folderId;
      if (w.folderName != null && w.folderName!.trim().isNotEmpty) {
        folderId = await ensureFolder(w.folderName!);
        primaryFolderName ??= w.folderName!.trim();
      } else {
        defaultFolderId ??= await ensureFolder(defaultFolderName);
        folderId = defaultFolderId;
        primaryFolderName ??= defaultFolderName;
      }

      final poi = Poi(
        id: _uuid.v4(),
        typeId: mapSymbolToTypeId(w.symbol, name: wName),
        name: (wName != null && wName.isNotEmpty) ? wName : null,
        latitude: w.lat,
        longitude: w.lon,
        note: w.notes,
        colorHex: WaypointColors.normalize(w.colorHex),
        timestamp: w.time ?? ts,
        folderId: folderId,
      );
      await poiService.save(poi);
      existingPois.add(poi);
      imported++;
    }

    return GpxImportSummary(
      waypointsImported: imported,
      waypointsSkippedDuplicates: skipped,
      routesImported: routesCount,
      folderName: primaryFolderName,
    );
  }
}
