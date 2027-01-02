import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:hive/hive.dart';
import 'package:path_provider/path_provider.dart';

import '../../models/hunting_spot.dart';
import '../coordinate_format_prefs.dart';
import '../gps_hud_prefs.dart';
import '../low_power_prefs.dart';
import '../saved_photo_store.dart';
import '../sky/sky_layers.dart';
import 'backup_container.dart';
import 'backup_validation.dart';
import 'share_data.dart';

/// How a Hive box was opened by the service that owns it. A box must always
/// be reopened with the same type or Hive throws.
enum BackupBoxType { string, stringList, untyped, jsonFile }

/// One photo-bearing field in a record.
class BackupPhotoField {
  final String name;
  final bool isList;
  const BackupPhotoField(this.name, {this.isList = false});
}

/// A list domain: one Hive key holding a JSON list of records with an id.
class BackupListDomain {
  final String id;
  final String label;
  final String box;
  final String key;
  final List<BackupPhotoField> photoFields;

  /// Which photo store the record photos live in.
  final bool waypointPhotos;

  const BackupListDomain({
    required this.id,
    required this.label,
    required this.box,
    required this.key,
    this.photoFields = const [],
    this.waypointPhotos = false,
  });
}

/// A keyed domain: one Hive key per record, under one of [prefixes] (or all
/// string keys in [box] when [prefixes] is empty).
class BackupKeyedDomain {
  final String id;
  final String label;
  final String box;
  final List<String> prefixes;
  final List<BackupPhotoField> photoFields;

  /// Which photo store the record photos live in.
  final bool waypointPhotos;

  const BackupKeyedDomain({
    required this.id,
    required this.label,
    required this.box,
    required this.prefixes,
    this.photoFields = const [],
    this.waypointPhotos = false,
  });
}

/// A single user preference stored under [key] in [box].
class BackupSetting {
  final String box;
  final String key;
  final BackupBoxType type;
  const BackupSetting(this.box, this.key, this.type);
  String get id => '$box/$key';
}

/// Every store that goes into a backup. Anything not listed here is left
/// out on purpose; see docs/atlix-backup-format.md for the full inventory.
class BackupDomains {
  BackupDomains._();

  static const lists = <BackupListDomain>[
    BackupListDomain(
      id: 'waypoint_folders',
      label: 'Waypoint folders',
      box: 'waypoint_folders',
      key: 'folders',
    ),
    BackupListDomain(
      id: 'stand_groups',
      label: 'Stand groups',
      box: 'stand_groups',
      key: 'groups',
    ),
    BackupListDomain(
      id: 'waypoints',
      label: 'Waypoints',
      box: 'poi_pins',
      key: 'pins',
      photoFields: [
        BackupPhotoField('photoPaths', isList: true),
        BackupPhotoField('photoPath'),
      ],
      waypointPhotos: true,
    ),
    BackupListDomain(
      id: 'track_ids',
      label: 'Track, scat & animal IDs',
      box: 'track_results',
      key: 'results',
      photoFields: [BackupPhotoField('imagePath')],
    ),
    BackupListDomain(
      id: 'plant_ids',
      label: 'Plant IDs',
      box: 'plant_results',
      key: 'results',
      photoFields: [BackupPhotoField('imagePath')],
    ),
    BackupListDomain(id: 'trips', label: 'Trips', box: 'trips', key: 'trips'),
    BackupListDomain(
      id: 'hikes',
      label: 'Recorded hikes',
      box: 'hike_tracks',
      key: 'tracks',
    ),
    BackupListDomain(
      id: 'lines',
      label: 'Saved lines & measurements',
      box: 'saved_lines',
      key: 'lines',
    ),
    BackupListDomain(
      id: 'weapon_profiles',
      label: 'Rifle & shotgun profiles',
      box: 'profiles',
      key: 'profile_list',
    ),
    BackupListDomain(
      id: 'weather_profiles',
      label: 'Saved weather',
      box: 'weather_profiles',
      key: 'profiles',
    ),
  ];

  static const keyed = <BackupKeyedDomain>[
    BackupKeyedDomain(
      id: 'gpx_routes',
      label: 'GPX routes',
      box: 'gpx_routes',
      prefixes: ['route:'],
    ),
    BackupKeyedDomain(
      id: 'shotgun_calibrations',
      label: 'Pattern calibrations',
      box: 'shotgun_calibrations',
      prefixes: ['cal_', 'sessions_'],
    ),
    BackupKeyedDomain(
      id: 'my_camps',
      label: 'My Camps',
      box: 'camping_my_camps_v1',
      prefixes: [],
      photoFields: [BackupPhotoField('photoPath')],
      waypointPhotos: true,
    ),
    BackupKeyedDomain(
      id: 'camping_trips',
      label: 'Camping trips',
      box: 'camping_trips_v1',
      prefixes: [],
      photoFields: [BackupPhotoField('photoPaths', isList: true)],
      waypointPhotos: true,
    ),
    BackupKeyedDomain(
      id: 'hunting_spots',
      label: 'Hunting spots',
      box: 'hunting_spots_v1',
      prefixes: [],
    ),
  ];

  static const settings = <BackupSetting>[
    BackupSetting('settings', 'units_system', BackupBoxType.untyped),
    BackupSetting('settings', 'units_temperature', BackupBoxType.untyped),
    BackupSetting('settings', 'activity_profile', BackupBoxType.untyped),
    BackupSetting('settings', 'back_to_camp_target', BackupBoxType.untyped),
    BackupSetting('settings', 'directions_maps_app', BackupBoxType.untyped),
    BackupSetting(
      'settings',
      'hike_calorie_body_weight_kg',
      BackupBoxType.untyped,
    ),
    BackupSetting(
      'settings',
      'hike_calorie_pack_weight_kg',
      BackupBoxType.untyped,
    ),
    BackupSetting('settings', 'hike_calorie_terrain', BackupBoxType.untyped),
    BackupSetting('settings', 'gps_hud_visible', BackupBoxType.untyped),
    BackupSetting('settings', 'gps_hud_collapsed', BackupBoxType.untyped),
    BackupSetting('settings', 'coordinate_format', BackupBoxType.untyped),
    BackupSetting('settings', 'low_power_mode', BackupBoxType.untyped),
    BackupSetting('settings', 'contour_lines_enabled', BackupBoxType.untyped),
    BackupSetting('settings', 'shaded_relief_enabled', BackupBoxType.untyped),
    BackupSetting('settings', 'slope_angle_enabled', BackupBoxType.untyped),
    BackupSetting('settings', 'naip_imagery_enabled', BackupBoxType.untyped),
    BackupSetting('settings', 'rain_radar_enabled', BackupBoxType.untyped),
    BackupSetting('settings', 'thermals_display_mode', BackupBoxType.untyped),
    BackupSetting('settings', 'hunt_forecast_species', BackupBoxType.untyped),
    BackupSetting('profiles', 'active_index', BackupBoxType.string),
    BackupSetting('gpx_routes', 'active_route_id', BackupBoxType.string),
    BackupSetting('waypoint_prefs', 'recent_types', BackupBoxType.string),
    BackupSetting('pattern_prefs', 'hidden_circles', BackupBoxType.stringList),
    BackupSetting(
      'file',
      StarFinderPrefsStore.fileName,
      BackupBoxType.jsonFile,
    ),
  ];

  static const settingsId = 'settings';
  static const settingsLabel = 'Settings & preferences';
  static const activeProfileSetting = 'profiles/active_index';

  /// Settings that point into a domain, keyed by setting id.
  static const settingOwners = <String, String>{
    activeProfileSetting: 'weapon_profiles',
    'gpx_routes/active_route_id': 'gpx_routes',
  };

  static Iterable<String> get allIds => [
    for (final d in lists) d.id,
    for (final d in keyed) d.id,
    settingsId,
  ];

  static String labelFor(String id) {
    for (final d in lists) {
      if (d.id == id) return d.label;
    }
    for (final d in keyed) {
      if (d.id == id) return d.label;
    }
    return id == settingsId ? settingsLabel : id;
  }

  static BackupSetting? settingFor(String box, String key) {
    for (final s in settings) {
      if (s.box == box && s.key == key) return s;
    }
    return null;
  }

  static BackupBoxType typeOfBox(String box) {
    if (box == 'settings') return BackupBoxType.untyped;
    if (box == 'pattern_prefs') return BackupBoxType.stringList;
    return BackupBoxType.string;
  }
}

Future<Box<dynamic>> _openBox(String name) async {
  switch (BackupDomains.typeOfBox(name)) {
    case BackupBoxType.string:
      return await Hive.openBox<String>(name);
    case BackupBoxType.stringList:
      return await Hive.openBox<List<String>>(name);
    case BackupBoxType.untyped:
      return await Hive.openBox(name);
    case BackupBoxType.jsonFile:
      throw ArgumentError('jsonFile setting is not a Hive box: $name');
  }
}

Object? _toJsonValue(Object? v) => v is List ? List<String>.from(v) : v;

Object? _toHiveValue(String box, Object? v) =>
    BackupDomains.typeOfBox(box) == BackupBoxType.stringList && v is List
    ? List<String>.from(v)
    : v;

/// The stable id used to match records on Merge. Records without an id
/// (very old builds) are matched by a hash of their content.
String stableIdOf(Map<String, dynamic> r) {
  final id = r['id'];
  if (id is String && id.isNotEmpty) return id;
  final digest = Sha256().toSync().hashSync(utf8.encode(jsonEncode(r)));
  return 'h:${base64Url.encode(digest.bytes)}';
}

