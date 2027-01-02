import 'dart:convert';
import 'dart:io';

import 'package:atlix/models/camping_trip.dart';
import 'package:atlix/models/hunting_spot.dart';
import 'package:atlix/services/backup/backup_service.dart';
import 'package:atlix/services/backup/backup_validation.dart';
import 'package:atlix/services/backup/share_data.dart';
import 'package:flutter_test/flutter_test.dart';

/// Deliberately excluded Hive boxes, each with a documented reason.
/// Adding a new Hive box anywhere under lib/ without either registering it in
/// [BackupDomains] or documenting its exclusion here fails this test.
const _excludedBoxes = <String, String>{
  'subscription_state':
      'StoreKit/Play entitlement cache; restored via Restore Purchases',
  'camping_offline_areas_v1':
      'Re-downloadable offline campsite area metadata',
  'camping_offline_sites_v1': 'Re-downloadable offline campsite area cache',
  'camping_cache_tiles_v1': 'Ephemeral Atlix VPS campsite tile cache',
};

/// Deliberately excluded keys in the shared 'settings' Hive box.
const _excludedSettingsKeys = <String, String>{
  'setback_disclaimer_vintage':
      'Safety/legal disclaimer acknowledgement per local pack vintage',
  'on_device_data_notice_acknowledged_v1':
      'First-launch on-device data notice acknowledgement, per installation',
  'last_known_location': 'Ephemeral last GPS fix',
  'last_map_viewport': 'Ephemeral last map camera viewport',
  'wayback_releases_v1':
      'Cached Esri Wayback release catalog, refetched when stale',
  'wayback_releases_ts_v1':
      'Timestamp of the cached Esri Wayback release catalog',
};

/// Deliberately excluded persistent files in getApplicationDocumentsDirectory().
/// (Photo folders are handled by SavedPhotoStore + BackupDomains.)
const _excludedDocumentsFiles = <String, String>{};

/// Backup domains deliberately left out of sharing with friends.
const _notShareable = <String, String>{
  'lines': 'Ballistic lines tied to the sender\'s weapon profiles',
  'weapon_profiles': 'Personal firearm profiles',
  'shotgun_calibrations': 'Personal pattern calibrations',
  'weather_profiles': 'Short-lived saved forecasts',
  'stand_groups': 'Local hunting-area stand groupings; individual stands are shared directly',
  'settings': 'Personal preferences must never change a friend\'s app',
};

