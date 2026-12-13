import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';
import 'package:path_provider/path_provider.dart';

import '../saved_photo_store.dart';
import 'backup_container.dart';

/// How a Hive box was opened by the service that owns it. A box must always
/// be reopened with the same type or Hive throws.
enum BackupBoxType { string, stringList, untyped }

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

/// A keyed domain: one Hive key per record, under one of [prefixes].
class BackupKeyedDomain {
  final String id;
  final String label;
  final String box;
  final List<String> prefixes;
  const BackupKeyedDomain({
    required this.id,
    required this.label,
    required this.box,
    required this.prefixes,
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
  ];

  static const settings = <BackupSetting>[
    BackupSetting('settings', 'units_system', BackupBoxType.untyped),
    BackupSetting('settings', 'units_temperature', BackupBoxType.untyped),
    BackupSetting('settings', 'activity_profile', BackupBoxType.untyped),
    BackupSetting('settings', 'back_to_camp_target', BackupBoxType.untyped),
    BackupSetting('settings', 'directions_maps_app', BackupBoxType.untyped),
    BackupSetting('profiles', 'active_index', BackupBoxType.string),
    BackupSetting('gpx_routes', 'active_route_id', BackupBoxType.string),
    BackupSetting('waypoint_prefs', 'recent_types', BackupBoxType.string),
    BackupSetting('pattern_prefs', 'hidden_circles', BackupBoxType.stringList),
  ];

  static const settingsId = 'settings';
  static const settingsLabel = 'Settings & preferences';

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
  }
}

Object? _toJsonValue(Object? v) => v is List ? List<String>.from(v) : v;

Object? _fromJsonValue(BackupBoxType t, Object? v) =>
    t == BackupBoxType.stringList && v is List ? List<String>.from(v) : v;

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

typedef BackupMigration =
    Map<String, List<dynamic>> Function(Map<String, List<dynamic>> domains);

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

/// A decrypted, verified backup ready to preview and apply.
class BackupSession {
  final BackupHeader header;
  final Map<String, dynamic> manifest;

  /// Records per domain id, already migrated to the current schema.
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
  const BackupImportResult(this.added, this.skipped, this.photosRestored);
}

/// Builds, opens and applies `.atlix` backups.
class BackupService {
  static const fileMimeType = 'application/vnd.markcwatson.atlix-backup';
  static const extension = '.atlix';

  final SavedPhotoStore _photos;
  final SavedPhotoStore _waypointPhotos;
  final Future<Directory> Function() _tempDir;
  final BackupKdfParams kdf;
  final int chunkSize;

  BackupService({
    SavedPhotoStore? photos,
    SavedPhotoStore? waypointPhotos,
    Future<Directory> Function()? tempDir,
    this.kdf = BackupKdfParams.recommended,
    this.chunkSize = BackupContainer.defaultChunkSize,
  }) : _photos = photos ?? SavedPhotoStore.instance,
       _waypointPhotos = waypointPhotos ?? SavedPhotoStore.waypoints,
       _tempDir = tempDir ?? getTemporaryDirectory;

  SavedPhotoStore _storeFor(BackupListDomain d) =>
      d.waypointPhotos ? _waypointPhotos : _photos;

  // ── Reading the current device data ───────────────────────────────