/// Current payload schema (data/*.json and manifest.json) written by this
/// build. Bump it and add a step to [BackupMigrations] when it changes.
const backupSchemaVersion = 1;

typedef BackupMigration = Map<String, List<dynamic>> Function(
  Map<String, List<dynamic>> domains,
);

/// Upgrades the decoded domain records of an older backup to the current
/// schema, one version at a time.
class BackupMigrations {
  BackupMigrations._();

  /// steps[n] upgrades schema n to n + 1. Version 1 is the baseline.
  static final Map<int, BackupMigration> steps = {};

  static Map<String, List<dynamic>> migrate(
    int from,
    Map<String, List<dynamic>> domains, {
    int to = backupSchemaVersion,
    Map<int, BackupMigration>? using,
  }) {
    if (from > to) throw const BackupUnsupportedVersionException();
    if (from < 1) throw const BackupCorruptException();
    final table = using ?? steps;
    var d = domains;
    for (var v = from; v < to; v++) {
      final step = table[v];
      if (step == null) throw const BackupUnsupportedVersionException();
      d = step(d);
    }
    return d;
  }
}

enum BackupImportMode { merge, replace }

class BackupEstimate {
  final int dataBytes;
  final int photoBytes;
  final int photoCount;
  const BackupEstimate(this.dataBytes, this.photoBytes, this.photoCount);
  int total(bool includePhotos) => dataBytes + (includePhotos ? photoBytes : 0);
}

/// Information about the running app written into the header.
class BackupAppInfo {
  final String version;
  final String build;
  final String platform;
  const BackupAppInfo({
    required this.version,
    required this.build,
    required this.platform,
  });
}

/// A decrypted, validated backup ready to preview and apply.
class BackupSession {
  final BackupHeader header;
  final Map<String, dynamic> manifest;

  /// Records per domain id for the domains the backup contains, already
  /// migrated and decoded once through the app's models.
  final Map<String, List<dynamic>> domains;
  final Directory workDir;

  /// Extracted photos: media file name to file in [workDir].
  final Map<String, File> media;

  BackupSession(
    this.header,
    this.manifest,
    this.domains,
    this.workDir,
    this.media,
  );

  Map<String, int> get counts => {
    for (final e in domains.entries) e.key: e.value.length,
  };
  bool get isShare => header.isShare;
  int get photoCount => media.length;
  bool get includesPhotos => header.includesPhotos;
  DateTime? get createdAt =>
      DateTime.tryParse(header.json['createdAt'] as String? ?? '');

  Future<void> dispose() async {
    try {
      if (await workDir.exists()) await workDir.delete(recursive: true);
    } catch (_) {}
  }
}

class BackupImportResult {
  final Map<String, int> added;
  final Map<String, int> skipped;
  final int photosRestored;

  /// Resolved local record IDs per domain from a share import (both newly
  /// added and already-present duplicates), used to open the item on the map.
  final Map<String, List<String>> resolvedIds;

  const BackupImportResult(
    this.added,
    this.skipped,
    this.photosRestored, {
    this.resolvedIds = const {},
  });
}

/// Thrown by a test hook to simulate the app being killed mid-restore: the
/// in-process rollback is skipped so startup recovery can be tested.
@visibleForTesting
class BackupSimulatedCrash implements Exception {
  const BackupSimulatedCrash();
}

/// Checks that [bytes] can be written under [dir]. The default writes and
/// deletes a reservation file, which works the same on iOS and Android.
typedef BackupFreeSpaceCheck = Future<bool> Function(Directory dir, int bytes);

Future<bool> reserveSpaceProbe(Directory dir, int bytes) async {
  if (bytes <= 0) return true;
  final probe = File(
    '${dir.path}/.atlix_space_probe_${DateTime.now().microsecondsSinceEpoch}',
  );
  RandomAccessFile? raf;
  try {
    await dir.create(recursive: true);
    raf = await probe.open(mode: FileMode.write);
    final block = Uint8List(4 * 1024 * 1024);
    var left = bytes;
    while (left > 0) {
      final n = left < block.length ? left : block.length;
      await raf.writeFrom(block, 0, n);
      left -= n;
    }
    await raf.flush();
    return true;
  } on FileSystemException {
    return false;
  } finally {
    await raf?.close();
    try {
      if (await probe.exists()) await probe.delete();
    } catch (_) {}
  }
}

/// One precomputed Hive change.
class _Write {
  final String box;
  final String key;
  final Object? value;
  final bool delete;
  const _Write.put(this.box, this.key, this.value) : delete = false;
  const _Write.remove(this.box, this.key) : value = null, delete = true;
}

/// One precomputed JSON file change inside the app Documents directory.
class _FileWrite {
  final String fileName;
  final String? content;
  final bool delete;
  const _FileWrite.put(this.fileName, this.content) : delete = false;
  const _FileWrite.remove(this.fileName) : content = null, delete = true;
}

/// Everything [BackupService.apply] will do, worked out before any change.
class _Plan {
  final List<_Write> writes = [];
  final List<_FileWrite> fileWrites = [];
  final Map<String, int> added = {};
  final Map<String, int> skipped = {};

  /// Replace: per photo store, the full new folder contents (name to source).
  final Map<SavedPhotoStore, Map<String, File>> stagedFolders = {};

  /// Merge: per photo store, new files to add (name to source).
  final Map<SavedPhotoStore, Map<String, File>> addedPhotos = {};
  int photoBytes = 0;
  int photoCount = 0;
}

/// Builds, opens and applies `.atlix` backups.
class BackupService {
  static const fileMimeType = 'application/x-atlix';

  /// The MIME type builds up to 1.0.29+60 shared with; still accepted.
  static const legacyFileMimeType = 'application/vnd.markcwatson.atlix-backup';

  /// The iOS uniform type identifier declared in Info.plist.
  static const fileUti = 'dev.markcwatson.atlix.backup';
  static const extension = '.atlix';

  /// Free-space margin on top of what a step needs.
  static const spaceMargin = 20 * 1024 * 1024;

  /// Test-only stand-ins for the current schema version and its migrations.
  @visibleForTesting
  int? debugSchemaTarget;
  @visibleForTesting
  Map<int, BackupMigration>? debugMigrations;

  final SavedPhotoStore _photos;
  final SavedPhotoStore _waypointPhotos;
  final Future<Directory> Function() _tempDir;
  final Future<Directory> Function() _supportDir;
  final BackupFreeSpaceCheck? _hasSpace;
  final BackupKdfParams kdf;
  final int chunkSize;

  /// Test hook called at each restore stage; throwing [BackupSimulatedCrash]
  /// simulates a kill (no in-process rollback).
  @visibleForTesting
  Future<void> Function(String stage)? debugStageHook;

  BackupService({
    SavedPhotoStore? photos,
    SavedPhotoStore? waypointPhotos,
    Future<Directory> Function()? tempDir,
    Future<Directory> Function()? supportDir,
    BackupFreeSpaceCheck? freeSpaceCheck,
    this.kdf = BackupKdfParams.recommended,
    this.chunkSize = BackupContainer.defaultChunkSize,
  }) : _photos = photos ?? SavedPhotoStore.instance,
       _waypointPhotos = waypointPhotos ?? SavedPhotoStore.waypoints,
       _tempDir = tempDir ?? getTemporaryDirectory,
       _supportDir = supportDir ?? getApplicationSupportDirectory,
       _hasSpace = freeSpaceCheck;

  SavedPhotoStore _storeFor(BackupListDomain d) =>
      d.waypointPhotos ? _waypointPhotos : _photos;

  SavedPhotoStore _storeForKeyed(BackupKeyedDomain d) =>
      d.waypointPhotos ? _waypointPhotos : _photos;

  List<SavedPhotoStore> get _stores => [_photos, _waypointPhotos];

  static const _platform = MethodChannel('dev.markcwatson.atlix/backup_files');

  Future<void> _requireSpace(Directory dir, int bytes) async {
    final need = bytes + spaceMargin;
    final check = _hasSpace;
    final ok = check != null
        ? await check(dir, need)
        : await _defaultSpaceCheck(dir, need);
    if (!ok) throw const BackupInsufficientSpaceException();
  }

  /// Asks the OS for free space (iOS important-usage capacity, Android
  /// StatFs). Only if that isn't available, falls back to a reservation probe
  /// in the temp folder (same volume; never in Documents).
  Future<bool> _defaultSpaceCheck(Directory dir, int bytes) async {
    try {
      final free = await _platform.invokeMethod<int>('freeBytes', {
        'path': dir.path,
      });
      if (free != null && free >= 0) return free >= bytes;
    } catch (_) {
      // No native handler (tests, desktop) or an error: probe instead.
    }
    return reserveSpaceProbe(await _tempDir(), bytes);
  }

  // ── Reading the current device data ───────────────────────────────

