import 'dart:convert';
import 'dart:io';

import 'package:atlix/models/camping_trip.dart';
import 'package:atlix/models/campsite.dart';
import 'package:atlix/models/gpx_route.dart';
import 'package:atlix/models/poi.dart';
import 'package:atlix/models/trip.dart';
import 'package:atlix/screens/trip_detail_screen.dart' show TripLinkSources;
import 'package:atlix/services/backup/backup_container.dart';
import 'package:atlix/services/backup/backup_service.dart';
import 'package:atlix/services/camping/camping_forecast.dart';
import 'package:atlix/services/camping/camping_storage_service.dart';
import 'package:atlix/services/camping/camping_trip_links.dart';
import 'package:atlix/services/gpx/gpx_route_service.dart';
import 'package:atlix/services/hike_track_service.dart';
import 'package:atlix/services/poi_service.dart';
import 'package:atlix/services/saved_photo_store.dart';
import 'package:atlix/services/sky/sky_layers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'camping_links_fixtures.dart';
import 'camping_plan_fixtures.dart';

const _pass = 'correct horse battery staple';
const _app = BackupAppInfo(version: '1.0.29', build: '56', platform: 'ios');
const _fastKdf = BackupKdfParams(memoryKiB: 64, iterations: 1, parallelism: 1);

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

  final routes = [
    linkRoute('saved-route', 'Shoreline Loop'),
    GpxRoute(
      id: 'drawn-route',
      name: 'Mill Falls Trail',
      importedAt: DateTime(2026, 12, 2),
      segments: const [
        [
          GpxPoint(lat: 44.81, lon: -63.55),
          GpxPoint(lat: 44.82, lon: -63.54),
          GpxPoint(lat: 44.835, lon: -63.52),
        ],
      ],
    ),
  ];
  final hike = linkHike('hike-a');
  final pois = [
    linkPoi('wp-park', 'parking', 'Lot'),
    linkPoi('wp-camp', 'camp', 'Tent Spot'),
    linkPoi('wp-water', 'water', 'Creek'),
  ];

  CampingTrip fullTrip() {
    final start = DateTime(2026, 12, 30);
    final nights = [
      campingNight(
        'b',
        1,
      ).copyWith(notes: 'Lakeside').withSite('14', 'RSV-8891'),
      campingNight('a', 2),
    ];
    final forecast = campingForecast(start, hourly: true);
    return CampingTrip(
      id: 'plan-full',
      name: 'Keji Weekend',
      startDate: start,
      notes: 'Bring the canoe',
      nights: nights,
      packingList: const [
        PackingItem(
          id: 'p1',
          name: 'Tent',
          category: 'Shelter',
          isChecked: true,
        ),
        PackingItem(id: 'p2', name: 'Stove'),
      ],
      partyAdults: 2,
      partyKids: 1,
      partyDogs: 1,
      sleepingBagF: 14,
      checkFireRestrictions: true,
      fireNote: 'No fires after 2 PM',
      weatherByNight: [
        for (var i = 0; i < nights.length; i++)
          CampingForecast.snapshot(
            night: nights[i],
            date: campingAddDays(start, i),
            weather: forecast,
            fetchedAt: DateTime(2026, 12, 28, 21),
          )!,
      ],
      routeIds: const ['saved-route', 'drawn-route'],
      hikeIds: const ['hike-a'],
      waypointIds: const ['wp-park', 'wp-camp', 'wp-water'],
      days: const [
        CampingTripDay(
          dayNumber: 1,
          note: 'Set up camp',
          routeIds: ['saved-route'],
          hikeIds: ['hike-a'],
        ),
        CampingTripDay(
          dayNumber: 2,
          note: 'Falls hike',
          routeIds: ['drawn-route'],
        ),
      ],
      createdAt: DateTime(2026, 12, 1),
      updatedAt: DateTime(2026, 12, 2),
    );
  }

  Object roundJson(Object? v) => jsonDecode(jsonEncode(v)) as Object;

  File photoIn(Directory root, String name) => File(
    '${root.path}/Documents/${SavedPhotoStore.waypointFolderName}/$name',
  );
  List<int> photoBytes(String name) =>
      List<int>.generate(6000, (i) => (i * 7 + name.length) % 256);

  CampingTrip completedTrip() => fullTrip().copyWith(
    status: CampingTripStatus.completed,
    startedAt: DateTime(2026, 12, 30, 11, 5),
    endedAt: DateTime(2027, 1, 1, 13, 40),
    photoPaths: const ['ctrip-one.jpg', 'ctrip-second.jpg'],
    offlineRegionId: 'keji-weekend',
    updatedAt: DateTime(2027, 1, 1, 13, 40),
  );

  Future<File> exportFromA(CampingTrip trip) async {
    Hive.init('${deviceA.path}/hive');
    final service = makeService(deviceA);
    for (final p in trip.photoPaths) {
      photoIn(deviceA, p)
        ..createSync(recursive: true)
        ..writeAsBytesSync(photoBytes(p));
    }
    StarFinderPrefsStore.debugDirectoryPath = '${deviceA.path}/Documents';
    for (final r in routes) {
      await GpxRouteService().save(r);
    }
    await HikeTrackService().save(hike);
    for (final p in pois) {
      await PoiService().save(p);
    }
    await CampingStorageService().saveTrip(trip);
    final file = await service.export(passphrase: _pass, app: _app);
    final copy = file.copySync('${deviceB.path}/plan.atlix');
    await Hive.close();
    return copy;
  }

  Future<BackupService> startB() async {
    Hive.init('${deviceB.path}/hive');
    final service = makeService(deviceB);
    StarFinderPrefsStore.debugDirectoryPath = '${deviceB.path}/Documents';
    return service;
  }

  Future<void> importInto(BackupService s, File f, BackupImportMode m) async {
    final session = await s.open(f, _pass);
    await s.apply(session, m);
    await session.dispose();
  }

  Future<void> expectRestored(CampingTrip trip) async {
    final back = (await CampingStorageService().loadTrip(trip.id))!;
    expect(back.sleepingBagF, 14);
    expect(back.checkFireRestrictions, isTrue);
    expect(back.fireNote, 'No fires after 2 PM');
    expect(back.nights.first.siteNumber, '14');
    expect(back.nights.first.permitNumber, 'RSV-8891');
    expect(back, trip);
    expect(roundJson(back.toJson()), roundJson(trip.toJson()));
    expect(back.startDate, trip.startDate);
    expect(back.nights.map((n) => n.campName), ['Camp b', 'Camp a']);
    expect(back.nightDate(1), DateTime(2026, 12, 31));
    expect(back.packedCount, 1);
    expect(back.savedWeather(0), isNotNull);
    expect(back.savedWeather(1), isNotNull);

    // The same sources the itinerary uses resolve every link again.
    final src = TripLinkSources.device();
    final links = CampingTripMapContent.of(
      back,
      routes: await src.routes(),
      hikes: await src.hikes(),
      waypoints: await src.waypoints(),
    );
    expect(links.routes.map((r) => r.id), trip.routeIds);
    for (var i = 0; i < routes.length; i++) {
      expect(
        roundJson(links.routes[i].toJson()),
        roundJson(routes[i].toJson()),
      );
    }
    expect(links.hikes.map((h) => h.id), trip.hikeIds);
    expect(roundJson(links.hikes.single.toJson()), roundJson(hike.toJson()));
    expect(links.waypoints.map((w) => w.id), trip.waypointIds);
    expect(links.waypoints.map((Poi w) => w.typeId), [
      'parking',
      'camp',
      'water',
    ]);
    for (final d in back.days) {
      expect(
        resolveCampingLinks(d.routeIds, links.routes, (r) => r.id),
        hasLength(d.routeIds.length),
      );
      expect(
        resolveCampingLinks(d.hikeIds, links.hikes, (h) => h.id),
        hasLength(d.hikeIds.length),
      );
    }
    expect(links.summary, '2 camps · 3 routes · 3 waypoints');
    for (final p in back.photoPaths) {
      expect(photoIn(deviceB, p).readAsBytesSync(), photoBytes(p));
    }
  }

  test(
    'a planned camping trip round-trips with its links on Replace',
    () async {
      final trip = fullTrip();
      final file = await exportFromA(trip);
      final b = await startB();
      expect(await CampingStorageService().loadTrips(), isEmpty);
      await importInto(b, file, BackupImportMode.replace);
      await expectRestored(trip);
    },
  );

  for (final mode in [BackupImportMode.replace, BackupImportMode.merge]) {
    test('a completed trip with photos round-trips on ${mode.name}', () async {
      final trip = completedTrip();
      final file = await exportFromA(trip);
      final b = await startB();
      expect(photoIn(deviceB, 'ctrip-one.jpg').existsSync(), isFalse);
      await importInto(b, file, mode);
      await expectRestored(trip);
      final back = (await CampingStorageService().loadTrip(trip.id))!;
      expect(back.isCompleted, isTrue);
      expect(back.startedAt!.isAtSameMomentAs(trip.startedAt!), isTrue);
      expect(back.endedAt!.isAtSameMomentAs(trip.endedAt!), isTrue);
      expect(back.photoPaths, trip.photoPaths);
    });
  }

  for (final mode in [BackupImportMode.replace, BackupImportMode.merge]) {
    test('a night at a new My Camp keeps its link on ${mode.name}', () async {
      final camp = Campsite(
        id: 'my_from-picker',
        source: CampsiteSource.myCamp,
        name: 'Cove Spot',
        type: CampsiteType.primitiveDispersed,
        fee: CampsiteFee.free,
        lat: 45.25,
        lon: -63.75,
        agency: 'My Camp',
        notes: 'Flat ground',
        rating: 4,
        photoPath: 'my_from-picker.jpg',
        createdAt: DateTime(2026, 12, 29, 6),
      );
      final trip = campingPlan(nights: 0).withNights([
        CampingTripNight(
          id: 'n1',
          nightNumber: 1,
          campName: camp.name,
          lat: camp.lat,
          lon: camp.lon,
          campsiteId: camp.id,
          sourceLabel: camp.agency,
        ),
      ]);
      Hive.init('${deviceA.path}/hive');
      final a = makeService(deviceA);
      StarFinderPrefsStore.debugDirectoryPath = '${deviceA.path}/Documents';
      photoIn(deviceA, camp.photoPath!)
        ..createSync(recursive: true)
        ..writeAsBytesSync(photoBytes(camp.photoPath!));
      await CampingStorageService().saveMyCamp(camp);
      await CampingStorageService().saveTrip(trip);
      final file = (await a.export(
        passphrase: _pass,
        app: _app,
      )).copySync('${deviceB.path}/camp.atlix');
      await Hive.close();

      final b = await startB();
      expect(await CampingStorageService().loadMyCamps(), isEmpty);
      await importInto(b, file, mode);
      final back = (await CampingStorageService().loadMyCamps()).single;
      expect(roundJson(back.toJson()), roundJson(camp.toJson()));
      final night = (await CampingStorageService().loadTrip(
        trip.id,
      ))!.nights.single;
      expect(night.campsiteId, back.id);
      expect(night.campName, back.name);
      expect(night.lat, back.lat);
      expect(night.lon, back.lon);
      expect(night.sourceLabel, 'My Camp');
      expect(
        photoIn(deviceB, camp.photoPath!).readAsBytesSync(),
        photoBytes(camp.photoPath!),
      );
    });
  }

  test('merge keeps ids so trip links still resolve', () async {
    final trip = fullTrip();
    final file = await exportFromA(trip);
    final b = await startB();
    // The phone already has one of the routes and unrelated records.
    await GpxRouteService().save(routes.first);
    await GpxRouteService().save(linkRoute('local-route'));
    await PoiService().save(linkPoi('local-wp', 'cabin', 'Cabin'));
    await PoiService().save(pois[1]);
    await HikeTrackService().save(linkHike('local-hike'));
    await CampingStorageService().saveTrip(campingPlan());
    await importInto(b, file, BackupImportMode.merge);
    await expectRestored(trip);
    expect(await CampingStorageService().loadTrip('plan-1'), isNotNull);
    expect(await PoiService().loadAll(), hasLength(4));
  });
}