  /// Records of every included domain, read straight from Hive.
  Future<Map<String, List<dynamic>>> readAll() async {
    final out = <String, List<dynamic>>{};
    for (final d in BackupDomains.lists) {
      final box = await _openBox(d.box);
      final raw = box.get(d.key);
      out[d.id] = raw is String ? (jsonDecode(raw) as List) : <dynamic>[];
    }
    for (final d in BackupDomains.keyed) {
      final box = await _openBox(d.box);
      final keys =
          box.keys
              .whereType<String>()
              .where((k) => d.prefixes.any(k.startsWith))
              .toList()
            ..sort();
      out[d.id] = [
        for (final k in keys)
          if (box.get(k) is String)
            {'key': k, 'value': jsonDecode(box.get(k) as String)},
      ];
    }
    final settings = <dynamic>[];
    for (final s in BackupDomains.settings) {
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

  /// Photo file names referenced by [record] for list domain [d].
  static List<String> photoNames(BackupListDomain d, Map record) {
    final names = <String>[];
    for (final f in d.photoFields) {
      final v = record[f.name];
      if (f.isList && v is List) {
        names.addAll(v.whereType<String>().map(SavedPhotoStore.fileName));
      } else if (v is String && v.isNotEmpty) {
        names.add(SavedPhotoStore.fileName(v));
      }
    }
    return names.where((n) => n.isNotEmpty).toSet().toList();
  }

  /// Rewrites photo fields to bare file names (or drops waypoint photos when
  /// photos are excluded).
  static Map<String, dynamic> _normalisePhotos(
    BackupListDomain d,
    Map<String, dynamic> r, {
    required bool includePhotos,
  }) {
    if (d.photoFields.isEmpty) return r;
    final out = Map<String, dynamic>.from(r);
    for (final f in d.photoFields) {
      final v = out[f.name];
      if (f.isList && v is List) {
        out[f.name] = includePhotos || !d.waypointPhotos
            ? [
                for (final p in v.whereType<String>())
                  SavedPhotoStore.fileName(p),
              ]
            : <String>[];
      } else if (v is String) {
        out[f.name] = includePhotos || !d.waypointPhotos
            ? SavedPhotoStore.fileName(v)
            : null;
      }
    }
    return out;
  }

  Future<Map<String, File>> _collectPhotos(
    Map<String, List<dynamic>> data,
  ) async {
    final files = <String, File>{};
    for (final d in BackupDomains.lists) {
      if (d.photoFields.isEmpty) continue;
      for (final r in data[d.id] ?? const []) {
        for (final name in photoNames(d, r as Map)) {
          if (files.containsKey(name)) continue;
          final f = await _storeFor(d).find(name);
          if (f != null) files[name] = f;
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
  Future<File> export({
    required String passphrase,
    required BackupAppInfo app,
    bool includePhotos = true,
    DateTime? now,
  }) async {
    final createdAt = (now ?? DateTime.now()).toUtc();
    final raw = await readAll();
    final data = <String, List<dynamic>>{};
    for (final d in BackupDomains.lists) {
      data[d.id] = [
        for (final r in raw[d.id]!)
          _normalisePhotos(
            d,
            (r as Map).cast<String, dynamic>(),
            includePhotos: includePhotos,
          ),
      ];
    }
    for (final d in BackupDomains.keyed) {
      data[d.id] = raw[d.id]!;
    }
    data[BackupDomains.settingsId] = raw[BackupDomains.settingsId]!;
    final photos = includePhotos
        ? await _collectPhotos(data)
        : const <String, File>{};

    final tmp = await _tempDir();
    final stamp = createdAt.toIso8601String().substring(0, 10);
    final work = await Directory(tmp.path).createTemp('atlix_export_');
    final zipFile = File('${work.path}/payload.zip');
    final out = File('${tmp.path}/Atlix-backup-$stamp$extension');
    try {
      final entries = <String, Map<String, dynamic>>{};
      final enc = ZipFileEncoder()..create(zipFile.path, level: 0);
      void addBytes(String name, List<int> bytes) {
        entries[name] = {
          'sha256': _hex(Sha256().toSync().hashSync(bytes).bytes),
          'bytes': bytes.length,
        };
        enc.addArchiveFile(ArchiveFile.bytes(name, bytes));
      }

      for (final e in data.entries) {
        addBytes(
          'data/${e.key}.json',
          utf8.encode(
            jsonEncode({
              'domain': e.key,
              'schemaVersion': backupSchemaVersion,
              'records': e.value,
            }),
          ),
        );
      }
      for (final e in photos.entries) {
        final name = 'media/${e.key}';
        entries[name] = {
          'sha256': await _hashFile(e.value),
          'bytes': await e.value.length(),
        };
        await enc.addFile(e.value, name, 0);
      }
      final manifest = {
        'format': 'atlix-backup',
        'schemaVersion': backupSchemaVersion,
        'createdAt': createdAt.toIso8601String(),
        'app': {'version': app.version, 'build': app.build},
        'platform': app.platform,
        'includesPhotos': includePhotos,
        'counts': {for (final e in data.entries) e.key: e.value.length},
        'photoCount': photos.length,
        'entries': entries,
      };
      enc.addArchiveFile(
        ArchiveFile.bytes('manifest.json', utf8.encode(jsonEncode(manifest))),
      );
      await enc.close();

      await encryptBackupFile(
        plain: zipFile,
        out: out,
        passphrase: passphrase,
        params: kdf,
        chunkSize: chunkSize,
        headerFields: {
          'format': 'atlix-backup',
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

  // ── Import ────────────────────────────────────────────────────────

  /// Decrypts and verifies [file]. Throws a [BackupException] with a
  /// user-facing message on any problem.
  Future<BackupSession> open(File file, String passphrase) async {
    final tmp = await _tempDir();
    final work = await Directory(tmp.path).createTemp('atlix_import_');
    final zipFile = File('${work.path}/payload.zip');
    InputFileStream? input;
    try {
      final header = await decryptBackupFile(
        file: file,
        out: zipFile,
        passphrase: passphrase,
      );
      final Archive archive;
      try {
        input = InputFileStream(zipFile.path);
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
      final schema = (manifest['schemaVersion'] as num?)?.toInt() ?? 0;
      if (schema > backupSchemaVersion) {
        throw const BackupUnsupportedVersionException();
      }
      final entries = ((manifest['entries'] as Map?) ?? const {})
          .cast<String, dynamic>();

      final domains = <String, List<dynamic>>{};
      final media = <String, File>{};
      final mediaDir = Directory('${work.path}/media')..createSync();
      for (final name in entries.keys) {
        final f = archive.findFile(name);
        final meta = (entries[name] as Map).cast<String, dynamic>();
        if (f == null) throw const BackupCorruptException();
        if (name.startsWith('media/')) {
          final fileName = SavedPhotoStore.fileName(name);
          if (fileName.isEmpty || fileName.startsWith('.')) {
            throw const BackupCorruptException();
          }
          final dest = File('${mediaDir.path}/$fileName');
          final os = OutputFileStream(dest.path);
          f.writeContent(os);
          await os.close();
          if (await _hashFile(dest) != meta['sha256']) {
            throw const BackupCorruptException();
          }
          media[fileName] = dest;
        } else if (name.startsWith('data/')) {
          final bytes = f.readBytes() ?? Uint8List(0);
          if (_hex(Sha256().toSync().hashSync(bytes).bytes) != meta['sha256']) {
            throw const BackupCorruptException();
          }
          try {
            final j = (jsonDecode(utf8.decode(bytes)) as Map)
                .cast<String, dynamic>();
            domains[j['domain'] as String] = (j['records'] as List);
          } catch (_) {
            throw const BackupCorruptException();
          }
        }
      }
      final migrated = BackupMigrations.migrate(schema, domains);
      await zipFile.delete();
      return BackupSession(header, manifest, migrated, work, media);
    } catch (e) {
      await input?.close();
      input = null;
      if (await work.exists()) await work.delete(recursive: true);
      if (e is BackupException) rethrow;
      debugPrint('[BackupService] open failed: $e');
      throw const BackupCorruptException();
    } finally {
      await input?.close();
    }
  }

  /// Writes [session] into this device's storage.
  Future<BackupImportResult> apply(
    BackupSession session,
    BackupImportMode mode,
  ) async {
    final replace = mode == BackupImportMode.replace;
    final added = <String, int>{};
    final skipped = <String, int>{};
    var photosRestored = 0;

    if (replace) {
      // Clear photo stores so nothing from the old data lingers.
      await _photos.deleteOrphans(const {});
      await _waypointPhotos.deleteOrphans(const {});
    }

    for (final d in BackupDomains.lists) {
      final incoming = [
        for (final r in session.domains[d.id] ?? const [])
          (r as Map).cast<String, dynamic>(),
      ];
      final box = await _openBox(d.box);
      final raw = box.get(d.key);
      final existing = replace || raw is! String
          ? <Map<String, dynamic>>[]
          : [
              for (final r in jsonDecode(raw) as List)
                (r as Map).cast<String, dynamic>(),
            ];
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
      // Photos first: a crash before the records are written only leaves
      // orphans, which startup cleanup removes.
      if (d.photoFields.isNotEmpty) {
        final dir = await _storeFor(d).photosDir(create: true);
        for (final r in toAdd) {
          for (final name in photoNames(d, r)) {
            final src = session.media[name];
            if (src == null) continue;
            await src.copy('${dir.path}/$name');
            photosRestored++;
          }
        }
      }
      final merged = replace ? toAdd : [...toAdd, ...existing];
      if (!replace) _sortNewestFirst(merged);
      if (merged.isEmpty && replace) {
        await box.delete(d.key);
      } else if (merged.isNotEmpty || raw != null) {
        await box.put(d.key, jsonEncode(merged));
      }
      added[d.id] = toAdd.length;
      skipped[d.id] = skip;
    }

    for (final d in BackupDomains.keyed) {
      final box = await _openBox(d.box);
      if (replace) {
        final old = box.keys
            .whereType<String>()
            .where((k) => d.prefixes.any(k.startsWith))
            .toList();
        await box.deleteAll(old);
      }
      var add = 0, skip = 0;
      for (final r in session.domains[d.id] ?? const []) {
        final m = (r as Map).cast<String, dynamic>();
        final key = m['key'];
        if (key is! String || !d.prefixes.any(key.startsWith)) continue;
        if (box.containsKey(key)) {
          skip++;
          continue;
        }
        await box.put(key, jsonEncode(m['value']));
        add++;
      }
      added[d.id] = add;
      skipped[d.id] = skip;
    }

    final incomingSettings = {
      for (final r in session.domains[BackupDomains.settingsId] ?? const [])
        '${(r as Map)['box']}/${r['key']}': r['value'],
    };
    var addS = 0, skipS = 0;
    for (final s in BackupDomains.settings) {
      final box = await _openBox(s.box);
      final has = incomingSettings.containsKey(s.id);
      if (replace) {
        if (has) {
          await box.put(s.key, _fromJsonValue(s.type, incomingSettings[s.id]));
          addS++;
        } else {
          await box.delete(s.key);
        }
      } else if (has) {
        if (box.containsKey(s.key)) {
          skipS++;
        } else {
          await box.put(s.key, _fromJsonValue(s.type, incomingSettings[s.id]));
          addS++;
        }
      }
    }
    added[BackupDomains.settingsId] = addS;
    skipped[BackupDomains.settingsId] = skipS;
    return BackupImportResult(added, skipped, photosRestored);
  }

  static void _sortNewestFirst(List<Map<String, dynamic>> list) {
    const fields = ['timestamp', 'startTime', 'startDate', 'createdAt'];
    for (final f in fields) {
      if (list.isNotEmpty &&
          list.every((r) => DateTime.tryParse('${r[f]}') != null)) {
        final indexed = list.asMap().entries.toList()
          ..sort((a, b) {
            final c = DateTime.parse(
              '${b.value[f]}',
            ).compareTo(DateTime.parse('${a.value[f]}'));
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

  static String _hex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static Future<String> _hashFile(File f) async {
    final sink = Sha256().newHashSink();
    await for (final chunk in f.openRead()) {
      sink.add(chunk);
    }
    sink.close();
    return _hex((await sink.hash()).bytes);
  }
}