  /// Records of every included domain, read straight from Hive.
  Future<Map<String, List<dynamic>>> readAll() async {
    final out = <String, List<dynamic>>{};
    for (final d in BackupDomains.lists) {
      out[d.id] = await _readList(d);
    }
    for (final d in BackupDomains.keyed) {
      final box = await _openBox(d.box);
      final keys = _prefixedKeys(box, d)..sort();
      out[d.id] = [
        for (final k in keys)
          if (box.get(k) is String)
            {'key': k, 'value': jsonDecode(box.get(k) as String)},
      ];
    }
    final settings = <dynamic>[];
    final docs = await _docsDir();
    for (final s in BackupDomains.settings) {
      if (s.type == BackupBoxType.jsonFile) {
        final f = File('${docs.path}/${s.key}');
        if (!await f.exists()) continue;
        try {
          settings.add({
            'box': s.box,
            'key': s.key,
            'value': jsonDecode(await f.readAsString()),
          });
        } catch (_) {}
        continue;
      }
      final box = await _openBox(s.box);
      if (!box.containsKey(s.key)) continue;
      settings.add({
        'box': s.box,
        'key': s.key,
        'value': _toJsonValue(box.get(s.key)),
      });
    }
    out[BackupDomains.settingsId] = settings;
    return out;
  }

  Future<List<dynamic>> _readList(BackupListDomain d) async {
    final box = await _openBox(d.box);
    final raw = box.get(d.key);
    return raw is String ? (jsonDecode(raw) as List) : <dynamic>[];
  }

  static List<String> _prefixedKeys(Box<dynamic> box, BackupKeyedDomain d) =>
      box.keys
          .whereType<String>()
          .where((k) => d.prefixes.isEmpty || d.prefixes.any(k.startsWith))
          .toList();

  /// Photo file names referenced by [record] for [fields].
  static List<String> photoNamesForFields(
    List<BackupPhotoField> fields,
    Map record,
  ) {
    final names = <String>[];
    for (final f in fields) {
      final v = record[f.name];
      if (f.isList && v is List) {
        names.addAll(v.whereType<String>().map(SavedPhotoStore.fileName));
      } else if (v is String && v.isNotEmpty) {
        names.add(SavedPhotoStore.fileName(v));
      }
    }
    return names.where((n) => n.isNotEmpty).toSet().toList();
  }

  /// Photo file names referenced by [record] for list domain [d].
  static List<String> photoNames(BackupListDomain d, Map record) =>
      photoNamesForFields(d.photoFields, record);

  static List<String> _rawPhotoValuesForFields(
    List<BackupPhotoField> fields,
    Map record,
  ) {
    final out = <String>[];
    for (final f in fields) {
      final v = record[f.name];
      if (f.isList && v is List) {
        out.addAll(v.whereType<String>());
      } else if (v is String && v.isNotEmpty) {
        out.add(v);
      }
    }
    return out;
  }

  /// Rewrites photo fields to bare file names (or drops waypoint photos when
  /// photos are excluded).
  static Map<String, dynamic> _normalisePhotosForFields(
    List<BackupPhotoField> fields,
    bool waypointPhotos,
    Map<String, dynamic> r, {
    required bool includePhotos,
  }) {
    if (fields.isEmpty) return r;
    final out = Map<String, dynamic>.from(r);
    final keep = includePhotos || !waypointPhotos;
    for (final f in fields) {
      final v = out[f.name];
      if (f.isList && v is List) {
        out[f.name] = keep
            ? [
                for (final p in v.whereType<String>())
                  SavedPhotoStore.fileName(p),
              ]
            : <String>[];
      } else if (v is String) {
        out[f.name] = keep ? SavedPhotoStore.fileName(v) : null;
      }
    }
    return out;
  }

  static Map<String, dynamic> _normalisePhotos(
    BackupListDomain d,
    Map<String, dynamic> r, {
    required bool includePhotos,
  }) => _normalisePhotosForFields(
    d.photoFields,
    d.waypointPhotos,
    r,
    includePhotos: includePhotos,
  );

  /// Photos the records reference, found wherever they are (store, legacy
  /// folders, old absolute paths, temp: the same search the services use).
  Future<Map<String, File>> _collectPhotos(
    Map<String, List<dynamic>> raw,
  ) async {
    final files = <String, File>{};
    Future<void> collect(
      SavedPhotoStore store,
      List<BackupPhotoField> fields,
      Map record,
      String id,
    ) async {
      for (final value in _rawPhotoValuesForFields(fields, record)) {
        final name = SavedPhotoStore.fileName(value);
        if (name.isEmpty || files.containsKey(name)) continue;
        final adopted = await store.adopt(value, id);
        final f = await store.find(adopted ?? name);
        if (f != null) files[name] = f;
      }
    }

    for (final d in BackupDomains.lists) {
      if (d.photoFields.isEmpty) continue;
      final store = _storeFor(d);
      for (final r in raw[d.id] ?? const []) {
        final m = r as Map;
        await collect(store, d.photoFields, m, '${m['id']}');
      }
    }
    for (final d in BackupDomains.keyed) {
      if (d.photoFields.isEmpty) continue;
      final store = _storeForKeyed(d);
      for (final r in raw[d.id] ?? const []) {
        final m = r as Map;
        final val = m['value'];
        if (val is Map) {
          await collect(store, d.photoFields, val, '${m['key']}');
        }
      }
    }
    return files;
  }

  Future<BackupEstimate> estimate() async {
    final data = await readAll();
    final dataBytes = utf8.encode(jsonEncode(data)).length;
    final photos = await _collectPhotos(data);
    var photoBytes = 0;
    for (final f in photos.values) {
      photoBytes += await f.length();
    }
    return BackupEstimate(dataBytes, photoBytes, photos.length);
  }

  // ── Export ────────────────────────────────────────────────────────

  /// Writes an encrypted backup to the temp directory and returns it. The
  /// caller shares it and then deletes it.
  ///
  /// An empty [passphrase] uses the built-in default key. With [share], only
  /// the selected items and what they link to go into a share file.
  Future<File> export({
    required String passphrase,
    required BackupAppInfo app,
    bool includePhotos = true,
    DateTime? now,
    BackupProgress? onProgress,
    ShareSelection? share,
  }) async {
    onProgress?.call('prepare', null);
    final createdAt = (now ?? DateTime.now()).toUtc();
    final all = await readAll();
    final raw = share == null ? all : collectShareRecords(all, share);
    if (share != null && raw.isEmpty) {
      throw const BackupCorruptException(
        'Nothing to share. The selected items are no longer on this phone.',
      );
    }
    final protected = passphrase.isNotEmpty;
    final photos = includePhotos
        ? await _collectPhotos(raw)
        : const <String, File>{};
    final data = <String, List<dynamic>>{};
    final missing = <String>{};
    for (final d in BackupDomains.lists) {
      if (!raw.containsKey(d.id)) continue;
      data[d.id] = [
        for (final r in raw[d.id]!)
          _normalisePhotos(
            d,
            (r as Map).cast<String, dynamic>(),
            includePhotos: includePhotos,
          ),
      ];
      if (includePhotos) {
        for (final r in data[d.id]!) {
          for (final n in photoNames(d, r as Map)) {
            if (!photos.containsKey(n)) missing.add(n);
          }
        }
      }
    }
    for (final d in BackupDomains.keyed) {
      if (!raw.containsKey(d.id)) continue;
      if (d.photoFields.isEmpty) {
        data[d.id] = raw[d.id]!;
        continue;
      }
      data[d.id] = [
        for (final r in raw[d.id]!)
          {
            'key': (r as Map)['key'],
            'value': r['value'] is Map
                ? _normalisePhotosForFields(
                    d.photoFields,
                    d.waypointPhotos,
                    (r['value'] as Map).cast<String, dynamic>(),
                    includePhotos: includePhotos,
                  )
                : r['value'],
          },
      ];
      if (includePhotos) {
        for (final r in data[d.id]!) {
          final val = (r as Map)['value'];
          if (val is Map) {
            for (final n in photoNamesForFields(d.photoFields, val)) {
              if (!photos.containsKey(n)) missing.add(n);
            }
          }
        }
      }
    }
    if (share == null) {
      data[BackupDomains.settingsId] = raw[BackupDomains.settingsId]!;
    }
    final kindFields = <String, dynamic>{
      'kind': share == null
          ? BackupContainer.kindBackup
          : BackupContainer.kindShare,
      if (share != null) 'itemTypes': data.keys.toList(),
    };

    final tmp = await _tempDir();
    var photoBytes = 0;
    for (final f in photos.values) {
      photoBytes += await f.length();
    }
    final dataJson = {
      for (final e in data.entries)
        'data/${e.key}.json': jsonEncode({
          'domain': e.key,
          'schemaVersion': backupSchemaVersion,
          'records': e.value,
        }),
    };
    final dataBytes = dataJson.values.fold<int>(0, (a, s) => a + s.length);
    // Zip + encrypted copy both sit in temp until shared.
    await _requireSpace(tmp, 2 * (photoBytes + dataBytes));

    final stamp = createdAt.toIso8601String().substring(0, 10);
    final work = await Directory(tmp.path).createTemp('atlix_export_');
    final zipPath = '${work.path}/payload.zip';
    final out = File(
      '${tmp.path}/Atlix-${share == null ? 'backup' : 'share'}-$stamp$extension',
    );
    try {
      final manifestBase = {
        'format': 'atlix-backup',
        ...kindFields,
        'schemaVersion': backupSchemaVersion,
        'createdAt': createdAt.toIso8601String(),
        'app': {'version': app.version, 'build': app.build},
        'platform': app.platform,
        'includesPhotos': includePhotos,
        'counts': {for (final e in data.entries) e.key: e.value.length},
        'photoCount': photos.length,
        'missingPhotos': (missing.toList()..sort()),
      };
      final photoPaths = {for (final e in photos.entries) e.key: e.value.path};
      onProgress?.call('zip', null);
      // Hashing and zip CRC are CPU heavy: build the zip off the UI isolate.
      await Isolate.run(
        () => _buildZip(zipPath, dataJson, photoPaths, manifestBase),
      );
      await encryptBackupFile(
        plain: File(zipPath),
        out: out,
        passphrase: protected ? passphrase : BackupContainer.defaultKey,
        params: protected ? kdf : _defaultKeyKdf,
        chunkSize: chunkSize,
        onProgress: onProgress,
        version: share == null
            ? BackupContainer.containerVersion
            : BackupContainer.shareContainerVersion,
        headerFields: {
          'format': 'atlix-backup',
          'headerVersion': BackupContainer.headerVersion,
          ...kindFields,
          'passphraseProtected': protected,
          'schemaVersion': backupSchemaVersion,
          'app': {'version': app.version, 'build': app.build},
          'platform': app.platform,
          'createdAt': createdAt.toIso8601String(),
          'includesPhotos': includePhotos,
        },
      );
      return out;
    } catch (_) {
      if (await out.exists()) await out.delete();
      rethrow;
    } finally {
      // The plaintext zip never outlives the export.
      if (await work.exists()) await work.delete(recursive: true);
    }
  }

