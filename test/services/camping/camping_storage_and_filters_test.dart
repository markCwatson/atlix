import 'dart:io';

import 'package:atlix/models/camping_trip.dart';
import 'package:atlix/models/campsite.dart';
import 'package:atlix/services/camping/camping_storage_service.dart';
import 'package:atlix/services/sun_moon_calc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  late Directory tmpDir;
  late CampingStorageService storage;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('atlix_camping_test_');
    Hive.init(tmpDir.path);
    storage = CampingStorageService(boxPrefix: 't_${DateTime.now().microsecondsSinceEpoch}_');
  });

  tearDown(() async {
    await Hive.close();
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  test('offline areas save, list, query by bounds, and delete cleanly', () async {
    final area = OfflineCampingArea(
      id: 'area-banff',
      name: 'Banff NP',
      minLat: 51.0,
      minLon: -116.5,
      maxLat: 51.8,
      maxLon: -115.2,
      siteCount: 1,
      downloadedAt: DateTime(2026, 12, 26),
    );
    const site = Campsite(
      id: 'pc_cg_tunnel',
      source: CampsiteSource.parksCanada,
      name: 'Tunnel Mountain Village I',
      type: CampsiteType.developed,
      fee: CampsiteFee.fee,
      reservable: true,
      lat: 51.192,
      lon: -115.524,
      agency: 'Parks Canada',
    );
    await storage.saveOfflineArea(area, [site]);
    final areas = await storage.listOfflineAreas();
    expect(areas.length, 1);
    expect(areas.first.name, 'Banff NP');

    final inBounds = await storage.loadOfflineSitesInBounds(
      minLat: 51.0,
      minLon: -116.0,
      maxLat: 51.5,
      maxLon: -115.0,
    );
    expect(inBounds.length, 1);
    expect(inBounds.first.id, 'pc_cg_tunnel');

    await storage.deleteOfflineArea('area-banff');
    expect(await storage.listOfflineAreas(), isEmpty);
    expect(await storage.loadAllOfflineSites(), isEmpty);
  });

  test('My Camps persistence and referencedPhotoNames', () async {
    final camp = Campsite(
      id: 'my_1',
      source: CampsiteSource.myCamp,
      name: 'Quiet Ridge Pullout',
      type: CampsiteType.primitiveDispersed,
      fee: CampsiteFee.free,
      lat: 38.56,
      lon: -109.79,
      agency: 'My Camp',
      notes: 'Flat spot for two rigs',
      rating: 5,
      photoPath: 'camp_photo_1.jpg',
      createdAt: DateTime(2026, 12, 26),
    );
    await storage.saveMyCamp(camp);
    final loaded = await storage.loadMyCamps();
    expect(loaded.length, 1);
    expect(loaded.first.rating, 5);
    expect(await storage.referencedPhotoNames(), {'camp_photo_1.jpg'});

    await storage.deleteMyCamp('my_1');
    expect(await storage.loadMyCamps(), isEmpty);
  });

  test('CampingTrip persistence and default packing list', () async {
    final now = DateTime(2026, 12, 26);
    final trip = CampingTrip(
      id: 'trip_1',
      name: 'Moab Loop',
      nights: const [
        CampingTripNight(
          id: 'n1',
          nightNumber: 1,
          campName: 'Cowboy Camp',
          lat: 38.56,
          lon: -109.79,
        ),
      ],
      packingList: defaultCampingPackingList(),
      createdAt: now,
      updatedAt: now,
    );
    expect(trip.packingList.length, greaterThanOrEqualTo(10));
    await storage.saveTrip(trip);
    final trips = await storage.loadTrips();
    expect(trips.length, 1);
    expect(trips.first.nights.first.campName, 'Cowboy Camp');
  });

  test('CampsiteFilter matches free/fee, type, reservable, tent, RV', () {
    const freePrim = Campsite(
      id: '1',
      source: CampsiteSource.blm,
      name: 'Dispersed Mesa',
      type: CampsiteType.primitiveDispersed,
      fee: CampsiteFee.free,
      reservable: false,
      tent: true,
      rv: false,
      lat: 38.1,
      lon: -109.5,
      agency: 'BLM',
    );
    const feeDev = Campsite(
      id: '2',
      source: CampsiteSource.recreationGov,
      name: 'Pine Campground',
      type: CampsiteType.developed,
      fee: CampsiteFee.fee,
      reservable: true,
      tent: true,
      rv: true,
      lat: 39.5,
      lon: -105.5,
      agency: 'USFS',
    );

    const f1 = CampsiteFilter(
      feeFilter: CampsiteFeeFilter.freeOnly,
      typeFilter: CampsiteTypeFilter.primitiveOnly,
    );
    expect(f1.matches(freePrim), isTrue);
    expect(f1.matches(feeDev), isFalse);
    expect(f1.summary(), 'Free • Primitive');

    const f2 = CampsiteFilter(reservableOnly: true, rvOnly: true);
    expect(f2.matches(freePrim), isFalse);
    expect(f2.matches(feeDev), isTrue);
  });

  test('sortCampsitesByDistance orders closest first and excludes individual sites', () {
    const near = Campsite(
      id: 'near',
      source: CampsiteSource.blm,
      name: 'Near',
      type: CampsiteType.developed,
      lat: 44.65,
      lon: -63.58,
      agency: 'BLM',
    );
    const far = Campsite(
      id: 'far',
      source: CampsiteSource.blm,
      name: 'Far',
      type: CampsiteType.developed,
      lat: 45.20,
      lon: -64.10,
      agency: 'BLM',
    );
    const indiv = Campsite(
      id: 'indiv',
      source: CampsiteSource.parksCanada,
      name: 'Site 1',
      type: CampsiteType.individualSite,
      lat: 44.648,
      lon: -63.575,
      agency: 'Parks Canada',
    );
    final sorted = sortCampsitesByDistance(
      [far, indiv, near],
      fromLat: 44.6488,
      fromLon: -63.5752,
    );
    expect(sorted.map((e) => e.site.id).toList(), ['near', 'far']);
    expect(sorted.first.distanceMeters, lessThan(sorted.last.distanceMeters));
  });

  test('SunMoonCalc computes valid sunrise/sunset for Banff and Moab', () {
    final banffSun = SunMoonCalc.sunTimes(DateTime.utc(2026, 7, 15), 51.192, -115.524);
    expect(banffSun.sunrise, isNotNull);
    expect(banffSun.sunset, isNotNull);
    expect(banffSun.sunset!.isAfter(banffSun.sunrise!), isTrue);

    final moabSun = SunMoonCalc.sunTimes(DateTime.utc(2026, 12, 26), 38.56, -109.79);
    expect(moabSun.sunrise, isNotNull);
    expect(moabSun.sunset, isNotNull);
    expect(moabSun.dayLength!.inHours, inInclusiveRange(8, 11));
  });
}
