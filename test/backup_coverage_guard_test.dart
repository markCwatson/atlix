import 'dart:io';

import 'package:atlix/services/backup/backup_service.dart';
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
};

/// Deliberately excluded persistent files in getApplicationDocumentsDirectory().
/// (Photo folders are handled by SavedPhotoStore + BackupDomains.)
const _excludedDocumentsFiles = <String, String>{};

void main() {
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
}