  /// The default key is public, so a costly derivation buys nothing.
  BackupKdfParams get _defaultKeyKdf => BackupKdfParams(
    memoryKiB: kdf.memoryKiB < 1024 ? kdf.memoryKiB : 1024,
    iterations: 1,
    parallelism: 1,
  );

  /// What a share of [selection] would hold, per domain.
  Future<Map<String, int>> shareCounts(ShareSelection selection) async {
    final picked = collectShareRecords(await readAll(), selection);
    return {for (final e in picked.entries) e.key: e.value.length};
  }

  // ── Import ────────────────────────────────────────────────────────

  /// Tries the built-in default key. Returns null when the user has to enter
  /// a passphrase: the default key doesn't fit, or the header says one was
  /// set.
  Future<BackupSession?> openWithDefaultKey(
    File file, {
    BackupProgress? onProgress,
  }) async {
    final header = await readBackupHeader(file);
    final BackupSession s;
    try {
      s = await open(file, BackupContainer.defaultKey, onProgress: onProgress);
    } on BackupWrongPassphraseException {
      return null;
    }
    if (header.passphraseProtected == true) {
      await s.dispose();
      return null;
    }
    return s;
  }

  /// Decrypts, verifies and validates [file]. Throws a [BackupException]
  /// with a user-facing message on any problem; nothing on the device
  /// changes here.
  Future<BackupSession> open(
    File file,
    String passphrase, {
    BackupProgress? onProgress,
  }) async {
    final tmp = await _tempDir();
    final size = await file.length();
    // Decrypted zip + extracted photos.
    await _requireSpace(tmp, 2 * size);
    final work = await Directory(tmp.path).createTemp('atlix_import_');
    final zipFile = File('${work.path}/payload.zip');
    try {
      final header = await decryptBackupFile(
        file: file,
        out: zipFile,
        passphrase: passphrase,
        onProgress: onProgress,
      );
      onProgress?.call('verify', null);
      final mediaDir = '${work.path}/media';
      final zipPath = zipFile.path;
      final extracted = await Isolate.run(() => _extractZip(zipPath, mediaDir));
      await zipFile.delete();
      final manifest = (extracted['manifest'] as Map).cast<String, dynamic>();
      final schema = (manifest['schemaVersion'] as num?)?.toInt() ?? 0;
      if (schema > backupSchemaVersion) {
        throw const BackupUnsupportedVersionException();
      }
      final data = (extracted['data'] as Map).cast<String, String>();
      final media = {
        for (final e in (extracted['media'] as Map).entries)
          e.key as String: File(e.value as String),
      };
      final domains = <String, List<dynamic>>{};
      final known = BackupDomains.allIds.toSet();
      for (final e in data.entries) {
        final Map<String, dynamic> j;
        try {
          j = (jsonDecode(e.value) as Map).cast<String, dynamic>();
        } catch (_) {
          throw const BackupCorruptException();
        }
        final id = j['domain'];
        // Entry name and content must agree.
        if (id is! String || e.key != 'data/$id.json') {
          throw const BackupCorruptException();
        }
        if (!known.contains(id)) continue; // newer, unknown domain: ignored
        final records = j['records'];
        if (records is! List) throw const BackupCorruptException();
        domains[id] = records;
      }
      // Counts describe the data as written, so check them before migrating.
      _checkCounts(domains, manifest);
      final migrated = BackupMigrations.migrate(
        schema,
        domains,
        to: debugSchemaTarget ?? backupSchemaVersion,
        using: debugMigrations,
      );
      final manifestKind = manifest['kind'] ?? BackupContainer.kindBackup;
      if (manifestKind != header.kind) throw const BackupCorruptException();
      _validate(migrated, manifest, media, header.includesPhotos);
      if (header.isShare) {
        migrated.removeWhere((id, _) => !ShareDomains.isShareable(id));
      }
      return BackupSession(header, manifest, migrated, work, media);
    } catch (e) {
      if (await work.exists()) await work.delete(recursive: true);
      if (e is BackupException) rethrow;
      debugPrint('[BackupService] open failed: $e');
      throw const BackupCorruptException();
    }
  }

  static const _unreadable = BackupCorruptException(
    "This backup contains data this version of Atlix can't read, so "
    'nothing was restored.',
  );

  /// Validates every record before anything is written: records decode
  /// through the app's models, settings have the right types, counts match
  /// the manifest and every referenced photo is present.
  /// Per-domain record counts must match the manifest. Runs on the data as
  /// stored in the file (before migrations change record counts).
  static void _checkCounts(
    Map<String, List<dynamic>> domains,
    Map<String, dynamic> manifest,
  ) {
    final counts = (manifest['counts'] as Map?)?.cast<String, dynamic>();
    for (final e in domains.entries) {
      final expected = counts?[e.key];
      if (expected is! num || expected.toInt() != e.value.length) {
        throw const BackupCorruptException();
      }
    }
  }

  static void _validate(
    Map<String, List<dynamic>> domains,
    Map<String, dynamic> manifest,
    Map<String, File> media,
    bool includesPhotos,
  ) {
    final missing = {
      ...((manifest['missingPhotos'] as List?) ?? const []).whereType<String>(),
    };
    try {
      for (final d in BackupDomains.lists) {
        for (final r in domains[d.id] ?? const []) {
          if (r is! Map) throw _unreadable;
          final m = r.cast<String, dynamic>();
          decodeListRecord(d.id, m);
          if (includesPhotos) {
            for (final n in photoNames(d, m)) {
              if (!media.containsKey(n) && !missing.contains(n)) {
                throw const BackupCorruptException();
              }
            }
          }
        }
      }
      for (final d in BackupDomains.keyed) {
        final spotKeys = <String>{};
        for (final r in domains[d.id] ?? const []) {
          if (r is! Map) throw _unreadable;
          final key = r['key'];
          if (key is! String ||
              key.isEmpty ||
              (d.prefixes.isNotEmpty && !d.prefixes.any(key.startsWith))) {
            throw _unreadable;
          }
          decodeKeyedValue(d.id, key, r['value']);
          if (d.id == 'hunting_spots' && !spotKeys.add(key)) throw _unreadable;
          if (includesPhotos && d.photoFields.isNotEmpty && r['value'] is Map) {
            for (final n in photoNamesForFields(
              d.photoFields,
              r['value'] as Map,
            )) {
              if (!media.containsKey(n) && !missing.contains(n)) {
                throw const BackupCorruptException();
              }
            }
          }
        }
      }
      final seen = <String>{};
      for (final r in domains[BackupDomains.settingsId] ?? const []) {
        if (r is! Map) throw _unreadable;
        final box = r['box'], key = r['key'];
        if (box is! String || key is! String) throw _unreadable;
        if (BackupDomains.settingFor(box, key) == null) continue;
        if (!seen.add('$box/$key')) throw _unreadable;
        if (!isValidSettingValue(box, key, r['value'])) throw _unreadable;
      }
    } on BackupException {
      rethrow;
    } catch (_) {
      throw _unreadable;
    }
  }

  // ── Apply (transactional) ─────────────────────────────────────────

  Future<Directory> _restoreDir() async =>
      Directory('${(await _supportDir()).path}/backup_restore');

  Future<Directory> _docsDir() async => (await _photos.photosDir()).parent;

  /// Live + legacy folder paths of a photo store.
  Future<List<String>> _storeDirs(SavedPhotoStore s) async {
    final docs = (await s.photosDir()).parent.path;
    return [
      for (final f in [s.folder, ...s.legacy]) '$docs/$f',
    ];
  }

  /// Writes [session] into this device's storage, all or nothing.
  ///
  /// Everything is validated and computed first. Then the keys being changed
  /// are snapshotted to a flushed rollback file, a journal is written, photo
  /// folders are swapped by rename and the Hive writes run. Any failure puts
  /// the snapshot and folders back; a kill mid-way is undone by
  /// [recoverInterruptedRestore] at the next start.
  Future<BackupImportResult> apply(
    BackupSession session,
    BackupImportMode mode, {
    BackupProgress? onProgress,
  }) async {
    if (session.isShare) {
      return importShare(session, onProgress: onProgress);
    }
    return _apply(session, mode, onProgress: onProgress);
  }

