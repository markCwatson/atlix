import 'dart:io';

import 'package:atlix/models/gpx_route.dart';
import 'package:atlix/models/hunting_spot.dart';
import 'package:atlix/models/poi.dart';
import 'package:atlix/services/backup/backup_container.dart';
import 'package:atlix/services/backup/backup_service.dart';
import 'package:atlix/services/backup/share_data.dart';
import 'package:atlix/services/gpx/gpx_route_service.dart';
import 'package:atlix/services/hunting_spot_service.dart';
import 'package:atlix/services/poi_service.dart';
import 'package:atlix/services/saved_photo_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

const _pass = 'correct horse battery staple';
const _app = BackupAppInfo(version: '1.0.29', build: '65', platform: 'ios');
const _fastKdf = BackupKdfParams(memoryKiB: 64, iterations: 1, parallelism: 1);

GpxRoute _makeWalkIn(String id, {String? targetPoiId}) => GpxRoute(
  id: id,
  name: 'Walk-in $id',
  segments: const [
    [
      GpxPoint(lat: 44.6500, lon: -63.5700),
      GpxPoint(lat: 44.6520, lon: -63.5680),
    ],
  ],
  waypoints: const [],
  importedAt: DateTime.utc(2026, 10, 1),
  isWalkIn: true,
  targetPoiId: targetPoiId,
);

Poi _makePoi(
  String id,
  String typeId, {
  String? name,
  List<String> goodWinds = const [],
}) => Poi(
  id: id,
  typeId: typeId,
  name: name ?? 'Pin $id',
  latitude: 44.651,
  longitude: -63.569,
  timestamp: DateTime.utc(2026, 10, 1),
  goodWinds: goodWinds,
);

