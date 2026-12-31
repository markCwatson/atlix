import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:atlix/models/gpx_route.dart';
import 'package:atlix/models/poi.dart';
import 'package:atlix/models/waypoint_folder.dart';
import 'package:atlix/services/backup/share_data.dart';
import 'package:atlix/services/gpx/gpx_parser.dart';
import 'package:atlix/services/gpx/gpx_waypoint_importer.dart';
import 'package:atlix/services/gpx/walk_in_route_planner.dart';
import 'package:atlix/services/poi_service.dart';
import 'package:atlix/services/saved_photo_store.dart';
import 'package:atlix/services/waypoint_folder_service.dart';

const _onxWaypointOnlyGpx = '''<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="onX Hunt" xmlns="http://www.topografix.com/GPX/1/1" xmlns:onx="https://www.onxmaps.com">
  <metadata><name>North 40 Stands</name></metadata>
  <wpt lat="44.6512" lon="-63.5740">
    <name>Oak Ridge Stand</name>
    <cmt>Best on NW wind before daylight</cmt>
    <sym>Treestand</sym>
    <extensions>
      <onx:icon>Tree Stand</onx:icon>
      <onx:color>rgba(46,125,50,1)</onx:color>
    </extensions>
  </wpt>
  <wpt lat="44.6525" lon="-63.5718">
    <name>Creek Cam</name>
    <desc>Cell cam on pinch point</desc>
    <sym>Trail Camera</sym>
    <extensions>
      <onx:color>#2962FF</onx:color>
    </extensions>
  </wpt>
</gpx>''';

const _huntStandMixedGpx = '''<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="HuntStand" xmlns="http://www.topografix.com/GPX/1/1" xmlns:gpxx="http://www.garmin.com/xmlschemas/GpxExtensions/v3">
  <wpt lat="44.6440" lon="-63.5801">
    <name>Alder Box Blind</name>
    <desc>Heated blind</desc>
    <cmt>South wind only</cmt>
    <sym>Box Blind</sym>
    <extensions>
      <gpxx:WaypointExtension>
        <gpxx:Categories><gpxx:Category>South Lease</gpxx:Category></gpxx:Categories>
      </gpxx:WaypointExtension>
    </extensions>
  </wpt>
  <trk>
    <name>Morning Walk-In</name>
    <trkseg>
      <trkpt lat="44.6400" lon="-63.5820"><ele>40</ele></trkpt>
      <trkpt lat="44.6440" lon="-63.5801"><ele>65</ele></trkpt>
    </trkseg>
  </trk>
  <trk>
    <name>Evening Exit</name>
    <trkseg>
      <trkpt lat="44.6440" lon="-63.5801"><ele>65</ele></trkpt>
      <trkpt lat="44.6410" lon="-63.5850"><ele>42</ele></trkpt>
    </trkseg>
  </trk>
</gpx>''';