  /// Adds a share file's items to this phone. Nothing already here is
  /// changed or deleted. An item whose id is taken is skipped when it is the
  /// same item, and otherwise added as a copy under a new id, with every
  /// link inside the share moved to that new id.
  Future<BackupImportResult> importShare(
    BackupSession session, {
    BackupProgress? onProgress,
  }) async {
    onProgress?.call('prepare', null);
    final local = await readAll();
    final hashes = <String, String>{};
    Future<String?> hashOf(File? f) async {
      if (f == null) return null;
      final known = hashes[f.path];
      if (known != null) return known;
      final path = f.path;
      return hashes[path] = await Isolate.run(() => _hashFileSync(path));
    }

    SavedPhotoStore storeOf(String d) =>
        ShareDomains.usesWaypointPhotos(d) ? _waypointPhotos : _photos;

    // Photo names already used on this phone, per store.
    final usedPhotos = <SavedPhotoStore, Set<String>>{
      _photos: {},
      _waypointPhotos: {},
    };
    for (final d in BackupDomains.lists) {
      for (final r in local[d.id] ?? const []) {
        usedPhotos[_storeFor(d)]!.addAll(photoNames(d, r as Map));
      }
    }
    for (final d in BackupDomains.keyed) {
      for (final r in local[d.id] ?? const []) {
        final v = (r as Map)['value'];
        if (v is Map) {
          usedPhotos[_storeForKeyed(d)]!.addAll(
            photoNamesForFields(d.photoFields, v),
          );
        }
      }
    }

    final localById = <String, Map<String, Map<String, dynamic>>>{
      for (final d in ShareDomains.order)
        d: {
          for (final e in local[d] ?? const [])
            ShareDomains.idOf(d, e): ShareDomains.recordOf(d, e),
        },
    };

    Future<String> fingerprint(
      String d,
      Map<String, dynamic> r, {
      required bool incoming,
    }) async {
      final c = forSharing(d, ShareDomains.canonical(d, r));
      c.remove('id');
      if (d == 'camping_trips') {
        // Opening a trip refreshes its forecast.
        c.remove('weatherByNight');
        c.remove('updatedAt');
      } else if (d == 'hunting_spots') {
        c.remove('updatedAt');
      }
      final content = <String, String>{};
      for (final n in photosOf(d, c)) {
        final f = incoming ? session.media[n] : await storeOf(d).find(n);
        content[n] = await hashOf(f) ?? 'missing';
      }
      mapPhotos(d, c, (n) => content[n] ?? 'missing');
      return sha256Hex(utf8.encode(stableJson(c)));
    }

    final remap = <String, Map<String, String>>{};
    final out = <String, List<dynamic>>{};
    final media = <String, File>{};
    final skipped = <String, int>{};
    final added = <String, int>{};

    String? link(String target, String id) {
      final mapped = remap[target]?[id];
      if (mapped != null) return mapped;
      // Not part of this share: never attach to an unrelated local item.
      if (localById[target]!.containsKey(id)) return null;
      return target == 'my_camps' ? id : null;
    }

    for (final d in ShareDomains.order) {
      final entries = session.domains[d];
      if (entries == null) continue;
      final here = localById[d]!;
      final map = remap[d] = {};
      final list = out[d] = <dynamic>[];
      var skip = 0;
      final store = storeOf(d);
      for (final e in entries) {
        final id = ShareDomains.idOf(d, e);
        if (map.containsKey(id)) {
          skip++;
          continue;
        }
        final r = forSharing(d, deepCopy(ShareDomains.recordOf(d, e)));
        r['id'] = id;
        if (d == 'hunting_spots') {
          final stand = r['standPoiId'];
          // A spot without its shared stand must never attach to a local pin.
          if (stand is! String || remap['waypoints']?[stand] == null) {
            skip++;
            continue;
          }
        }
        final same = here[id];
        if (same != null) {
          // The very same item already on this phone, links and all.
          final asIs = remapLinks(d, deepCopy(r), (t, x) => remap[t]?[x] ?? x);
          try {
            if (await fingerprint(d, asIs, incoming: true) ==
                await fingerprint(d, same, incoming: false)) {
              map[id] = id;
              skip++;
              continue;
            }
          } catch (_) {}
        }
        remapLinks(d, r, link);
        mapPhotos(d, r, (n) => n);
        final print = await fingerprint(d, r, incoming: true);

        var target = id;
        var duplicate = false;
        for (var attempt = 0; here.containsKey(target); attempt++) {
          String? theirs;
          try {
            theirs = await fingerprint(d, here[target]!, incoming: false);
          } catch (_) {}
          if (theirs == print) {
            duplicate = true;
            break;
          }
          target = copyIdFor(d, id, print, attempt);
        }
        map[id] = target;
        if (duplicate) {
          skip++;
          continue;
        }

        r['id'] = target;
        final names = <String, String>{};
        for (final n in photosOf(d, r)) {
          final src = session.media[n];
          var name = n;
          final used = usedPhotos[store]!;
          if (src == null) {
            // Missing on the sender's phone: don't pick up a local file.
            if (used.contains(name) || await store.find(name) != null) {
              name = copyPhotoName(n, '$d/$target/$n');
            }
          } else {
            var attempt = 0;
            while (used.contains(name) ||
                media.containsKey(name) ||
                await store.find(name) != null) {
              name = copyPhotoName(n, '$d/$target/$n/${attempt++}');
            }
            media[name] = src;
          }
          used.add(name);
          names[n] = name;
        }
        mapPhotos(d, r, (n) => names[n] ?? n);
        here[target] = r;
        list.add(ShareDomains.wrap(d, target, r));
      }
      added[d] = list.length;
      skipped[d] = skip;
    }

    final merged = BackupSession(
      session.header,
      session.manifest,
      out,
      session.workDir,
      media,
    );
    final result = await _apply(
      merged,
      BackupImportMode.merge,
      onProgress: onProgress,
    );
    if (out.containsKey('hunting_spots')) {
      // The restore plan merges spots that share a stand into one spot.
      final applied = result.added['hunting_spots'] ?? 0;
      final combined = result.skipped['hunting_spots'] ?? 0;
      added['hunting_spots'] = applied;
      skipped['hunting_spots'] = (skipped['hunting_spots'] ?? 0) + combined;
    }
    final resolvedIds = <String, List<String>>{
      for (final e in remap.entries)
        if (e.value.isNotEmpty) e.key: e.value.values.toList(),
    };
    return BackupImportResult(
      added,
      skipped,
      result.photosRestored,
      resolvedIds: resolvedIds,
    );
  }

  Future<BackupImportResult> _apply(
    BackupSession session,
    BackupImportMode mode, {
    BackupProgress? onProgress,
  }) async {
    onProgress?.call('prepare', null);
    final plan = await _buildPlan(session, mode);
    final docs = await _docsDir();
    await _requireSpace(docs, plan.photoBytes);

    final restore = await _restoreDir();
    await restore.create(recursive: true);
    final rollbackFile = File('${restore.path}/rollback.json');
    final journal = File('${restore.path}/journal.json');

    // Snapshot every key the plan touches.
    final entries = <Map<String, dynamic>>[];
    final touched = <String>{};
    for (final w in plan.writes) {
      if (!touched.add('${w.box}\u0000${w.key}')) continue;
      final box = await _openBox(w.box);
      entries.add({
        'box': w.box,
        'key': w.key,
        'exists': box.containsKey(w.key),
        'value': _toJsonValue(box.get(w.key)),
      });
    }
    final photoDirs = <String>[
      for (final s in plan.stagedFolders.keys) ...await _storeDirs(s),
    ];
    // Folders that don't exist yet: removed again on rollback.
    final newDirs = <String>[
      for (final p in photoDirs)
        if (!await Directory(p).exists()) p,
    ];
    final addedFiles = <String>[];
    for (final e in plan.addedPhotos.entries) {
      final dir = await e.key.photosDir();
      if (!await dir.exists()) newDirs.add(dir.path);
      for (final n in e.value.keys) {
        addedFiles.add('${dir.path}/$n');
      }
    }
    final fileSnapshots = <Map<String, dynamic>>[];
    for (final fw in plan.fileWrites) {
      final f = File('${docs.path}/${fw.fileName}');
      final exists = await f.exists();
      fileSnapshots.add({
        'path': f.path,
        'exists': exists,
        if (exists) 'content': await f.readAsString(),
      });
    }
    await _writeFlushed(
      rollbackFile,
      jsonEncode({
        'entries': entries,
        'files': fileSnapshots,
        'photoDirs': photoDirs,
        'addedFiles': addedFiles,
        'newDirs': newDirs,
      }),
    );
    await _writeFlushed(
      journal,
      jsonEncode({
        'state': 'applying',
        'mode': mode.name,
        'ts': DateTime.now().toUtc().toIso8601String(),
      }),
    );

    try {
      onProgress?.call('photos', null);
      await _applyPhotos(plan);
      await debugStageHook?.call('photos');
      onProgress?.call('data', null);
      final boxes = <String, Box<dynamic>>{};
      var n = 0;
      for (final w in plan.writes) {
        final box = boxes[w.box] ??= await _openBox(w.box);
        if (w.delete) {
          await box.delete(w.key);
        } else {
          await box.put(w.key, w.value);
        }
        await debugStageHook?.call('write:${n++}');
      }
      for (final b in boxes.values) {
        await b.flush();
      }
      for (final fw in plan.fileWrites) {
        final f = File('${docs.path}/${fw.fileName}');
        if (fw.delete) {
          if (await f.exists()) await f.delete();
        } else {
          await _writeFlushed(f, fw.content!);
        }
      }
      await debugStageHook?.call('before-commit');
      await _writeFlushed(journal, jsonEncode({'state': 'committed'}));
    } on BackupSimulatedCrash {
      rethrow;
    } catch (e) {
      debugPrint('[BackupService] apply failed, rolling back: $e');
      await _rollback();
      if (e is BackupException) rethrow;
      throw const BackupRestoreFailedException();
    }
    // The data is committed. A cleanup problem must not report failure; the
    // journal says committed, so the next launch finishes the cleanup.
    try {
      await debugStageHook?.call('after-commit');
      await _finishCommitted();
    } catch (e) {
      debugPrint('[BackupService] cleanup after commit failed: $e');
    }
    StarFinderPrefsStore.clearMemoryCache();
    if (Hive.isBoxOpen(GpsHudPrefs.boxName)) {
      await GpsHudPrefs.instance.load();
    }
    if (Hive.isBoxOpen(LowPowerPrefs.boxName)) {
      await LowPowerPrefs.instance.load();
    }
    if (Hive.isBoxOpen(CoordinateFormatPrefs.boxName)) {
      await CoordinateFormatPrefs.instance.load();
    }
    return BackupImportResult(plan.added, plan.skipped, plan.photoCount);
  }