void main() {
  late Directory hiveDir;

  setUp(() async {
    hiveDir = Directory.systemTemp.createTempSync('atlix_spot_test_');
    Hive.init(hiveDir.path);
  });

  tearDown(() async {
    await Hive.close();
    if (hiveDir.existsSync()) hiveDir.deleteSync(recursive: true);
  });

  group('HuntingSpot model', () {
    test('JSON round-trip preserves all fields and normalizes linkedPoiIds', () {
      final spot = HuntingSpot(
        id: 'spot_1',
        standPoiId: 'stand_1',
        name: 'Oak Ridge',
        parkingPoiId: 'park_1',
        walkInRouteId: 'route_1',
        linkedPoiIds: const ['cam_1', 'stand_1', 'cam_1', '  ', 'scrape_1'],
        measurements: [
          SpotMeasurement(
            id: 'm1',
            label: 'To food plot',
            points: const [
              SpotPoint(lat: 44.65, lon: -63.57, elevationMeters: 120),
              SpotPoint(lat: 44.651, lon: -63.569, elevationMeters: 125),
            ],
            totalMeters: 138.4,
            bearingDeg: 42.5,
            createdAt: DateTime.utc(2026, 10, 2),
          ),
        ],
        ballisticSolutions: [
          SpotBallisticSolution(
            id: 'b1',
            label: 'Ridge crossing',
            rifleName: '.308 Win 168gr',
            profileId: 'local_rifle_1',
            rangeYards: 225,
            shotAngleDeg: -4.5,
            dropInches: -4.8,
            dropMoa: 2.04,
            dropClicks: 8,
            windDriftInches: 3.1,
            windDriftMoa: 1.32,
            windDriftClicks: 5,
            headwindMph: 2.0,
            crosswindMph: 8.5,
            velocityAtTargetFps: 2340,
            energyAtTargetFtLbs: 2042,
            timeOfFlightSec: 0.28,
            shooterLat: 44.65,
            shooterLon: -63.57,
            targetLat: 44.652,
            targetLon: -63.568,
            createdAt: DateTime.utc(2026, 10, 3),
          ),
        ],
        visibility: HuntingSpotVisibility.allOn.copyWith(showParking: false),
        createdAt: DateTime.utc(2026, 10, 1),
        updatedAt: DateTime.utc(2026, 10, 3),
      );

      expect(spot.linkedPoiIds, ['cam_1', 'scrape_1']);
      expect(spot.visibility.allVisible, isFalse);
      expect(spot.visibility.anyVisible, isTrue);
      expect(HuntingSpotVisibility.allOn.allVisible, isTrue);
      expect(HuntingSpotVisibility.allOff.anyVisible, isFalse);

      final roundTrip = HuntingSpot.fromJson(spot.toJson());
      expect(roundTrip, spot);
      expect(roundTrip.ballisticSolutions.single.hasMapCoordinates, isTrue);
    });
  });

  group('HuntingSpotService', () {
    test('migrateExistingStands creates spots for stands, links routes, and is idempotent', () async {
      final svc = HuntingSpotService(boxPrefix: 'mig_');
      final pois = [
        _makePoi('s1', 'tree_stand', name: 'North Oak', goodWinds: ['NW', 'W']),
        _makePoi('s2', 'blind', name: 'Field Blind'),
        _makePoi('s3', 'coyote_stand', name: 'Pasture Call'),
        _makePoi('p1', 'parking', name: 'Gate'),
        _makePoi('t1', 'track', name: 'Buck Track'),
      ];
      final routes = [_makeWalkIn('r1', targetPoiId: 's1')];

      final created1 = await svc.migrateExistingStands(
        pois: pois,
        routes: routes,
      );
      expect(created1, 3);

      final spots = await svc.loadAll();
      expect(spots.length, 3);
      final s1Spot = await svc.getByStandPoiId('s1');
      expect(s1Spot, isNotNull);
      expect(s1Spot!.id, HuntingSpot.migratedIdFor('s1'));
      expect(s1Spot.walkInRouteId, 'r1');

      // Re-running migration is a no-op.
      final created2 = await svc.migrateExistingStands(
        pois: pois,
        routes: routes,
      );
      expect(created2, 0);
      expect((await svc.loadAll()).length, 3);
    });

    test('mutators and pruning work cleanly', () async {
      final svc = HuntingSpotService(boxPrefix: 'mut_');
      final stand = _makePoi('stand_a', 'tree_stand');
      final spot = (await svc.ensureSpotForStand(stand))!;

      await svc.setParkingPoi(spot.id, 'park_a');
      await svc.setWalkInRoute(spot.id, 'route_a');
      await svc.linkPoi(spot.id, 'cam_a');
      await svc.linkPoi(spot.id, 'scrape_a');
      await svc.linkPoi(spot.id, 'stand_a'); // ignored (self)

      final m = SpotMeasurement(
        id: 'm_1',
        points: const [
          SpotPoint(lat: 44.65, lon: -63.57),
          SpotPoint(lat: 44.651, lon: -63.57),
        ],
        totalMeters: 111.2,
        createdAt: DateTime.utc(2026, 10, 5),
      );
      await svc.addMeasurement(spot.id, m);

      final b = SpotBallisticSolution(
        id: 'b_1',
        rifleName: '6.5 CM',
        rangeYards: 300,
        shotAngleDeg: 0,
        dropInches: -11.2,
        dropMoa: 3.6,
        dropClicks: 14,
        windDriftInches: 5.4,
        windDriftMoa: 1.7,
        windDriftClicks: 7,
        createdAt: DateTime.utc(2026, 10, 5),
      );
      await svc.addBallisticSolution(spot.id, b);
      await svc.updateVisibility(spot.id, HuntingSpotVisibility.allOff);

      var loaded = (await svc.getById(spot.id))!;
      expect(loaded.parkingPoiId, 'park_a');
      expect(loaded.walkInRouteId, 'route_a');
      expect(loaded.linkedPoiIds, ['cam_a', 'scrape_a']);
      expect(loaded.measurements.length, 1);
      expect(loaded.ballisticSolutions.length, 1);
      expect(loaded.visibility, HuntingSpotVisibility.allOff);

      // Prune parking, linked POI, and route.
      await svc.pruneDeletedPoi('park_a');
      await svc.pruneDeletedPoi('cam_a');
      await svc.pruneDeletedRoute('route_a');
      loaded = (await svc.getById(spot.id))!;
      expect(loaded.parkingPoiId, isNull);
      expect(loaded.walkInRouteId, isNull);
      expect(loaded.linkedPoiIds, ['scrape_a']);

      // Prune stand POI deletes the spot.
      await svc.pruneDeletedPoi('stand_a');
      expect(await svc.getById(spot.id), isNull);
    });
  });

  group('Backup and .atlix sharing', () {
    BackupService makeService(Directory root) {
      final docs = Directory('${root.path}/Documents')
        ..createSync(recursive: true);
      final tmp = Directory('${root.path}/tmp')..createSync(recursive: true);
      final support = Directory('${root.path}/support')..createSync(recursive: true);
      final wps = SavedPhotoStore(
        documentsDir: () async => docs,
        tempDir: () async => tmp,
        folder: SavedPhotoStore.waypointFolderName,
        legacy: SavedPhotoStore.waypointLegacyFolders,
      );
      final ids = SavedPhotoStore(
        documentsDir: () async => docs,
        tempDir: () async => tmp,
      );
      return BackupService(
        photos: ids,
        waypointPhotos: wps,
        tempDir: () async => tmp,
        supportDir: () async => support,
        kdf: _fastKdf,
      );
    }

    test('sharing a hunting spot bundles all linked assets and remaps colliding IDs', () async {
      final devA = Directory.systemTemp.createTempSync('atlix_spot_a_');
      final devB = Directory.systemTemp.createTempSync('atlix_spot_b_');
      addTearDown(() async {
        await Hive.close();
        if (devA.existsSync()) devA.deleteSync(recursive: true);
        if (devB.existsSync()) devB.deleteSync(recursive: true);
      });

      // Device A creates a full hunting spot.
      await Hive.close();
      Hive.init('${devA.path}/hive');
      final svcA = makeService(devA);
      final poiSvcA = PoiService();
      await poiSvcA.save(_makePoi('stand_1', 'tree_stand', name: 'Oak Stand', goodWinds: ['NW', 'W']));
      await poiSvcA.save(_makePoi('park_1', 'parking', name: 'Pullout'));
      await poiSvcA.save(_makePoi('cam_1', 'trail_cam', name: 'South Cam'));
      await poiSvcA.save(_makePoi('unrelated_1', 'water_source', name: 'Creek'));
      final routeSvcA = GpxRouteService();
      await routeSvcA.save(_makeWalkIn('route_1', targetPoiId: 'stand_1'));

      final spotSvc = HuntingSpotService.instance;
      final spot = HuntingSpot(
        id: 'spot_stand_1',
        standPoiId: 'stand_1',
        name: 'Oak Ridge Spot',
        parkingPoiId: 'park_1',
        walkInRouteId: 'route_1',
        linkedPoiIds: const ['cam_1'],
        measurements: [
          SpotMeasurement(
            id: 'm1',
            label: 'Shooting lane',
            points: const [
              SpotPoint(lat: 44.651, lon: -63.569),
              SpotPoint(lat: 44.652, lon: -63.568),
            ],
            totalMeters: 140,
            createdAt: DateTime.utc(2026, 10, 1),
          ),
        ],
        ballisticSolutions: [
          SpotBallisticSolution(
            id: 'b1',
            rifleName: '.308 Win',
            profileId: 'private_rifle_id',
            rangeYards: 180,
            shotAngleDeg: 0,
            dropInches: -2.1,
            dropMoa: 1.1,
            dropClicks: 4,
            windDriftInches: 1.4,
            windDriftMoa: 0.7,
            windDriftClicks: 3,
            createdAt: DateTime.utc(2026, 10, 1),
          ),
        ],
        visibility: HuntingSpotVisibility.allOff,
        createdAt: DateTime.utc(2026, 10, 1),
        updatedAt: DateTime.utc(2026, 10, 2),
      );
      await spotSvc.save(spot);

      final shareFile = await svcA.export(
        share: ShareSelection.of('hunting_spots', [spot.id]),
        passphrase: _pass,
        app: _app,
        includePhotos: false,
      );

      // Device B already has a DIFFERENT pin with id 'stand_1' (collision!).
      await Hive.close();
      Hive.init('${devB.path}/hive');
      final svcB = makeService(devB);
      final poiSvcB = PoiService();
      await poiSvcB.save(_makePoi('stand_1', 'campsite', name: 'My Own Camp'));

      final session = await svcB.open(shareFile, _pass);
      expect(session.isShare, isTrue);
      final result = await svcB.importShare(session);
      await session.dispose();

      expect(result.added['hunting_spots'], 1);
      expect(result.added['waypoints'], 3); // stand, parking, cam (NOT unrelated_1)
      expect(result.added['gpx_routes'], 1);

      final poisB = await poiSvcB.loadAll();
      expect(poisB.length, 4);
      // Original pin untouched.
      expect(poisB.firstWhere((p) => p.id == 'stand_1').name, 'My Own Camp');

      final importedSpot = (await HuntingSpotService.instance.loadAll()).single;
      expect(importedSpot.name, 'Oak Ridge Spot');
      // Stand ID was remapped to avoid colliding with Device B's 'stand_1'.
      expect(importedSpot.standPoiId, isNot('stand_1'));
      final importedStand = poisB.firstWhere((p) => p.id == importedSpot.standPoiId);
      expect(importedStand.name, 'Oak Stand');
      expect(importedStand.goodWinds, ['NW', 'W']);
      expect(importedSpot.parkingPoiId, 'park_1');
      expect(importedSpot.walkInRouteId, 'route_1');
      expect(importedSpot.linkedPoiIds, ['cam_1']);
      expect(importedSpot.measurements.length, 1);
      expect(importedSpot.ballisticSolutions.length, 1);
      // Local-only fields stripped on share.
      expect(importedSpot.ballisticSolutions.single.profileId, isNull);
      expect(importedSpot.ballisticSolutions.single.rifleName, '.308 Win');
      expect(importedSpot.visibility, HuntingSpotVisibility.allOn);

      // Re-importing the exact same share skips everything as duplicates.
      final session2 = await svcB.open(shareFile, _pass);
      final result2 = await svcB.importShare(session2);
      await session2.dispose();
      expect(result2.added['hunting_spots'], 0);
      expect(result2.skipped['hunting_spots'], 1);
    });
  });
}
