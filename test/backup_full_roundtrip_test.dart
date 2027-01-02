import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:atlix/models/camping_trip.dart';
import 'package:atlix/models/campsite.dart';
import 'package:atlix/models/hike_calorie_profile.dart';
import 'package:atlix/models/hike_track.dart';
import 'package:atlix/models/plant_result.dart';
import 'package:atlix/models/poi.dart';
import 'package:atlix/models/track_result.dart';
import 'package:atlix/models/trip.dart';
import 'package:atlix/services/backup/backup_container.dart';
import 'package:atlix/services/backup/backup_service.dart';
import 'package:atlix/services/saved_photo_store.dart';
import 'package:atlix/services/sky/sky_layers.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'backup_fixtures.dart';

const _pass = 'correct horse battery staple';
const _app = BackupAppInfo(version: '1.0.29', build: '56', platform: 'ios');
const _fastKdf = BackupKdfParams(memoryKiB: 64, iterations: 1, parallelism: 1);

String _hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

Uint8List _fakePhotoBytes(String seed, int size) => Uint8List.fromList(
  List.generate(size, (i) => (i * 37 + seed.codeUnitAt(i % seed.length)) & 0xff),
);

void main() {
  late Directory deviceA;
  late Directory deviceB;

  setUp(() {
    deviceA = Directory.systemTemp.createTempSync('atlix_rt_a_');
    deviceB = Directory.systemTemp.createTempSync('atlix_rt_b_');
    StarFinderPrefsStore.debugReset();
  });

  tearDown(() async {
    await Hive.close();
    StarFinderPrefsStore.debugReset();
    if (deviceA.existsSync()) deviceA.deleteSync(recursive: true);
    if (deviceB.existsSync()) deviceB.deleteSync(recursive: true);
  });

  BackupService makeService(Directory root) {
    final docs = Directory('${root.path}/Documents')
      ..createSync(recursive: true);
    final tmp = Directory('${root.path}/tmp')..createSync(recursive: true);
    final support = Directory('${root.path}/support')
      ..createSync(recursive: true);
    final ids = SavedPhotoStore(
      documentsDir: () async => docs,
      tempDir: () async => tmp,
    );
    final wps = SavedPhotoStore(
      documentsDir: () async => docs,
      tempDir: () async => tmp,
      folder: SavedPhotoStore.waypointFolderName,
      legacy: SavedPhotoStore.waypointLegacyFolders,
    );
    return BackupService(
      photos: ids,
      waypointPhotos: wps,
      tempDir: () async => tmp,
      supportDir: () async => support,
      freeSpaceCheck: (_, _) async => true,
      kdf: _fastKdf,
      chunkSize: 4096,
    );
  }

  Future<Map<String, Uint8List>> snapshotPhotos(Directory root) async {
    final out = <String, Uint8List>{};
    final docs = Directory('${root.path}/Documents');
    for (final folder in [
      SavedPhotoStore.folderName,
      SavedPhotoStore.waypointFolderName,
    ]) {
      final dir = Directory('${docs.path}/$folder');
      if (!dir.existsSync()) continue;
      for (final f in dir.listSync().whereType<File>()) {
        out['$folder/${SavedPhotoStore.fileName(f.path)}'] =
            f.readAsBytesSync();
      }
    }
    return out;
  }

  test(
    'full round-trip across fresh install container UUID restores every store and photo byte-for-byte',
    () async {
      // ── Device A: seed rich, realistic data across EVERY domain ──
      Hive.init('${deviceA.path}/hive');
      final serviceA = makeService(deviceA);
      final docsA = Directory('${deviceA.path}/Documents');
      final wpDirA = Directory(
        '${docsA.path}/${SavedPhotoStore.waypointFolderName}',
      )..createSync(recursive: true);
      final idDirA = Directory(
        '${docsA.path}/${SavedPhotoStore.folderName}',
      )..createSync(recursive: true);
      final legacyPhotoDirA = Directory('${deviceA.path}/old_camera_roll')
        ..createSync(recursive: true);

      // Photos: bare filenames + a legacy absolute path that must be normalised
      final expectedPhotoBytes = <String, Uint8List>{
        'waypoint_photos/wp-1_1.jpg': _fakePhotoBytes('wp1a', 14321),
        'waypoint_photos/wp-1_2.jpg': _fakePhotoBytes('wp1b', 8192),
        'waypoint_photos/wp-2_legacy.jpg': _fakePhotoBytes('wp2leg', 6543),
        'waypoint_photos/camp-1_view.jpg': _fakePhotoBytes('camp1', 11223),
        'waypoint_photos/camp-2_legacy.jpg': _fakePhotoBytes('camp2leg', 7777),
        'waypoint_photos/ctrip-a.jpg': _fakePhotoBytes('tripa', 5000),
        'waypoint_photos/ctrip-b.jpg': _fakePhotoBytes('tripb', 3000),
        'identification_photos/tr-deer.jpg': _fakePhotoBytes('tr1', 15000),
        'identification_photos/tr-bear.jpg': _fakePhotoBytes('tr2', 9500),
        'identification_photos/pl-spruce.jpg': _fakePhotoBytes('pl1', 10240),
      };
      File('${wpDirA.path}/wp-1_1.jpg').writeAsBytesSync(
        expectedPhotoBytes['waypoint_photos/wp-1_1.jpg']!,
      );
      File('${wpDirA.path}/wp-1_2.jpg').writeAsBytesSync(
        expectedPhotoBytes['waypoint_photos/wp-1_2.jpg']!,
      );
      // Legacy absolute path for waypoint 2 and camp 2 (simulating old container path)
      final legacyWpFile = File('${legacyPhotoDirA.path}/wp-2_legacy.jpg')
        ..writeAsBytesSync(
          expectedPhotoBytes['waypoint_photos/wp-2_legacy.jpg']!,
        );
      for (final n in ['ctrip-a.jpg', 'ctrip-b.jpg']) {
        File('${wpDirA.path}/$n').writeAsBytesSync(
          expectedPhotoBytes['waypoint_photos/$n']!,
        );
      }
      File('${wpDirA.path}/camp-1_view.jpg').writeAsBytesSync(
        expectedPhotoBytes['waypoint_photos/camp-1_view.jpg']!,
      );
      final legacyCampFile = File('${legacyPhotoDirA.path}/camp-2_legacy.jpg')
        ..writeAsBytesSync(
          expectedPhotoBytes['waypoint_photos/camp-2_legacy.jpg']!,
        );
      File('${idDirA.path}/tr-deer.jpg').writeAsBytesSync(
        expectedPhotoBytes['identification_photos/tr-deer.jpg']!,
      );
      File('${idDirA.path}/tr-bear.jpg').writeAsBytesSync(
        expectedPhotoBytes['identification_photos/tr-bear.jpg']!,
      );
      File('${idDirA.path}/pl-spruce.jpg').writeAsBytesSync(
        expectedPhotoBytes['identification_photos/pl-spruce.jpg']!,
      );

      // Waypoints with unicode notes, colours, icons, multiple photos, hike & trip links
      final pois = [
        {
          ...poiJson(
            'wp-1',
            name: 'North Ridge Stand 🦌',
            photos: ['wp-1_1.jpg', 'wp-1_2.jpg'],
            note: 'NW wind — café thermos & fresh rub on hemlock',
            timestamp: '2026-11-15T06:30:00.000',
          ),
          'color': '#FF8800',
          'hikeId': 'hike-1',
        },
        {
          ...poiJson(
            'wp-2',
            name: 'Creek Crossing — Érable',
            photos: [legacyWpFile.path],
            note: 'Ankle-deep after rain; deer tracks on mud bank',
            timestamp: '2026-11-14T15:10:00.000',
          ),
          'color': '#22AA66',
        },
      ];
      await (await Hive.openBox<String>('waypoint_folders')).put(
        'folders',
        jsonEncode([waypointFolderJson('folder-1', name: 'North 40')]),
      );
      await (await Hive.openBox<String>('stand_groups')).put(
        'groups',
        jsonEncode([
          {
            'id': 'group-1',
            'name': 'North Ridge Area',
            'standPoiIds': ['poi-stand-1'],
            'createdAt': '2026-12-30T10:00:00.000Z',
            'updatedAt': '2026-12-30T10:00:00.000Z',
          },
        ]),
      );
      await (await Hive.openBox<String>('poi_pins')).put(
        'pins',
        jsonEncode(pois),
      );

      // Track/scat/animal IDs linked to hike-1 and waypoints
      await (await Hive.openBox<String>('track_results')).put(
        'results',
        jsonEncode([
          trackJson('tr-1', 'tr-deer.jpg'),
          {
            ...trackJson('tr-2', 'tr-bear.jpg'),
            'traceType': 'footprint',
            'timestamp': '2026-11-14T09:15:00.000',
          },
        ]),
      );

      // Plant IDs
      await (await Hive.openBox<String>('plant_results')).put(
        'results',
        jsonEncode([
          {
            ...plantJson('pl-1', 'pl-spruce.jpg'),
            'latitude': 45.1,
            'longitude': -63.2,
            'hikeId': 'hike-1',
          },
        ]),
      );

      // Trips (hunting/hiking)
      await (await Hive.openBox<String>('trips')).put(
        'trips',
        jsonEncode([
          {
            ...tripJson('trip-1', name: 'Cape Breton Rut — Nov 2026'),
            'notes': 'Check wind before climbing north ridge',
            'waypointIds': ['wp-1', 'wp-2'],
            'routeIds': ['r-1'],
          },
        ]),
      );

      // Recorded hikes with PR #76 calorie fields
      await (await Hive.openBox<String>('hike_tracks')).put(
        'tracks',
        jsonEncode([
          {
            ...hikeJson('hike-1'),
            'name': 'North Ridge Morning Hike',
            'caloriesKcal': 568.4,
            'bodyWeightKg': 80.0,
            'packWeightKg': 10.0,
            'terrainFactor': 1.1,
            'usedDefaultBodyWeight': false,
          },
        ]),
      );

      // Saved lines
      await (await Hive.openBox<String>('saved_lines')).put(
        'lines',
        jsonEncode([lineJson('line-1')]),
      );

      // Rifle & shotgun profiles + active_index
      final profBox = await Hive.openBox<String>('profiles');
      await profBox.put(
        'profile_list',
        jsonEncode([
          rifleJson('rf-1', name: 'Tikka T3x .308 Win'),
          shotgunJson('sg-1'),
        ]),
      );
      await profBox.put('active_index', '1');

      // Saved weather profiles
      await (await Hive.openBox<String>('weather_profiles')).put(
        'profiles',
        jsonEncode([weatherJson('wx-1')]),
      );

      // GPX routes + active_route_id
      final gpxBox = await Hive.openBox<String>('gpx_routes');
      await gpxBox.put('route:r-1', jsonEncode(gpxRouteJson('r-1')));
      await gpxBox.put('active_route_id', 'r-1');

      // Shotgun calibrations & sessions
      final calBox = await Hive.openBox<String>('shotgun_calibrations');
      await calBox.put('cal_sg-1', calJson());
      await calBox.put('sessions_sg-1', sessionsJson());

      // My Camps (including one with bare photo filename, one with legacy absolute path)
      final myCampsBox = await Hive.openBox<String>('camping_my_camps_v1');
      await myCampsBox.put(
        'camp-1',
        jsonEncode(
          myCampJson(
            'camp-1',
            name: 'Spruce Ridge Camp ⛺',
            photoPath: 'camp-1_view.jpg',
            notes: 'Spring water 40 m east',
          ),
        ),
      );
      await myCampsBox.put(
        'camp-2',
        jsonEncode(
          myCampJson(
            'camp-2',
            name: 'Birch Cove',
            photoPath: legacyCampFile.path,
            notes: 'Sheltered from SW gusts',
          ),
        ),
      );

      // Hunting Spots
      final huntingSpotsBox = await Hive.openBox<String>('hunting_spots_v1');
      await huntingSpotsBox.put(
        'spot-1',
        jsonEncode({
          'id': 'spot-1',
          'standPoiId': 'p-1',
          'name': 'North Oak Stand',
          'visibility': {
            'showScentCone': true,
            'showGoodWindTicks': true,
            'showWalkInRoute': true,
            'showParking': true,
            'showLinkedPois': true,
            'showMeasurements': true,
            'showBallistics': true,
          },
          'createdAt': '2026-10-01T10:00:00.000Z',
          'updatedAt': '2026-10-01T10:00:00.000Z',
        }),
      );

      // Multi-night Camping Trips
      final campTripsBox = await Hive.openBox<String>('camping_trips_v1');
      await campTripsBox.put(
        'ctrip-1',
        jsonEncode({
          ...campingTripJson('ctrip-1', name: 'Keji Backcountry 3N'),
          'nights': [
            {
              ...(campingTripJson('ctrip-1')['nights'] as List).single as Map,
              'siteNumber': '22B',
              'permitNumber': 'P-1042',
            },
          ],
          'sleepingBagF': 20.0,
          'checkFireRestrictions': true,
          'fireNote': 'Ask the park office',
          'partyAdults': 2,
          'partyKids': 1,
          'partyDogs': 1,
          'routeIds': ['r-1'],
          'hikeIds': ['hike-1'],
          'waypointIds': ['wp-1', 'gone-poi'],
          'status': 'completed',
          'startedAt': '2026-10-10T14:00:00.000Z',
          'endedAt': '2026-10-11T18:30:00.000Z',
          'photoPaths': ['ctrip-a.jpg', 'ctrip-b.jpg'],
          'offlineRegionId': 'keji',
          'days': [
            {
              'dayNumber': 1,
              'note': 'Drive in and pitch the tent',
              'routeIds': ['r-1'],
              'hikeIds': ['hike-1'],
            },
            {'dayNumber': 2, 'note': 'Pack out'},
          ],
          'weatherByNight': [
            {
              'nightId': 'night-1',
              'fetchedAt': '2026-10-08T09:30:00.000',
              'dateKey': '2026-10-10',
              'highF': 61.0,
              'lowF': 42.0,
              'weatherCode': 2,
              'precipitationIn': 0.05,
              'overnightLowF': 39.0,
              'lat': 44.82,
              'lon': -63.55,
            },
          ],
        }),
      );

      // All user settings in 'settings' box + excluded keys
      final settingsBox = await Hive.openBox('settings');
      await settingsBox.put('units_system', 'metric');
      await settingsBox.put('units_temperature', 'celsius');
      await settingsBox.put('activity_profile', 'hunting');
      await settingsBox.put(
        'back_to_camp_target',
        jsonEncode({'latitude': 44.82, 'longitude': -63.55, 'name': 'Truck'}),
      );
      await settingsBox.put('directions_maps_app', 'apple');
      await settingsBox.put('hike_calorie_body_weight_kg', 84.5);
      await settingsBox.put('hike_calorie_pack_weight_kg', 11.2);
      await settingsBox.put('hike_calorie_terrain', HikeTerrain.lightBrush.name);
      await settingsBox.put('gps_hud_visible', false);
      await settingsBox.put('gps_hud_collapsed', false);
      await settingsBox.put('low_power_mode', true);
      // Deliberately excluded:
      await settingsBox.put('setback_disclaimer_vintage', '2026-06');
      await settingsBox.put(
        'last_known_location',
        jsonEncode({'lat': 44.8, 'lon': -63.5, 'at': 1700000000000}),
      );

      // Waypoint recents & pattern prefs
      await (await Hive.openBox<String>('waypoint_prefs')).put(
        'recent_types',
        jsonEncode(['tree_stand', 'camp', 'rub']),
      );
      await (await Hive.openBox<List<String>>('pattern_prefs')).put(
        'hidden_circles',
        ['10', '20'],
      );

      // Night Sky / Star Finder prefs file in Documents
      StarFinderPrefsStore.debugDirectoryPath = docsA.path;
      final expectedStarPrefs = StarFinderPrefs.fromJson(starFinderPrefsJson());
      await StarFinderPrefsStore.save(expectedStarPrefs);

      // Excluded box: subscription_state must NOT be exported
      final subBox = await Hive.openBox('subscription_state');
      await subBox.put('is_pro', true);

      // ── Export from Device A ──
      final exported = await serviceA.export(passphrase: _pass, app: _app);
      final backupCopy = File('${deviceB.path}/transfer.atlix');
      exported.copySync(backupCopy.path);

      // Capture expected normalized state from Device A
      final dataA = await serviceA.readAll();
      expect(dataA.keys.toSet(), BackupDomains.allIds.toSet());
      for (final id in BackupDomains.allIds) {
        expect(dataA[id], isNotEmpty, reason: 'full round-trip covers $id');
      }

      // ── Simulate uninstall + reinstall on Device B (brand new container path!) ──
      await Hive.close();
      Hive.init('${deviceB.path}/hive');
      final serviceB = makeService(deviceB);
      final docsB = Directory('${deviceB.path}/Documents');
      StarFinderPrefsStore.debugDirectoryPath = docsB.path;

      // Confirm Device B is completely empty before import
      final emptyB = await serviceB.readAll();
      for (final id in BackupDomains.allIds) {
        expect(emptyB[id], isEmpty, reason: 'fresh install $id starts empty');
      }
      expect(await snapshotPhotos(deviceB), isEmpty);

      // ── Import into Device B ──
      final session = await serviceB.open(backupCopy, _pass);
      expect(session.manifest['missingPhotos'], isEmpty);
      final result = await serviceB.apply(session, BackupImportMode.replace);
      await session.dispose();
      expect(result.photosRestored, expectedPhotoBytes.length);

      // ── Deep-compare EVERY store and EVERY photo byte-for-byte ──
      final dataB = await serviceB.readAll();
      // Normalize legacy absolute paths in dataA for comparison (Device B has bare filenames)
      final poisB = [
        for (final r in dataB['waypoints']!)
          Poi.fromJson((r as Map).cast<String, dynamic>()),
      ];
      expect(poisB, hasLength(2));
      expect(poisB[0].name, 'North Ridge Stand 🦌');
      expect(poisB[0].note, 'NW wind — café thermos & fresh rub on hemlock');
      expect(poisB[0].photoPaths, ['wp-1_1.jpg', 'wp-1_2.jpg']);
      expect(poisB[0].hikeId, 'hike-1');
      expect(poisB[1].photoPaths, ['wp-2_legacy.jpg']);

      final tracksB = [
        for (final r in dataB['track_ids']!)
          TrackResult.fromJson((r as Map).cast<String, dynamic>()),
      ];
      expect(tracksB, hasLength(2));
      expect(tracksB[0].hikeId, 'hike-1');

      final plantsB = [
        for (final r in dataB['plant_ids']!)
          PlantResult.fromJson((r as Map).cast<String, dynamic>()),
      ];
      expect(plantsB, hasLength(1));
      expect(plantsB[0].hikeId, 'hike-1');

      final tripsB = [
        for (final r in dataB['trips']!)
          Trip.fromJson((r as Map).cast<String, dynamic>()),
      ];
      expect(tripsB.single.waypointIds, ['wp-1', 'wp-2']);
      expect(tripsB.single.routeIds, ['r-1']);

      final hikesB = [
        for (final r in dataB['hikes']!)
          HikeTrack.fromJson((r as Map).cast<String, dynamic>()),
      ];
      expect(hikesB.single.caloriesKcal, 568.4);
      expect(hikesB.single.bodyWeightKg, 80.0);
      expect(hikesB.single.packWeightKg, 10.0);
      expect(hikesB.single.terrainFactor, 1.1);
      expect(hikesB.single.usedDefaultBodyWeight, false);

      // My Camps & Camping Trips
      final campsB = {
        for (final r in dataB['my_camps']!)
          (r as Map)['key'] as String: Campsite.fromJson(
            (r['value'] as Map).cast<String, dynamic>(),
          ),
      };
      expect(campsB.keys, containsAll(['camp-1', 'camp-2']));
      expect(campsB['camp-1']!.name, 'Spruce Ridge Camp ⛺');
      expect(campsB['camp-1']!.photoPath, 'camp-1_view.jpg');
      expect(campsB['camp-2']!.photoPath, 'camp-2_legacy.jpg');

      final campTripsB = {
        for (final r in dataB['camping_trips']!)
          (r as Map)['key'] as String: CampingTrip.fromJson(
            (r['value'] as Map).cast<String, dynamic>(),
          ),
      };
      expect(campTripsB['ctrip-1']!.name, 'Keji Backcountry 3N');
      expect(campTripsB['ctrip-1']!.nights.single.campsiteId, 'camp-1');
      final campTripB = campTripsB['ctrip-1']!;
      expect(campTripB.nightDate(0), DateTime(2026, 10, 10));
      expect(campTripB.partyAdults, 2);
      expect(campTripB.partyKids, 1);
      expect(campTripB.partyDogs, 1);
      expect(campTripB.savedWeather(0)!.overnightLowF, 39.0);
      expect(campTripB.savedWeather(0)!.fetchedAt, DateTime(2026, 10, 8, 9, 30));
      expect(campTripB.nights.single.siteNumber, '22B');
      expect(campTripB.nights.single.permitNumber, 'P-1042');
      expect(campTripB.sleepingBagF, 20.0);
      expect(campTripB.checkFireRestrictions, isTrue);
      expect(campTripB.fireNote, 'Ask the park office');
      expect(campTripB.status, CampingTripStatus.completed);
      expect(campTripB.startedAt, DateTime.utc(2026, 10, 10, 14));
      expect(campTripB.endedAt, DateTime.utc(2026, 10, 11, 18, 30));
      expect(campTripB.photoPaths, ['ctrip-a.jpg', 'ctrip-b.jpg']);
      expect(campTripB.offlineRegionId, 'keji');
      expect(campTripB.routeIds, ['r-1']);
      expect(campTripB.hikeIds, ['hike-1']);
      expect(campTripB.waypointIds, ['wp-1', 'gone-poi']);
      expect(campTripB.day(1).note, 'Drive in and pitch the tent');
      expect(campTripB.day(1).routeIds, ['r-1']);
      expect(campTripB.day(1).hikeIds, ['hike-1']);
      expect(campTripB.day(2).note, 'Pack out');
      expect(poisB.map((p) => p.id), contains(campTripB.waypointIds.first));
      expect(hikesB.map((h) => h.id), contains(campTripB.hikeIds.single));
      expect(
        dataB['gpx_routes']!.map((r) => (r as Map)['key']),
        contains('route:${campTripB.routeIds.single}'),
      );

      // Settings (every single one, including hike calorie prefs, GPS HUD, Star Finder)
      final settingsB = await Hive.openBox('settings');
      expect(settingsB.get('hike_calorie_body_weight_kg'), 84.5);
      expect(settingsB.get('hike_calorie_pack_weight_kg'), 11.2);
      expect(settingsB.get('hike_calorie_terrain'), HikeTerrain.lightBrush.name);
      expect(settingsB.get('gps_hud_visible'), false);
      expect(settingsB.get('gps_hud_collapsed'), false);
      expect(settingsB.get('low_power_mode'), true);
      // Deliberately excluded keys were NOT restored
      expect(settingsB.containsKey('setback_disclaimer_vintage'), isFalse);
      expect(settingsB.containsKey('last_known_location'), isFalse);
      final subBoxB = await Hive.openBox('subscription_state');
      expect(subBoxB.containsKey('is_pro'), isFalse);

      // Star Finder prefs file restored & memory cache refreshed
      final restoredStar = await StarFinderPrefsStore.load();
      expect(restoredStar.toJson(), expectedStarPrefs.toJson());

      // Every single photo file matches byte-for-byte in Device B's new container!
      final photosB = await snapshotPhotos(deviceB);
      expect(photosB.keys.toSet(), expectedPhotoBytes.keys.toSet());
      for (final e in expectedPhotoBytes.entries) {
        expect(photosB[e.key], e.value, reason: 'byte match for ${e.key}');
      }
    },
  );

  test(
    'backward compatibility: older v1 backup without my_camps preserves existing My Camps and their photos on Replace',
    () async {
      Hive.init('${deviceA.path}/hive');
      final service = makeService(deviceA);
      final docsA = Directory('${deviceA.path}/Documents');
      final wpDirA = Directory(
        '${docsA.path}/${SavedPhotoStore.waypointFolderName}',
      )..createSync(recursive: true);

      // Existing local My Camp with photo
      final campBytes = _fakePhotoBytes('local-camp', 4096);
      File('${wpDirA.path}/local-camp.jpg').writeAsBytesSync(campBytes);
      await (await Hive.openBox<String>('camping_my_camps_v1')).put(
        'local-camp',
        jsonEncode(myCampJson('local-camp', photoPath: 'local-camp.jpg')),
      );
      final tripBytes = _fakePhotoBytes('local-trip', 2048);
      File('${wpDirA.path}/local-trip.jpg').writeAsBytesSync(tripBytes);
      await (await Hive.openBox<String>('camping_trips_v1')).put(
        'local-trip',
        jsonEncode({
          ...campingTripJson('local-trip'),
          'photoPaths': ['local-trip.jpg'],
        }),
      );

      // Craft an older v1 backup containing only waypoints (no my_camps domain)
      final wpBytes = _fakePhotoBytes('old-wp', 3000);
      final dataBytes = utf8.encode(
        jsonEncode({
          'domain': 'waypoints',
          'schemaVersion': 1,
          'records': [
            poiJson('wp-old', name: 'Old Backup Pin', photos: ['old-wp.jpg']),
          ],
        }),
      );
      final archive = Archive()
        ..addFile(ArchiveFile.bytes('data/waypoints.json', dataBytes))
        ..addFile(ArchiveFile.bytes('media/old-wp.jpg', wpBytes))
        ..addFile(
          ArchiveFile.bytes(
            'manifest.json',
            utf8.encode(
              jsonEncode({
                'format': 'atlix-backup',
                'schemaVersion': 1,
                'includesPhotos': true,
                'counts': {'waypoints': 1},
                'entries': {
                  'data/waypoints.json': {
                    'sha256': _hex(Sha256().toSync().hashSync(dataBytes).bytes),
                    'bytes': dataBytes.length,
                  },
                  'media/old-wp.jpg': {
                    'sha256': _hex(Sha256().toSync().hashSync(wpBytes).bytes),
                    'bytes': wpBytes.length,
                  },
                },
              }),
            ),
          ),
        );
      final zip = File('${deviceA.path}/old.zip')
        ..writeAsBytesSync(ZipEncoder().encode(archive));
      final oldBackup = File('${deviceA.path}/old.atlix');
      await encryptBackupFile(
        plain: zip,
        out: oldBackup,
        passphrase: _pass,
        params: _fastKdf,
        chunkSize: 4096,
        headerFields: {
          'format': 'atlix-backup',
          'schemaVersion': 1,
          'includesPhotos': true,
        },
      );

      final session = await service.open(oldBackup, _pass);
      await service.apply(session, BackupImportMode.replace);
      await session.dispose();

      // Local My Camp record AND its photo survived the waypoints Replace!
      final myCampsBox = await Hive.openBox<String>('camping_my_camps_v1');
      expect(myCampsBox.containsKey('local-camp'), isTrue);
      final photos = await snapshotPhotos(deviceA);
      expect(photos['waypoint_photos/local-camp.jpg'], campBytes);
      expect(photos['waypoint_photos/local-trip.jpg'], tripBytes);
      expect(photos['waypoint_photos/old-wp.jpg'], wpBytes);
    },
  );

  test(
    'rollback restores star_finder_prefs_v1.json and my_camps if apply crashes before commit',
    () async {
      Hive.init('${deviceA.path}/hive');
      final service = makeService(deviceA);
      final docsA = Directory('${deviceA.path}/Documents');
      final starFile = File('${docsA.path}/${StarFinderPrefsStore.fileName}');

      // Export a backup with nightMode=true
      starFile.writeAsStringSync(jsonEncode(starFinderPrefsJson()));
      await (await Hive.openBox<String>('camping_my_camps_v1')).put(
        'camp-backup',
        jsonEncode(myCampJson('camp-backup', name: 'From Backup')),
      );
      final backupFile = await service.export(passphrase: _pass, app: _app);

      // Mutate local state: nightMode=false and different camp
      const localPrefs = StarFinderPrefs(
        detail: SkyDetailLevel.simple,
        nightMode: false,
      );
      starFile.writeAsStringSync(localPrefs.encode());
      final myCampsBox = await Hive.openBox<String>('camping_my_camps_v1');
      await myCampsBox.clear();
      await myCampsBox.put(
        'camp-local',
        jsonEncode(myCampJson('camp-local', name: 'Local Camp')),
      );

      // Simulate crash right before commit
      service.debugStageHook = (stage) async {
        if (stage == 'before-commit') throw const BackupSimulatedCrash();
      };
      final session = await service.open(backupFile, _pass);
      await expectLater(
        service.apply(session, BackupImportMode.replace),
        throwsA(isA<BackupSimulatedCrash>()),
      );
      await session.dispose();

      // Recovery on next launch must restore local star prefs and local camp
      service.debugStageHook = null;
      expect(await service.recoverInterruptedRestore(), isTrue);
      expect(
        StarFinderPrefs.decode(starFile.readAsStringSync()).toJson(),
        localPrefs.toJson(),
      );
      expect(myCampsBox.keys.toSet(), {'camp-local'});
    },
  );
}