  /// Writes [text] to [f] atomically: a flushed temp file renamed over it,
  /// so a crash leaves either the old or the new contents, never a torn file.
  static Future<void> _writeFlushed(File f, String text) async {
    final tmp = File('${f.path}.tmp');
    final raf = await tmp.open(mode: FileMode.write);
    try {
      await raf.writeString(text);
      await raf.flush();
    } finally {
      await raf.close();
    }
    await tmp.rename(f.path);
  }

  Future<void> _applyPhotos(_Plan plan) async {
    // Replace: build each store's new folder in *.staging, move the live
    // and legacy folders to *.rollback, then rename staging to live.
    for (final e in plan.stagedFolders.entries) {
      final dirs = await _storeDirs(e.key);
      final live = dirs.first;
      final staging = Directory('$live.staging');
      if (await staging.exists()) await staging.delete(recursive: true);
      await staging.create(recursive: true);
      for (final f in e.value.entries) {
        await f.value.copy('${staging.path}/${f.key}');
      }
      for (final d in dirs) {
        final rb = Directory('$d.rollback');
        if (await rb.exists()) await rb.delete(recursive: true);
        final dir = Directory(d);
        if (await dir.exists()) await dir.rename(rb.path);
      }
      await staging.rename(live);
    }
    // Merge: add new files to the live folder.
    for (final e in plan.addedPhotos.entries) {
      final dir = await e.key.photosDir(create: true);
      for (final f in e.value.entries) {
        await f.value.copy('${dir.path}/${f.key}');
      }
    }
  }

  /// Puts the snapshot back and renames the photo folders back. Safe to run
  /// more than once and never throws: each step is tried on its own, so one
  /// failure doesn't stop the rest.
  ///
  /// Returns true when the restore folder was cleared. It is kept (for a
  /// retry at the next launch) only when a step failed and the snapshot was
  /// readable; an unreadable snapshot can't get better, so the photo folders
  /// are renamed back from `*.rollback` and the restore folder is cleared.
  Future<bool> _rollback() async {
    var ok = true;
    Future<void> step(String what, Future<void> Function() fn) async {
      try {
        await fn();
      } catch (e) {
        ok = false;
        debugPrint('[BackupService] rollback: $what failed: $e');
      }
    }

    final Directory restore;
    try {
      restore = await _restoreDir();
    } catch (e) {
      debugPrint('[BackupService] rollback: no restore folder: $e');
      return false;
    }
    Map<String, dynamic>? j;
    var unreadable = false;
    try {
      final rollbackFile = File('${restore.path}/rollback.json');
      if (await rollbackFile.exists()) {
        j = (jsonDecode(await rollbackFile.readAsString()) as Map)
            .cast<String, dynamic>();
      }
    } catch (e) {
      unreadable = true;
      debugPrint('[BackupService] rollback: snapshot unreadable: $e');
    }

    List<String> list(String key) =>
        ((j?[key] as List?) ?? const []).whereType<String>().toList();

    if (j != null) {
      final boxes = <String, Box<dynamic>>{};
      for (final r in ((j['entries'] as List?) ?? const []).whereType<Map>()) {
        await step('restoring ${r['box']}/${r['key']}', () async {
          final boxName = r['box'] as String;
          final box = boxes[boxName] ??= await _openBox(boxName);
          if (r['exists'] == true) {
            await box.put(r['key'], _toHiveValue(boxName, r['value']));
          } else {
            await box.delete(r['key']);
          }
        });
      }
      for (final e in boxes.entries) {
        await step('flushing ${e.key}', () => e.value.flush());
      }
      for (final r in ((j['files'] as List?) ?? const []).whereType<Map>()) {
        await step('restoring file ${r['path']}', () async {
          final f = File(r['path'] as String);
          if (r['exists'] == true) {
            await _writeFlushed(f, r['content'] as String);
          } else if (await f.exists()) {
            await f.delete();
          }
        });
      }
      StarFinderPrefsStore.clearMemoryCache();
    }

    // Photo folders. Without a readable snapshot, fall back to every known
    // photo folder: any `*.rollback` copy there is the pre-restore folder.
    var photoDirs = list('photoDirs');
    if (j == null) {
      photoDirs = [];
      for (final st in _stores) {
        await step('listing ${st.folder}', () async {
          photoDirs.addAll(await _storeDirs(st));
        });
      }
    }
    for (final p in photoDirs) {
      await step('restoring folder $p', () async {
        final rb = Directory('$p.rollback');
        if (await rb.exists()) {
          final live = Directory(p);
          if (await live.exists()) await live.delete(recursive: true);
          await rb.rename(p);
        }
      });
      await step('removing $p.staging', () async {
        final staging = Directory('$p.staging');
        if (await staging.exists()) await staging.delete(recursive: true);
      });
    }
    for (final p in list('addedFiles')) {
      await step('removing $p', () async {
        final f = File(p);
        if (await f.exists()) await f.delete();
      });
    }
    for (final p in list('newDirs')) {
      await step('removing new folder $p', () async {
        final d = Directory(p);
        if (await d.exists() && !await Directory('$p.rollback').exists()) {
          await d.delete(recursive: true);
        }
      });
    }

    if (!ok && !unreadable) return false; // keep the snapshot for a retry
    try {
      await _clearRestoreDir();
      return true;
    } catch (e) {
      debugPrint('[BackupService] rollback: clearing restore folder: $e');
      return false;
    }
  }

  Future<void> _finishCommitted() async {
    final restore = await _restoreDir();
    final rollbackFile = File('${restore.path}/rollback.json');
    try {
      if (await rollbackFile.exists()) {
        final j = (jsonDecode(await rollbackFile.readAsString()) as Map)
            .cast<String, dynamic>();
        for (final p in (j['photoDirs'] as List).cast<String>()) {
          for (final suffix in ['.rollback', '.staging']) {
            final d = Directory('$p$suffix');
            if (await d.exists()) await d.delete(recursive: true);
          }
        }
      }
    } catch (e) {
      debugPrint('[BackupService] cleanup after restore: $e');
    }
    try {
      await _clearRestoreDir();
    } catch (e) {
      debugPrint('[BackupService] clearing restore folder: $e');
    }
    for (final s in _stores) {
      try {
        await (await _openBox(_boxForStoreCompaction(s))).compact();
      } catch (_) {}
    }
  }

  static String _boxForStoreCompaction(SavedPhotoStore s) =>
      s.folder == SavedPhotoStore.waypointFolderName
      ? 'poi_pins'
      : 'track_results';

  Future<void> _clearRestoreDir() async {
    final restore = await _restoreDir();
    if (await restore.exists()) await restore.delete(recursive: true);
  }

  /// How many launches retry a rollback that couldn't finish before the
  /// leftovers are dropped, so a stuck rollback can't fail every launch.
  static const maxRecoveryAttempts = 3;

  /// Call at startup after Hive init and before any service opens a box.
  /// Rolls back a restore that was interrupted, or finishes the cleanup of
  /// one that committed. Returns true when a rollback ran. Never throws.
  Future<bool> recoverInterruptedRestore() async {
    try {
      final restore = await _restoreDir();
      final journal = File('${restore.path}/journal.json');
      if (!await journal.exists()) {
        if (await restore.exists()) await restore.delete(recursive: true);
        return false;
      }
      Map<String, dynamic>? jm;
      try {
        jm = (jsonDecode(await journal.readAsString()) as Map)
            .cast<String, dynamic>();
      } catch (_) {
        jm = null; // torn journal write: treat as interrupted
      }
      if (jm?['state'] == 'committed') {
        await _finishCommitted();
        return false;
      }
      debugPrint('[BackupService] rolling back an interrupted restore');
      if (!await _rollback()) {
        final attempts = ((jm?['attempts'] as num?)?.toInt() ?? 0) + 1;
        if (attempts >= maxRecoveryAttempts) {
          debugPrint('[BackupService] rollback still failing; giving up');
          try {
            await _clearRestoreDir();
          } catch (_) {}
        } else {
          try {
            await _writeFlushed(
              journal,
              jsonEncode({...?jm, 'state': 'applying', 'attempts': attempts}),
            );
          } catch (_) {}
        }
      }
      return true;
    } catch (e) {
      debugPrint('[BackupService] restore recovery failed: $e');
      return false;
    }
  }

