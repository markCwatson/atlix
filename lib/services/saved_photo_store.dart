import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Permanent storage for user photos: saved identifications ([instance]) and
/// waypoint photos ([waypoints]).
///
/// Records store only a file name (e.g. `3f2c….jpg`). The photo lives in
/// `<app documents>/identification_photos/`, and the full path is rebuilt from
/// the *current* documents directory every time it is needed. iOS can move the
/// app container (and so change the absolute path) on update or reinstall, so
/// an absolute path saved in a record cannot be trusted.
///
/// Photos are deliberately left in the iCloud / device backup, the same as the
/// Hive records that reference them: excluding them would bring the records
/// back after a restore with no pictures. The copy is independent of the
/// user's Photos library; it is removed only when the identification is deleted.
class SavedPhotoStore {
  /// Folder for saved identification photos.
  static const folderName = 'identification_photos';

  /// Folders earlier builds saved identification photos into.
  static const legacyFolders = ['plants', 'tracks'];

  /// Folder for waypoint (POI) photos, and the one earlier builds used.
  static const waypointFolderName = 'waypoint_photos';
  static const waypointLegacyFolders = ['pois'];

  /// This store's folder inside the documents directory.
  final String folder;

  /// Documents-relative folders older builds used for the same photos.
  final List<String> legacy;

  final Future<Directory> Function() _documentsDir;
  final Future<Directory> Function() _tempDir;

  SavedPhotoStore({
    Future<Directory> Function()? documentsDir,
    Future<Directory> Function()? tempDir,
    this.folder = folderName,
    this.legacy = legacyFolders,
  }) : _documentsDir = documentsDir ?? getApplicationDocumentsDirectory,
       _tempDir = tempDir ?? getTemporaryDirectory;

  /// Shared store for saved identification photos.
  static final SavedPhotoStore instance = SavedPhotoStore();

  /// Shared store for waypoint photos.
  static final SavedPhotoStore waypoints = SavedPhotoStore(
    folder: waypointFolderName,
    legacy: waypointLegacyFolders,
  );

  /// The last path component of [path] (handles `/` and `\`).
  static String fileName(String path) {
    final i = path.lastIndexOf(RegExp(r'[/\\]'));
    return i < 0 ? path : path.substring(i + 1);
  }

  /// Whether [stored] is a bare file name (the current storage format).
  static bool isRelative(String stored) =>
      stored.isNotEmpty && !stored.contains('/') && !stored.contains('\\');

  Future<Directory> photosDir({bool create = false}) async {
    final docs = await _documentsDir();
    final dir = Directory('${docs.path}/$folder');
    if (create && !dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  /// Copy [sourcePath] into permanent storage as `<id><ext>` and return the
  /// stored file name. Completes only after the copy is on disk and verified;
  /// throws if the source is missing or the copy is empty.
  Future<String> importPhoto(String sourcePath, String id) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw FileSystemException('Photo to save no longer exists', sourcePath);
    }
    final name = '$id${_extensionOf(sourcePath)}';
    final dir = await photosDir(create: true);
    final dest = await source.copy('${dir.path}/$name');
    if (await dest.length() == 0) {
      await dest.delete();
      throw FileSystemException('Saved photo copy is empty', dest.path);
    }
    return name;
  }

  /// The photo for a stored value, resolved against the current directories,
  /// or null if it cannot be found anywhere.
  Future<File?> find(String stored) async {
    final name = fileName(stored);
    if (name.isEmpty) return null;
    final inStore = File('${(await photosDir()).path}/$name');
    if (await inStore.exists()) return inStore;
    for (final legacy in await _legacyCandidates(name)) {
      if (await legacy.exists()) return legacy;
    }
    return null;
  }

  /// Absolute path to show for [stored]: the current location of the photo if
  /// it exists, otherwise the path it would have in the store (which will not
  /// exist, so the UI shows its placeholder).
  Future<String> displayPath(String stored) async {
    final found = await find(stored);
    if (found != null) return found.path;
    return '${(await photosDir()).path}/${fileName(stored)}';
  }

  /// Move a record's photo into the store if it is not there already.
  ///
  /// Looks in the store, then the legacy folders under the current documents
  /// directory, then the old absolute path, then the temp directory. Returns
  /// the stored file name, or null when the photo is gone for good.
  Future<String?> adopt(String stored, String id) async {
    final name = fileName(stored);
    if (name.isEmpty) return null;
    final inStore = File('${(await photosDir()).path}/$name');
    if (await inStore.exists() && await inStore.length() > 0) return name;

    final legacyDirs = await _legacyCandidates(name);
    final candidates = <File>[
      ...legacyDirs,
      if (!isRelative(stored)) File(stored),
      File('${(await _tempDir()).path}/$name'),
    ];
    for (final c in candidates) {
      if (!await c.exists() || await c.length() == 0) continue;
      final dir = await photosDir(create: true);
      final dest = await c.copy('${dir.path}/$name');
      if (await dest.length() != await c.length()) {
        await dest.delete();
        continue;
      }
      // Remove the old copy only from our own legacy folders.
      if (legacyDirs.any((l) => l.path == c.path)) {
        try {
          await c.delete();
        } catch (_) {}
      }
      return name;
    }
    return null;
  }

  /// Delete every stored copy of the photo for [stored] (store, legacy
  /// folders, and the old absolute path if it still exists).
  Future<void> delete(String stored) async {
    final name = fileName(stored);
    if (name.isEmpty) return;
    final files = <File>[
      File('${(await photosDir()).path}/$name'),
      ...await _legacyCandidates(name),
      if (!isRelative(stored)) File(stored),
    ];
    for (final f in files) {
      try {
        if (await f.exists()) await f.delete();
      } catch (e) {
        debugPrint('[SavedPhotoStore] could not delete ${f.path}: $e');
      }
    }
  }

  /// Delete files in the photo folder (and legacy folders) that no record
  /// references. [referenced] is the set of stored file names still in use.
  /// Returns how many files were removed.
  Future<int> deleteOrphans(Set<String> referenced) async {
    final docs = await _documentsDir();
    var removed = 0;
    for (final f in [folder, ...legacy]) {
      final dir = Directory('${docs.path}/$f');
      if (!await dir.exists()) continue;
      await for (final e in dir.list(followLinks: false)) {
        if (e is! File) continue;
        if (referenced.contains(fileName(e.path))) continue;
        try {
          await e.delete();
          removed++;
        } catch (_) {}
      }
    }
    return removed;
  }

  Future<List<File>> _legacyCandidates(String name) async {
    final docs = await _documentsDir();
    return [for (final f in legacy) File('${docs.path}/$f/$name')];
  }

  static String _extensionOf(String path) {
    final name = fileName(path);
    final dot = name.lastIndexOf('.');
    return dot > 0 && name.length - dot <= 6 ? name.substring(dot) : '.jpg';
  }
}