void main() {
  late Directory tmpDir;
  late PoiService poiService;
  late WaypointFolderService folderService;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('atlix_gpx_import_');
    Hive.init(tmpDir.path);
    poiService = PoiService(
      photos: SavedPhotoStore(
        folder: 'waypoints',
        documentsDir: () async => tmpDir,
      ),
    );
    folderService = WaypointFolderService();
  });

  tearDown(() async {
    await Hive.close();
    if (await tmpDir.exists()) {
      await tmpDir.delete(recursive: true);
    }
  });

  group('onX Hunt & HuntStand GPX import', () {
    test('imports onX Hunt waypoint-only GPX with notes, icons, and rgba/hex colors', () async {
      final bundle = GpxParser.parseBundle(_onxWaypointOnlyGpx);
      expect(bundle.name, 'North 40 Stands');
      expect(bundle.routes, isEmpty);
      expect(bundle.waypoints.length, 2);
      expect(bundle.waypoints.first.colorHex, '#2E7D32');
      expect(bundle.waypoints.first.notes, 'Best on NW wind before daylight');

      final summary = await GpxWaypointImporter.importBundle(
        bundle,
        poiService: poiService,
        folderService: folderService,
      );
      expect(summary.waypointsImported, 2);
      expect(summary.waypointsSkippedDuplicates, 0);
      expect(summary.folderName, 'North 40 Stands');

      final pois = await poiService.loadAll();
      expect(pois.length, 2);
      final stand = pois.firstWhere((p) => p.name == 'Oak Ridge Stand');
      expect(stand.typeId, 'tree_stand');
      expect(stand.colorHex, '#2E7D32');
      expect(stand.note, 'Best on NW wind before daylight');

      // Re-importing the same GPX file skips duplicates cleanly
      final second = await GpxWaypointImporter.importBundle(
        bundle,
        poiService: poiService,
        folderService: folderService,
      );
      expect(second.waypointsImported, 0);
      expect(second.waypointsSkippedDuplicates, 2);
    });

    test('imports HuntStand mixed GPX with multiple tracks, notes, and category folder', () async {
      final bundle = GpxParser.parseBundle(
        _huntStandMixedGpx,
        fallbackName: 'HuntStand Export',
      );
      expect(bundle.routes.length, 2);
      expect(bundle.routes.map((r) => r.name), ['Morning Walk-In', 'Evening Exit']);
      expect(bundle.waypoints.length, 1);
      expect(bundle.waypoints.first.folderName, 'South Lease');
      expect(bundle.waypoints.first.notes, 'Heated blind\nSouth wind only');

      final savedRoutes = <GpxRoute>[];
      final summary = await GpxWaypointImporter.importBundle(
        bundle,
        poiService: poiService,
        folderService: folderService,
        saveRoute: (r) async => savedRoutes.add(r),
      );
      expect(summary.waypointsImported, 1);
      expect(summary.routesImported, 2);
      expect(savedRoutes.length, 2);
      final folders = await folderService.loadAll();
      expect(folders.map((f) => f.name), ['South Lease']);
    });
  });

  group('Group .atlix sharing dependency expansion', () {
    test('sharing a hunting folder includes its stands AND their linked walk-in routes', () {
      final folder = WaypointFolder(
        id: 'f-lease',
        name: 'North 40',
        createdAt: DateTime(2026, 12, 30),
      );
      final stand = Poi(
        id: 'stand-1',
        typeId: 'tree_stand',
        name: 'Oak Ridge Stand',
        latitude: 44.66,
        longitude: -63.57,
        timestamp: DateTime(2026, 12, 30),
        folderId: 'f-lease',
      );
      final walkIn = WalkInRoutePlanner.toStandRoute(
        stand: stand,
        id: 'walk-1',
        points: const [
          GpxPoint(lat: 44.65, lon: -63.57),
          GpxPoint(lat: 44.66, lon: -63.57),
        ],
      );
      final unrelatedRoute = GpxRoute(
        id: 'other-route',
        name: 'Other',
        segments: const [
          [GpxPoint(lat: 44.1, lon: -63.1), GpxPoint(lat: 44.2, lon: -63.2)],
        ],
        importedAt: DateTime(2026, 12, 30),
      );

      final out = collectShareRecords(
        {
          'waypoint_folders': [folder.toJson()],
          'waypoints': [stand.toJson()],
          'gpx_routes': [
            ShareDomains.wrap('gpx_routes', walkIn.id, walkIn.toJson()),
            ShareDomains.wrap(
              'gpx_routes',
              unrelatedRoute.id,
              unrelatedRoute.toJson(),
            ),
          ],
        },
        ShareSelection.of('waypoint_folders', ['f-lease']),
      );

      expect(out['waypoint_folders']?.length, 1);
      expect(out['waypoints']?.length, 1);
      expect(out['gpx_routes']?.length, 1);
      expect(ShareDomains.idOf('gpx_routes', out['gpx_routes']!.first), 'walk-1');
    });
  });
}