  Future<_Plan> _buildPlan(BackupSession session, BackupImportMode mode) async {
    final replace = mode == BackupImportMode.replace;
    final plan = _Plan();
    final present = session.domains;

    // Photo store contents for Replace: only stores with a present domain.
    final stageNeeded = <SavedPhotoStore>{
      if (replace)
        for (final d in BackupDomains.lists)
          if (d.photoFields.isNotEmpty && present.containsKey(d.id))
            _storeFor(d),
      if (replace)
        for (final d in BackupDomains.keyed)
          if (d.photoFields.isNotEmpty && present.containsKey(d.id))
            _storeForKeyed(d),
    };
    for (final s in stageNeeded) {
      plan.stagedFolders[s] = {};
    }

    var localProfilesEmpty = false;
    List<Map<String, dynamic>>? mergedProfiles;

    for (final d in BackupDomains.lists) {
      final existing = [
        for (final r in await _readList(d)) (r as Map).cast<String, dynamic>(),
      ];
      final store = d.photoFields.isEmpty ? null : _storeFor(d);
      final stage = store == null ? null : plan.stagedFolders[store];

      if (!present.containsKey(d.id)) {
        // Domain not in the backup: untouched. Its photos must survive a
        // folder swap of their store.
        if (stage != null) {
          for (final r in existing) {
            for (final n in photoNames(d, r)) {
              final f = await store!.find(n);
              if (f != null) stage[n] = f;
            }
          }
        }
        continue;
      }
      final incoming = [
        for (final r in present[d.id]!) (r as Map).cast<String, dynamic>(),
      ];
      if (replace) {
        plan.writes.add(
          incoming.isEmpty
              ? _Write.remove(d.box, d.key)
              : _Write.put(d.box, d.key, jsonEncode(incoming)),
        );
        if (stage != null) {
          for (final r in incoming) {
            for (final n in photoNames(d, r)) {
              // Backup photo, else keep the photo already on this phone
              // (backups without photos).
              final f = session.media[n] ?? await store!.find(n);
              if (f != null) {
                stage[n] = f;
                if (session.media.containsKey(n)) plan.photoCount++;
              }
            }
          }
        }
        plan.added[d.id] = incoming.length;
        plan.skipped[d.id] = 0;
        continue;
      }

      // Merge.
      final have = {for (final r in existing) stableIdOf(r)};
      final toAdd = <Map<String, dynamic>>[];
      var skip = 0;
      for (final r in incoming) {
        if (have.add(stableIdOf(r))) {
          toAdd.add(r);
        } else {
          skip++;
        }
      }
      if (store != null) {
        final dir = (await store.photosDir()).path;
        final adds = plan.addedPhotos.putIfAbsent(store, () => {});
        for (final r in toAdd) {
          for (final n in photoNames(d, r)) {
            final src = session.media[n];
            if (src == null || File('$dir/$n').existsSync()) continue;
            adds[n] = src;
            plan.photoCount++;
          }
        }
      }
      final List<Map<String, dynamic>> merged;
      if (d.id == 'weapon_profiles') {
        // Append so existing indices never move, so the active index stays
        // valid and is left alone.
        localProfilesEmpty = existing.isEmpty;
        merged = [...existing, ...toAdd];
        mergedProfiles = merged;
      } else {
        merged = [...toAdd, ...existing];
        _sortNewestFirst(merged);
      }
      if (toAdd.isNotEmpty) {
        plan.writes.add(_Write.put(d.box, d.key, jsonEncode(merged)));
      }
      plan.added[d.id] = toAdd.length;
      plan.skipped[d.id] = skip;
    }

    for (final d in BackupDomains.keyed) {
      final box = await _openBox(d.box);
      final store = d.photoFields.isEmpty ? null : _storeForKeyed(d);
      final stage = store == null ? null : plan.stagedFolders[store];

      if (!present.containsKey(d.id)) {
        // Domain not in the backup: untouched. Its photos must survive a
        // folder swap of their store.
        if (stage != null) {
          for (final k in _prefixedKeys(box, d)) {
            final rawVal = box.get(k);
            if (rawVal is! String) continue;
            try {
              final decoded = jsonDecode(rawVal);
              if (decoded is Map) {
                for (final n in photoNamesForFields(d.photoFields, decoded)) {
                  final f = await store!.find(n);
                  if (f != null) stage[n] = f;
                }
              }
            } catch (_) {}
          }
        }
        continue;
      }
      if (d.id == 'hunting_spots') {
        await _planHuntingSpots(plan, d, box, present[d.id]!, replace);
        continue;
      }
      final incomingRecords = <String, Object?>{
        for (final r in present[d.id]!) (r as Map)['key'] as String: r['value'],
      };
      final incoming = {
        for (final e in incomingRecords.entries) e.key: jsonEncode(e.value),
      };
      var add = 0, skip = 0;
      if (replace) {
        for (final k in _prefixedKeys(box, d)) {
          if (!incoming.containsKey(k)) {
            plan.writes.add(_Write.remove(d.box, k));
          }
        }
        incoming.forEach((k, v) => plan.writes.add(_Write.put(d.box, k, v)));
        if (stage != null) {
          for (final val in incomingRecords.values) {
            if (val is! Map) continue;
            for (final n in photoNamesForFields(d.photoFields, val)) {
              final f = session.media[n] ?? await store!.find(n);
              if (f != null) {
                stage[n] = f;
                if (session.media.containsKey(n)) plan.photoCount++;
              }
            }
          }
        }
        add = incoming.length;
      } else {
        final adds = store == null
            ? null
            : plan.addedPhotos.putIfAbsent(store, () => {});
        final dir = store == null ? null : (await store.photosDir()).path;
        for (final e in incoming.entries) {
          if (box.containsKey(e.key)) {
            skip++;
          } else {
            plan.writes.add(_Write.put(d.box, e.key, e.value));
            add++;
            final val = incomingRecords[e.key];
            if (adds != null && dir != null && val is Map) {
              for (final n in photoNamesForFields(d.photoFields, val)) {
                final src = session.media[n];
                if (src == null || File('$dir/$n').existsSync()) continue;
                adds[n] = src;
                plan.photoCount++;
              }
            }
          }
        }
      }
      plan.added[d.id] = add;
      plan.skipped[d.id] = skip;
    }

    // Settings. Pointers into a domain (active profile, active route) belong
    // to that domain: written or cleared only when the domain is restored.
    final settingsPresent = present.containsKey(BackupDomains.settingsId);
    {
      final incoming = <String, Object?>{
        for (final r in present[BackupDomains.settingsId] ?? const [])
          '${(r as Map)['box']}/${r['key']}': r['value'],
      };
      var add = 0, skip = 0;
      final docs = await _docsDir();
      for (final s in BackupDomains.settings) {
        final owner = BackupDomains.settingOwners[s.id];
        if (owner != null ? !present.containsKey(owner) : !settingsPresent) {
          continue;
        }
        final has = incoming.containsKey(s.id);
        if (s.type == BackupBoxType.jsonFile) {
          final exists = await File('${docs.path}/${s.key}').exists();
          if (replace) {
            if (has) {
              plan.fileWrites.add(
                _FileWrite.put(s.key, jsonEncode(incoming[s.id])),
              );
              add++;
            } else if (exists) {
              plan.fileWrites.add(_FileWrite.remove(s.key));
            }
          } else if (has) {
            if (exists) {
              skip++;
            } else {
              plan.fileWrites.add(
                _FileWrite.put(s.key, jsonEncode(incoming[s.id])),
              );
              add++;
            }
          }
          continue;
        }
        final box = await _openBox(s.box);
        if (!replace && s.id == BackupDomains.activeProfileSetting) {
          continue; // handled with the merged profile list below
        }
        if (replace) {
          if (has) {
            plan.writes.add(
              _Write.put(s.box, s.key, _toHiveValue(s.box, incoming[s.id])),
            );
            add++;
          } else if (box.containsKey(s.key)) {
            plan.writes.add(_Write.remove(s.box, s.key));
          }
        } else if (has) {
          if (box.containsKey(s.key)) {
            skip++;
          } else {
            plan.writes.add(
              _Write.put(s.box, s.key, _toHiveValue(s.box, incoming[s.id])),
            );
            add++;
          }
        }
      }
      if (settingsPresent) {
        plan.added[BackupDomains.settingsId] = add;
        plan.skipped[BackupDomains.settingsId] = skip;
      }
    }

    // Merge: the active profile stays the one the user had picked (indices
    // don't move). Only with no local profiles is the backup's one used.
    if (!replace && mergedProfiles != null && localProfilesEmpty) {
      String? targetId;
      {
        final incoming = present['weapon_profiles']!;
        final s = present[BackupDomains.settingsId];
        final raw = s
            ?.cast<Map>()
            .where(
              (r) =>
                  '${r['box']}/${r['key']}' ==
                  BackupDomains.activeProfileSetting,
            )
            .map((r) => r['value'])
            .firstOrNull;
        final i = int.tryParse('$raw') ?? 0;
        if (incoming.isNotEmpty) {
          targetId = stableIdOf(
            (incoming[i >= 0 && i < incoming.length ? i : 0] as Map)
                .cast<String, dynamic>(),
          );
        }
      }
      final idx = targetId == null
          ? -1
          : mergedProfiles.indexWhere((p) => stableIdOf(p) == targetId);
      if (idx >= 0) {
        plan.writes.add(_Write.put('profiles', 'active_index', '$idx'));
      }
    }

    for (final s in plan.stagedFolders.values) {
      for (final f in s.values) {
        plan.photoBytes += await f.length();
      }
    }
    for (final s in plan.addedPhotos.values) {
      for (final f in s.values) {
        plan.photoBytes += await f.length();
      }
    }
    return plan;
  }