void main() {
  test(
    'every backup domain is shareable or explicitly excluded from sharing',
    () {
      final all = BackupDomains.allIds.toSet();
      final shareable = ShareDomains.order.toSet();
      final undecided = all
          .where((d) => !shareable.contains(d) && !_notShareable.containsKey(d))
          .toList();
      expect(
        undecided,
        isEmpty,
        reason:
            'New backup domain(s) without a sharing decision. Add to '
            'ShareDomains.order (and remapLinks for any references) or '
            'document exclusion in _notShareable: ${undecided.join(', ')}',
      );
      expect(shareable.intersection(_notShareable.keys.toSet()), isEmpty);
      expect(all.containsAll(shareable), isTrue);
      expect(ShareDomains.summaryOrder.toSet(), shareable);
      for (final d in BackupDomains.lists.where(
        (d) => shareable.contains(d.id),
      )) {
        expect(ShareDomains.isKeyed(d.id), isFalse, reason: d.id);
        expect(
          ShareDomains.photoFields(d.id).toSet(),
          d.photoFields.map((f) => f.name).toSet(),
          reason: d.id,
        );
        if (d.photoFields.isNotEmpty) {
          expect(ShareDomains.usesWaypointPhotos(d.id), d.waypointPhotos);
        }
      }
      for (final d in BackupDomains.keyed.where(
        (d) => shareable.contains(d.id),
      )) {
        expect(ShareDomains.isKeyed(d.id), isTrue, reason: d.id);
        final key = (ShareDomains.wrap(d.id, 'x', {}) as Map)['key'];
        expect(key, '${d.prefixes.isEmpty ? '' : d.prefixes.single}x');
        expect(
          ShareDomains.photoFields(d.id).toSet(),
          d.photoFields.map((f) => f.name).toSet(),
          reason: d.id,
        );
        if (d.photoFields.isNotEmpty) {
          expect(ShareDomains.usesWaypointPhotos(d.id), d.waypointPhotos);
        }
      }
    },
  );

  test('every id reference in a shareable record is remapped', () {
    // Reference-like fields that point inside the same record or at a
    // catalogue rather than at another shareable item.
    const local = {'id', 'typeId', 'nightId', 'offlineRegionId'};
    final trip = CampingTrip(
      id: 't',
      name: 'T',
      nights: const [
        CampingTripNight(
          id: 'n',
          nightNumber: 1,
          campName: 'C',
          lat: 1,
          lon: 1,
          campsiteId: 'c',
        ),
      ],
      routeIds: const ['r'],
      hikeIds: const ['h'],
      waypointIds: const ['w'],
      days: const [
        CampingTripDay(dayNumber: 1, routeIds: ['r'], hikeIds: ['h']),
      ],
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    final r = remapLinks(
      'camping_trips',
      deepCopy(trip.toJson()),
      (t, id) => 'new-$id',
    );
    void walk(Object? v) {
      if (v is Map) {
        for (final e in v.entries) {
          final k = '${e.key}';
          if (!local.contains(k) && (k.endsWith('Id') || k.endsWith('Ids'))) {
            final vals = e.value is List ? e.value as List : [e.value];
            for (final x in vals) {
              expect('$x', startsWith('new-'), reason: k);
            }
          }
          walk(e.value);
        }
      } else if (v is List) {
        v.forEach(walk);
      }
    }

    walk(r);

    final spot = HuntingSpot(
      id: 'spot_1',
      standPoiId: 'stand_1',
      parkingPoiId: 'park_1',
      walkInRouteId: 'route_1',
      linkedPoiIds: const ['track_1', 'cam_1'],
      ballisticSolutions: [
        SpotBallisticSolution(
          id: 'sol_1',
          profileId: 'local_rifle_1',
          rifleName: '.308 Win',
          rangeYards: 200,
          shotAngleDeg: 0,
          dropInches: -3.2,
          dropMoa: 1.5,
          dropClicks: 6,
          windDriftInches: 2.1,
          windDriftMoa: 1.0,
          windDriftClicks: 4,
          createdAt: DateTime(2026),
        ),
      ],
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    final spotShared = forSharing('hunting_spots', deepCopy(spot.toJson()));
    final spotRemapped = remapLinks(
      'hunting_spots',
      spotShared,
      (t, id) => 'new-$id',
    );
    walk(spotRemapped);
  });

  test(
    'every Hive box in lib/ is covered by BackupDomains or explicitly excluded',
    () {
      final libDir = Directory('lib');
      expect(libDir.existsSync(), isTrue);

      final coveredBoxes = <String>{
        for (final d in BackupDomains.lists) d.box,
        for (final d in BackupDomains.keyed) d.box,
        for (final s in BackupDomains.settings)
          if (s.type != BackupBoxType.jsonFile) s.box,
      };

      final boxDeclRe = RegExp(
        r"(?:boxName|_boxName|_hiveBoxName|BoxName)\s*=\s*'([^']+)'",
      );
      final openBoxLiteralRe = RegExp(
        r"Hive\.(?:openBox|openLazyBox|box)(?:<[^>]+>)?\(\s*'([^']+)'",
      );

      final discovered = <String, Set<String>>{};
      for (final entity in libDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        if (entity.path.contains('services/backup/')) continue;
        final src = entity.readAsStringSync();
        for (final re in [boxDeclRe, openBoxLiteralRe]) {
          for (final m in re.allMatches(src)) {
            final name = m.group(1)!;
            discovered.putIfAbsent(name, () => {}).add(entity.path);
          }
        }
      }

      // Sanity check: guard actually found boxes.
      expect(discovered.length, greaterThanOrEqualTo(15));

      final uncovered = <String>[];
      for (final entry in discovered.entries) {
        if (!coveredBoxes.contains(entry.key) &&
            !_excludedBoxes.containsKey(entry.key)) {
          uncovered.add('${entry.key} (in ${entry.value.join(', ')})');
        }
      }

      expect(
        uncovered,
        isEmpty,
        reason:
            'New Hive box(es) found without backup coverage. Add to '
            'BackupDomains or document exclusion in _excludedBoxes: '
            '${uncovered.join('; ')}',
      );
    },
  );

  test(
    'every key written to the shared settings Hive box is covered or explicitly excluded',
    () {
      final libDir = Directory('lib');
      final coveredKeys = <String>{
        for (final s in BackupDomains.settings)
          if (s.box == 'settings') s.key,
      };

      final settingsBoxRe = RegExp("['\"]settings['\"]");
      final constKeyRe = RegExp(
        r"static\s+const\s+(?:String\s+)?(?:_?\w*[Kk]ey|key)\s*=\s*'([^']+)'",
      );
      final putLiteralRe = RegExp(r"box\.put\(\s*'([^']+)'");

      final discovered = <String, Set<String>>{};
      for (final entity in libDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        if (entity.path.contains('services/backup/')) continue;
        final src = entity.readAsStringSync();
        if (!settingsBoxRe.hasMatch(src)) continue;
        if (!src.contains('Hive.')) continue;

        for (final m in constKeyRe.allMatches(src)) {
          final k = m.group(1)!;
          if (k == 'settings') continue;
          discovered.putIfAbsent(k, () => {}).add(entity.path);
        }
        for (final m in putLiteralRe.allMatches(src)) {
          final k = m.group(1)!;
          discovered.putIfAbsent(k, () => {}).add(entity.path);
        }
      }

      // Sanity check: guard actually found settings keys.
      expect(discovered.length, greaterThanOrEqualTo(10));

      final uncovered = <String>[];
      for (final entry in discovered.entries) {
        if (!coveredKeys.contains(entry.key) &&
            !_excludedSettingsKeys.containsKey(entry.key)) {
          uncovered.add('${entry.key} (in ${entry.value.join(', ')})');
        }
      }

      expect(
        uncovered,
        isEmpty,
        reason:
            'New settings Hive key(s) found without backup coverage. Add to '
            'BackupDomains.settings or document exclusion in '
            '_excludedSettingsKeys: ${uncovered.join('; ')}',
      );
    },
  );

  test(
    'every persistent JSON file in Documents is covered by BackupDomains or explicitly excluded',
    () {
      final libDir = Directory('lib');
      final coveredFiles = <String>{
        for (final s in BackupDomains.settings)
          if (s.type == BackupBoxType.jsonFile) s.key,
      };

      final fileNameRe = RegExp(
        r"static\s+const\s+(?:String\s+)?fileName\s*=\s*'([^']+\.json)'",
      );

      final discovered = <String, Set<String>>{};
      for (final entity in libDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        if (entity.path.contains('services/backup/')) continue;
        final src = entity.readAsStringSync();
        if (!src.contains('getApplicationDocumentsDirectory')) continue;
        for (final m in fileNameRe.allMatches(src)) {
          discovered.putIfAbsent(m.group(1)!, () => {}).add(entity.path);
        }
      }

      expect(discovered, isNotEmpty);

      final uncovered = <String>[];
      for (final entry in discovered.entries) {
        if (!coveredFiles.contains(entry.key) &&
            !_excludedDocumentsFiles.containsKey(entry.key)) {
          uncovered.add('${entry.key} (in ${entry.value.join(', ')})');
        }
      }

      expect(
        uncovered,
        isEmpty,
        reason:
            'New Documents JSON file(s) found without backup coverage: '
            '${uncovered.join('; ')}',
      );
    },
  );

  test('camping trip plan fields ride along in the camping_trips domain', () {
    final domain = BackupDomains.keyed.firstWhere((d) => d.id == 'camping_trips');
    expect(domain.box, 'camping_trips_v1');
    final at = DateTime(2026, 12, 28, 9);
    final trip = CampingTrip(
      id: 't1',
      name: 'Plan',
      sleepingBagF: 10,
      checkFireRestrictions: true,
      fireNote: 'Check in',
      startDate: DateTime(2026, 12, 30),
      nights: const [
        CampingTripNight(
          id: 'n1',
          nightNumber: 1,
          campName: 'Lake',
          lat: 44.5,
          lon: -63.5,
          siteNumber: '3',
          permitNumber: 'X1',
        ),
      ],
      partyAdults: 2,
      partyKids: 2,
      partyDogs: 1,
      weatherByNight: [
        CampingNightWeather(
          nightId: 'n1',
          fetchedAt: at,
          dateKey: '2026-12-30',
          highF: 40,
          lowF: 25,
          weatherCode: 71,
          precipitationIn: 0.2,
          overnightLowF: 22,
          lat: 44.5,
          lon: -63.5,
        ),
      ],
      routeIds: const ['r1', 'r2'],
      hikeIds: const ['h1'],
      waypointIds: const ['w1', 'w2'],
      days: const [
        CampingTripDay(dayNumber: 1, note: 'Set up camp'),
        CampingTripDay(
          dayNumber: 2,
          note: 'Loop hike',
          routeIds: ['r1'],
          hikeIds: ['h1'],
        ),
      ],
      status: CampingTripStatus.completed,
      startedAt: DateTime(2026, 12, 30, 10),
      endedAt: DateTime(2026, 12, 31, 15),
      photoPaths: const ['ctrip-a.jpg', 'ctrip-b.jpg'],
      offlineRegionId: 'plan',
      createdAt: at,
      updatedAt: at,
    );
    final decoded = jsonDecode(jsonEncode(trip.toJson())) as Map<String, dynamic>;
    decodeKeyedValue('camping_trips', 't1', decoded);
    for (final field in [
      'routeIds',
      'hikeIds',
      'waypointIds',
      'days',
      'status',
      'startedAt',
      'endedAt',
      'photoPaths',
      'offlineRegionId',
    ]) {
      expect(decoded[field], isNotEmpty, reason: field);
    }
    expect(CampingTrip.fromJson(decoded), trip);
    expect(domain.waypointPhotos, isTrue);
    expect(decoded['sleepingBagF'], 10);
    expect(decoded['checkFireRestrictions'], isTrue);
    expect(decoded['fireNote'], 'Check in');
    expect((decoded['nights'] as List).single['siteNumber'], '3');
    expect((decoded['nights'] as List).single['permitNumber'], 'X1');
    expect(
      BackupService.photoNamesForFields(domain.photoFields, decoded),
      trip.photoPaths,
    );
  });
}
