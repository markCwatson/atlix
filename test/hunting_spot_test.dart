import 'dart:convert';

import 'package:atlix/models/waypoint_folder.dart';
import 'package:atlix/services/backup/backup_validation.dart';
import 'package:atlix/services/waypoint_folder_service.dart';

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
    test(
      'JSON round-trip preserves all fields and normalizes linkedPoiIds',
      () {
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
      },
    );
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
      final support = Directory('${root.path}/support')
        ..createSync(recursive: true);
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
      await poiSvcA.save(
        _makePoi(
          'stand_1',
          'tree_stand',
          name: 'Oak Stand',
          goodWinds: ['NW', 'W'],
        ),
      );
      await poiSvcA.save(_makePoi('park_1', 'parking', name: 'Pullout'));
      await poiSvcA.save(_makePoi('cam_1', 'trail_cam', name: 'South Cam'));
      await poiSvcA.save(
        _makePoi('unrelated_1', 'water_source', name: 'Creek'),
      );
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
      expect(
        result.added['waypoints'],
        3,
      ); // stand, parking, cam (NOT unrelated_1)
      expect(result.added['gpx_routes'], 1);

      final poisB = await poiSvcB.loadAll();
      expect(poisB.length, 4);
      // Original pin untouched.
      expect(poisB.firstWhere((p) => p.id == 'stand_1').name, 'My Own Camp');

      final importedSpot = (await HuntingSpotService.instance.loadAll()).single;
      expect(importedSpot.name, 'Oak Ridge Spot');
      // Stand ID was remapped to avoid colliding with Device B's 'stand_1'.
      expect(importedSpot.standPoiId, isNot('stand_1'));
      final importedStand = poisB.firstWhere(
        (p) => p.id == importedSpot.standPoiId,
      );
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

  group('Review regressions', () {
    final t0 = DateTime.utc(2026, 10, 1);

    BackupService backups(Directory root) {
      Directory dir(String name) =>
          Directory('${root.path}/$name')..createSync(recursive: true);
      final docs = dir('Documents'), tmp = dir('tmp'), support = dir('support');
      return BackupService(
        photos: SavedPhotoStore(
          documentsDir: () async => docs,
          tempDir: () async => tmp,
        ),
        waypointPhotos: SavedPhotoStore(
          documentsDir: () async => docs,
          tempDir: () async => tmp,
          folder: SavedPhotoStore.waypointFolderName,
          legacy: SavedPhotoStore.waypointLegacyFolders,
        ),
        tempDir: () async => tmp,
        supportDir: () async => support,
        kdf: _fastKdf,
      );
    }

    HuntingSpot spot(
      String id,
      String stand, {
      String? parking,
      String? route,
      List<String> links = const [],
      List<SpotMeasurement> measurements = const [],
    }) => HuntingSpot(
      id: id,
      standPoiId: stand,
      parkingPoiId: parking,
      walkInRouteId: route,
      linkedPoiIds: links,
      measurements: measurements,
      createdAt: t0,
      updatedAt: t0,
    );

    SpotMeasurement measurement(String id, double meters) => SpotMeasurement(
      id: id,
      points: const [
        SpotPoint(lat: 44.65, lon: -63.57),
        SpotPoint(lat: 44.66, lon: -63.57),
      ],
      totalMeters: meters,
      createdAt: t0,
    );

    test(
      'sync reads saved routes and chooses a walk-in route deterministically',
      () async {
        await PoiService().save(_makePoi('s', 'tree_stand'));
        final routes = GpxRouteService();
        await routes.save(
          _makeWalkIn(
            'other',
            targetPoiId: 's',
          ).copyWith(isWalkIn: false, importedAt: DateTime.utc(2026, 10, 5)),
        );
        await routes.save(_makeWalkIn('b', targetPoiId: 's'));
        await routes.save(_makeWalkIn('a', targetPoiId: 's'));

        final svc = HuntingSpotService.instance;
        expect(await svc.syncFromStorage(), 1);
        expect((await svc.getByStandPoiId('s'))!.walkInRouteId, 'a');
        expect(await svc.syncFromStorage(), 0);
        expect((await routes.loadAll()).length, 3);
      },
    );

    test('cleared walk-in route stays cleared after migration', () async {
      final stand = _makePoi('s', 'tree_stand');
      await PoiService().save(stand);
      await GpxRouteService().save(_makeWalkIn('r', targetPoiId: 's'));
      final svc = HuntingSpotService.instance;
      await svc.syncFromStorage();
      final s = (await svc.getByStandPoiId('s'))!;
      await svc.setWalkInRoute(s.id, null);
      await svc.syncFromStorage();
      await svc.prepareForSharing(stand);
      expect((await svc.getById(s.id))!.walkInRouteId, isNull);

      await svc.setWalkInRoute(s.id, 'r');
      expect((await svc.getById(s.id))!.walkInRouteId, 'r');
      expect((await svc.getById(s.id))!.walkInRouteDetached, isFalse);
    });

    test(
      'migration and creation never overwrite a colliding spot id',
      () async {
        final svc = HuntingSpotService.instance;
        final imported = spot('spot_s1', 'different-stand');
        await svc.save(imported);
        final box = await Hive.openBox<String>(HuntingSpotService.boxName);
        await box.put('spot_s2', 'unreadable');

        await svc.migrateExistingStands(pois: [_makePoi('s1', 'tree_stand')]);
        await svc.ensureSpotForStand(_makePoi('s2', 'blind'));

        expect(await svc.getById('spot_s1'), imported);
        expect(box.get('spot_s2'), 'unreadable');
        expect((await svc.getByStandPoiId('s1'))!.id, isNot('spot_s1'));
        expect((await svc.getByStandPoiId('s2'))!.id, isNot('spot_s2'));
        await expectLater(svc.save(spot('another', 's1')), throwsStateError);
        await expectLater(svc.save(spot('spot_s1', 's3')), throwsStateError);
      },
    );

    test(
      'orphan spots stay stored, hidden, and reappear with their stand',
      () async {
        final poi = PoiService();
        final stand = _makePoi('s', 'tree_stand');
        final park = _makePoi('p', 'parking');
        await poi.save(stand);
        await poi.save(park);
        final svc = HuntingSpotService.instance;
        final saved = spot('spot_s', 's', parking: 'p');
        await svc.save(saved);

        // Simulate a restore that has not yet brought the stand back.
        final pins = await Hive.openBox<String>('poi_pins');
        final original = pins.get('pins')!;
        await pins.put('pins', jsonEncode([park.toJson()]));
        await svc.syncFromStorage();
        expect(await svc.getById('spot_s'), saved);
        expect(await svc.loadVisible(), isEmpty);
        expect(await svc.prepareForSharing(stand), isNull);

        await pins.put('pins', original);
        await svc.syncFromStorage();
        expect(await svc.loadVisible(), [saved]);
      },
    );

    test('storage-level POI and route deletion prune hunting spots', () async {
      final poi = PoiService();
      await poi.save(_makePoi('s', 'tree_stand'));
      await poi.save(_makePoi('p', 'parking'));
      await poi.save(_makePoi('l', 'track'));
      await GpxRouteService().save(_makeWalkIn('r', targetPoiId: 's'));
      final svc = HuntingSpotService.instance;
      await svc.save(
        spot('spot_s', 's', parking: 'p', route: 'r', links: ['l']),
      );

      await GpxRouteService().delete('r');
      await poi.delete('p');
      await poi.delete('l');
      final after = (await svc.getById('spot_s'))!;
      expect(after.walkInRouteId, isNull);
      expect(after.parkingPoiId, isNull);
      expect(after.linkedPoiIds, isEmpty);

      await poi.delete('s');
      expect(await svc.loadAll(), isEmpty);
    });

    test('concurrent edits and migrations keep every change', () async {
      final svc = HuntingSpotService.instance;
      final stand = _makePoi('s', 'tree_stand');
      await Future.wait([
        svc.migrateExistingStands(pois: [stand]),
        svc.ensureSpotForStand(stand),
      ]);
      final s = (await svc.loadAll()).single;
      await Future.wait([
        svc.linkPoi(s.id, 'a'),
        svc.linkPoi(s.id, 'b'),
        svc.addMeasurement(s.id, measurement('m', 10)),
      ]);
      final after = (await svc.loadAll()).single;
      expect(after.linkedPoiIds.toSet(), {'a', 'b'});
      expect(after.measurements.length, 1);
    });

    test(
      'hunting spot sharing excludes unrelated folder items and extra routes',
      () {
        final folder = WaypointFolder(id: 'f', name: 'Lease', createdAt: t0);
        final stand = _makePoi('s', 'tree_stand').copyWith(folderId: 'f');
        final park = _makePoi('p', 'parking').copyWith(folderId: 'f');
        final linked = _makePoi('l', 'tree_stand').copyWith(folderId: 'f');
        final privatePin = _makePoi(
          'private',
          'tree_stand',
        ).copyWith(folderId: 'f');
        Map<String, Object?> route(String id, String target) => {
          'key': 'route:$id',
          'value': _makeWalkIn(id, targetPoiId: target).toJson(),
        };
        final s = spot('spot_s', 's', parking: 'p', route: 'r', links: ['l']);
        final all = <String, List<dynamic>>{
          'waypoint_folders': [folder.toJson()],
          'waypoints': [
            stand.toJson(),
            park.toJson(),
            linked.toJson(),
            privatePin.toJson(),
          ],
          'gpx_routes': [
            route('r', 's'),
            route('extra', 's'),
            route('linked-extra', 'l'),
          ],
          'hunting_spots': [
            ShareDomains.wrap('hunting_spots', s.id, s.toJson()),
          ],
        };
        Set<String> ids(Map<String, List<dynamic>> out, String d) => {
          for (final e in out[d] ?? const []) ShareDomains.idOf(d, e),
        };

        final out = collectShareRecords(
          all,
          ShareSelection.of('hunting_spots', [s.id]),
        );
        expect(ids(out, 'waypoints'), {'s', 'p', 'l'});
        expect(ids(out, 'gpx_routes'), {'r'});
        expect(ids(out, 'waypoint_folders'), {'f'});
        expect(ids(out, 'hunting_spots'), {s.id});

        final wholeFolder = collectShareRecords(
          all,
          ShareSelection.of('waypoint_folders', ['f']),
        );
        expect(ids(wholeFolder, 'waypoints'), {'s', 'p', 'l', 'private'});

        final mixed = collectShareRecords(
          all,
          const ShareSelection({
            'hunting_spots': {'spot_s'},
            'gpx_routes': {'extra'},
          }),
        );
        expect(ids(mixed, 'gpx_routes'), containsAll(['r', 'extra']));
        expect(ids(mixed, 'waypoints'), isNot(contains('private')));
      },
    );

    test(
      'share import remaps conflicting folders, stands and routes',
      () async {
        final svc = backups(hiveDir);
        final senderFolder = WaypointFolder(
          id: 'f',
          name: 'Sender lease',
          createdAt: t0,
        );
        await WaypointFolderService().save(senderFolder);
        await PoiService().save(
          _makePoi('s', 'tree_stand', name: 'Sender').copyWith(folderId: 'f'),
        );
        await GpxRouteService().save(_makeWalkIn('r', targetPoiId: 's'));
        await HuntingSpotService.instance.save(
          spot('sender-spot', 's', route: 'r'),
        );
        final file = await svc.export(
          share: ShareSelection.of('hunting_spots', ['sender-spot']),
          passphrase: _pass,
          app: _app,
          includePhotos: false,
        );

        await Hive.close();
        Hive.init('${hiveDir.path}/recipient');
        final recipient = backups(
          Directory('${hiveDir.path}/recipient')..createSync(),
        );
        final myFolder = WaypointFolder(
          id: 'f',
          name: 'My lease',
          createdAt: t0,
        );
        await WaypointFolderService().save(myFolder);
        await PoiService().save(_makePoi('s', 'tree_stand', name: 'Mine'));
        await GpxRouteService().save(
          _makeWalkIn('r', targetPoiId: 's').copyWith(name: 'My route'),
        );
        final mine = spot('spot_s', 's', route: 'r');
        await HuntingSpotService.instance.save(mine);

        var session = await recipient.open(file, _pass);
        await recipient.importShare(session);
        await session.dispose();

        final pins = await PoiService().loadAll();
        final importedPin = pins.singleWhere((p) => p.name == 'Sender');
        final importedFolder = (await WaypointFolderService().loadAll())
            .singleWhere((f) => f.name == 'Sender lease');
        expect(importedPin.id, isNot('s'));
        expect(importedFolder.id, isNot('f'));
        expect(importedPin.folderId, importedFolder.id);

        final importedSpot = (await HuntingSpotService.instance.getByStandPoiId(
          importedPin.id,
        ))!;
        final importedRoute = (await GpxRouteService().loadAll()).singleWhere(
          (r) => r.id == importedSpot.walkInRouteId,
        );
        expect(importedRoute.id, isNot('r'));
        expect(importedRoute.targetPoiId, importedPin.id);
        expect(await HuntingSpotService.instance.getById('spot_s'), mine);

        session = await recipient.open(file, _pass);
        final again = await recipient.importShare(session);
        await session.dispose();
        expect(again.added.values.every((n) => n == 0), isTrue);
      },
    );

    test(
      'import merges into the existing spot for the same stand once',
      () async {
        final svc = backups(hiveDir);
        final poi = PoiService();
        await poi.save(_makePoi('s', 'tree_stand'));
        await poi.save(_makePoi('a', 'track'));
        await poi.save(_makePoi('b', 'track'));
        await poi.save(_makePoi('p', 'parking'));
        final spots = HuntingSpotService.instance;
        await spots.save(
          spot(
            'sender',
            's',
            parking: 'p',
            links: ['b'],
            measurements: [measurement('m1', 20)],
          ),
        );
        final file = await svc.export(
          share: ShareSelection.of('hunting_spots', ['sender']),
          passphrase: _pass,
          app: _app,
          includePhotos: false,
        );

        await spots.delete('sender');
        final local = spot(
          'spot_s',
          's',
          links: ['a'],
          measurements: [measurement('m1', 10)],
        ).copyWith(visibility: HuntingSpotVisibility.allOff);
        await spots.save(local);

        var session = await svc.open(file, _pass);
        await svc.importShare(session);
        await session.dispose();
        final merged = (await spots.loadAll()).single;
        expect(merged.id, 'spot_s');
        expect(merged.standPoiId, 's');
        expect(merged.parkingPoiId, 'p');
        expect(merged.linkedPoiIds, ['a', 'b']);
        expect(merged.measurements.map((m) => m.totalMeters), [10, 20]);
        expect(merged.measurements.map((m) => m.id).toSet().length, 2);
        expect(merged.visibility, HuntingSpotVisibility.allOff);

        session = await svc.open(file, _pass);
        final again = await svc.importShare(session);
        await session.dispose();
        expect(again.added['hunting_spots'], 0);
        expect(await spots.loadAll(), [merged]);
      },
    );

    test(
      'shared spot without its stand never binds to a local stand',
      () async {
        final svc = backups(hiveDir);
        final spots = HuntingSpotService.instance;
        await PoiService().save(_makePoi('s', 'tree_stand'));
        final box = await Hive.openBox<String>(HuntingSpotService.boxName);
        await boxesPut(box, spot('sender', 's'));
        final pins = await Hive.openBox<String>('poi_pins');
        final originalPins = pins.get('pins')!;
        await pins.put('pins', '[]');
        final file = await svc.export(
          share: ShareSelection.of('hunting_spots', ['sender']),
          passphrase: _pass,
          app: _app,
          includePhotos: false,
        );
        await box.clear();
        await pins.put('pins', originalPins);

        final session = await svc.open(file, _pass);
        final result = await svc.importShare(session);
        await session.dispose();
        expect(result.added['hunting_spots'] ?? 0, 0);
        expect(await spots.loadAll(), isEmpty);
        expect((await PoiService().loadAll()).single.id, 's');
      },
    );

    test(
      'backups reject mismatched hunting spot keys and merge duplicate stands',
      () async {
        final svc = backups(hiveDir);
        await PoiService().save(_makePoi('s', 'tree_stand'));
        await PoiService().save(_makePoi('a', 'track'));
        final box = await Hive.openBox<String>(HuntingSpotService.boxName);
        final incoming = spot('backup-spot', 's', links: ['a']);
        await box.put('wrong-key', jsonEncode(incoming.toJson()));

        expect(
          () =>
              decodeKeyedValue('hunting_spots', 'wrong-key', incoming.toJson()),
          throwsArgumentError,
        );
        decodeKeyedValue('hunting_spots', 'backup-spot', incoming.toJson());

        Future<File> backup() =>
            svc.export(passphrase: _pass, app: _app, includePhotos: false);
        final bad = await backup();
        await expectLater(
          svc.open(bad, _pass),
          throwsA(isA<BackupException>()),
        );

        await box.clear();
        await box.put(incoming.id, jsonEncode(incoming.toJson()));
        final good = await backup();
        await box.clear();
        await boxesPut(box, spot('spot_s', 's'));

        var session = await svc.open(good, _pass);
        await svc.apply(session, BackupImportMode.merge);
        await session.dispose();
        final merged = (await HuntingSpotService.instance.loadAll()).single;
        expect(merged.id, 'spot_s');
        expect(merged.linkedPoiIds, ['a']);

        session = await svc.open(good, _pass);
        await svc.apply(session, BackupImportMode.replace);
        await session.dispose();
        expect(await HuntingSpotService.instance.loadAll(), [incoming]);
      },
    );
  });
}

Future<void> boxesPut(Box<String> box, HuntingSpot spot) =>
    box.put(spot.id, jsonEncode(spot.toJson()));