  /// Restores or imports hunting spots while keeping one spot per stand.
  Future<void> _planHuntingSpots(
    _Plan plan,
    BackupKeyedDomain d,
    Box<dynamic> box,
    List<dynamic> incoming,
    bool replace,
  ) async {
    final current = <String, String>{};
    for (final k in _prefixedKeys(box, d)) {
      final raw = box.get(k);
      if (raw is String) current[k] = raw;
    }
    final result = <String, String>{};
    final byStand = <String, String>{};
    HuntingSpot? decode(String? raw) {
      if (raw == null) return null;
      try {
        return HuntingSpot.fromJson(
          (jsonDecode(raw) as Map).cast<String, dynamic>(),
        );
      } catch (_) {
        return null;
      }
    }

    if (!replace) {
      result.addAll(current);
      for (final e in current.entries) {
        final s = decode(e.value);
        if (s != null) byStand.putIfAbsent(s.standPoiId, () => e.key);
      }
    }

    var add = 0, skip = 0;
    for (final entry in incoming) {
      final r = entry as Map;
      final key = r['key'] as String;
      final value = (r['value'] as Map).cast<String, dynamic>();
      decodeKeyedValue(d.id, key, value);
      final spot = HuntingSpot.fromJson(value);
      final existingKey = byStand[spot.standPoiId];
      if (existingKey != null) {
        final existing = decode(result[existingKey])!;
        final merged = existing.mergedWith(spot);
        if (identical(merged, existing)) {
          skip++;
        } else {
          // A restored backup keeps the ids used by its own records only when
          // there is no existing spot for that stand.
          result[existingKey] = jsonEncode(merged.toJson());
          add++;
        }
        continue;
      }
      var target = key;
      var n = 1;
      while (result.containsKey(target)) {
        final stem = key.length > 240 ? key.substring(0, 240) : key;
        target = '${stem}_$n';
        n++;
      }
      result[target] = target == key
          ? jsonEncode(value)
          : jsonEncode(spot.copyWith(id: target).toJson());
      byStand[spot.standPoiId] = target;
      add++;
    }

    if (replace) {
      for (final k in _prefixedKeys(box, d)) {
        if (!result.containsKey(k)) {
          plan.writes.add(_Write.remove(d.box, k));
        }
      }
    }
    for (final e in result.entries) {
      if (replace || current[e.key] != e.value) {
        plan.writes.add(_Write.put(d.box, e.key, e.value));
      }
    }
    plan.added[d.id] = add;
    plan.skipped[d.id] = skip;
  }

  static void _sortNewestFirst(List<Map<String, dynamic>> list) {
    const fields = ['timestamp', 'startTime', 'startDate', 'createdAt'];
    for (final f in fields) {
      if (list.isNotEmpty &&
          list.every((r) => DateTime.tryParse('${r[f]}') != null)) {
        final indexed = list.asMap().entries.toList()
          ..sort((a, b) {
            final c = DateTime.parse('${b.value[f]}')
                .compareTo(DateTime.parse('${a.value[f]}'));
            return c != 0 ? c : a.key.compareTo(b.key);
          });
        final sorted = [for (final e in indexed) e.value];
        list
          ..clear()
          ..addAll(sorted);
        return;
      }
    }
  }

  // ── Startup sweep ─────────────────────────────────────────────────

  /// Deletes backup leftovers older than [maxAge] from an earlier run that
  /// was killed: plaintext export/import work folders, unshared exports,
  /// Android's incoming copies, picked files and the iOS Inbox copies.
  /// [keep] is a file the OS just handed Atlix to open. iOS can keep the
  /// original modification time on its Inbox copy, so it is never swept.
  /// [sweepInbox] false leaves the iOS Inbox alone, for when the file that
  /// launched the app hasn't been claimed yet.
  Future<int> sweepLeftovers({
    Duration maxAge = const Duration(hours: 1),
    String? keep,
    bool sweepInbox = true,
  }) async {
    final keepName = keep == null ? null : SavedPhotoStore.fileName(keep);
    var removed = 0;
    final cutoff = DateTime.now().subtract(maxAge);
    Future<void> sweep(Directory dir, bool Function(String name) match) async {
      if (!await dir.exists()) return;
      await for (final e in dir.list(followLinks: false)) {
        final name = SavedPhotoStore.fileName(e.path);
        if (!match(name)) continue;
        try {
          if ((await e.stat()).modified.isAfter(cutoff)) continue;
          await e.delete(recursive: true);
          removed++;
        } catch (_) {}
      }
    }

    try {
      final tmp = await _tempDir();
      await sweep(
        tmp,
        (n) =>
            n.startsWith('atlix_export_') ||
            n.startsWith('atlix_import_') ||
            (n.startsWith('Atlix-backup-') && n.endsWith(extension)) ||
            (n.startsWith('Atlix-share-') && n.endsWith(extension)) ||
            n.startsWith('.atlix_space_probe_'),
      );
      await sweep(Directory('${tmp.path}/incoming_backups'), (_) => true);
      await sweep(
        Directory('${tmp.path}/file_picker'),
        (n) => n.toLowerCase().endsWith(extension),
      );
      final docs = await _docsDir();
      if (sweepInbox) {
        await sweep(
          Directory('${docs.path}/Inbox'),
          (n) => n.toLowerCase().endsWith(extension) && n != keepName,
        );
      }
      // Probes left by older builds, which reserved space in Documents.
      await sweep(docs, (n) => n.startsWith('.atlix_space_probe_'));
    } catch (e) {
      debugPrint('[BackupService] sweep: $e');
    }
    return removed;
  }
}

// ── Isolate work ────────────────────────────────────────────────────

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

String _hashFileSync(String path) {
  final sink = Sha256().toSync().newHashSink();
  final raf = File(path).openSync();
  try {
    final buf = Uint8List(1024 * 1024);
    while (true) {
      final n = raf.readIntoSync(buf);
      if (n <= 0) break;
      sink.add(Uint8List.sublistView(buf, 0, n));
    }
  } finally {
    raf.closeSync();
  }
  sink.close();
  return _hex(sink.hashSync().bytes);
}

Future<void> _buildZip(
  String zipPath,
  Map<String, String> dataJson,
  Map<String, String> photos,
  Map<String, dynamic> manifestBase,
) async {
  final entries = <String, Map<String, dynamic>>{};
  final enc = ZipFileEncoder()..create(zipPath, level: 0);
  for (final e in dataJson.entries) {
    final bytes = utf8.encode(e.value);
    entries[e.key] = {
      'sha256': _hex(Sha256().toSync().hashSync(bytes).bytes),
      'bytes': bytes.length,
    };
    enc.addArchiveFile(ArchiveFile.bytes(e.key, bytes));
  }
  for (final e in photos.entries) {
    final name = 'media/${e.key}';
    final f = File(e.value);
    entries[name] = {'sha256': _hashFileSync(e.value), 'bytes': f.lengthSync()};
    await enc.addFile(f, name, 0);
  }
  final manifest = {...manifestBase, 'entries': entries};
  enc.addArchiveFile(
    ArchiveFile.bytes('manifest.json', utf8.encode(jsonEncode(manifest))),
  );
  await enc.close();
}

/// Unzips and verifies every entry against the manifest. Returns the
/// manifest, data entry texts and extracted media paths.
Future<Map<String, Object>> _extractZip(String zipPath, String mediaDir) async {
  final input = InputFileStream(zipPath);
  try {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeStream(input);
    } catch (_) {
      throw const BackupCorruptException();
    }
    final manifestEntry = archive.findFile('manifest.json');
    if (manifestEntry == null) throw const BackupCorruptException();
    final Map<String, dynamic> manifest;
    try {
      manifest = (jsonDecode(utf8.decode(manifestEntry.readBytes()!)) as Map)
          .cast<String, dynamic>();
    } catch (_) {
      throw const BackupCorruptException();
    }
    final entries = ((manifest['entries'] as Map?) ?? const {})
        .cast<String, dynamic>();
    final data = <String, String>{};
    final media = <String, String>{};
    Directory(mediaDir).createSync(recursive: true);
    for (final name in entries.keys) {
      final f = archive.findFile(name);
      if (f == null || entries[name] is! Map) {
        throw const BackupCorruptException();
      }
      final meta = (entries[name] as Map).cast<String, dynamic>();
      if (name.startsWith('media/')) {
        final fileName = SavedPhotoStore.fileName(name);
        if (fileName.isEmpty || fileName.startsWith('.')) {
          throw const BackupCorruptException();
        }
        final dest = '$mediaDir/$fileName';
        final os = OutputFileStream(dest);
        f.writeContent(os);
        await os.close();
        if (_hashFileSync(dest) != meta['sha256']) {
          throw const BackupCorruptException();
        }
        media[fileName] = dest;
      } else if (name.startsWith('data/')) {
        final bytes = f.readBytes() ?? Uint8List(0);
        if (_hex(Sha256().toSync().hashSync(bytes).bytes) != meta['sha256']) {
          throw const BackupCorruptException();
        }
        try {
          data[name] = utf8.decode(bytes);
        } catch (_) {
          throw const BackupCorruptException();
        }
      }
    }
    return {'manifest': manifest, 'data': data, 'media': media};
  } finally {
    await input.close();
  }
}
