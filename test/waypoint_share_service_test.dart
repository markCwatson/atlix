import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/services/saved_photo_store.dart';
import 'package:atlix/services/waypoint_share_service.dart';

void main() {
  group('WaypointShareService.resolvePhoto', () {
    late Directory docs;
    late SavedPhotoStore store;

    setUp(() async {
      docs = await Directory.systemTemp.createTemp('atlix_share_');
      store = SavedPhotoStore(
        documentsDir: () async => docs,
        tempDir: () async => docs,
        folder: SavedPhotoStore.waypointFolderName,
        legacy: SavedPhotoStore.waypointLegacyFolders,
      );
    });
    tearDown(() => docs.delete(recursive: true));

    File write(String rel) {
      final f = File('${docs.path}/$rel')..createSync(recursive: true);
      f.writeAsBytesSync([1, 2, 3]);
      return f;
    }

    test('finds a file-name record in waypoint_photos/', () async {
      final f = write('waypoint_photos/pin1.jpg');
      final got = await WaypointShareService.resolvePhoto(
        'pin1.jpg',
        store: store,
      );
      expect(got?.path, f.path);
    });

    test('finds an old full path after the container moved', () async {
      final f = write('waypoint_photos/pin2.jpg');
      final got = await WaypointShareService.resolvePhoto(
        '/var/mobile/Containers/OLD/Documents/pois/pin2.jpg',
        store: store,
      );
      expect(got?.path, f.path);
    });

    test('falls back to a legacy pois/ copy', () async {
      final f = write('pois/pin3.jpg');
      final got = await WaypointShareService.resolvePhoto(
        'pin3.jpg',
        store: store,
      );
      expect(got?.path, f.path);
    });

    test('returns null when the photo is gone or unset', () async {
      expect(
        await WaypointShareService.resolvePhoto('nope.jpg', store: store),
        isNull,
      );
      expect(
        await WaypointShareService.resolvePhoto(null, store: store),
        isNull,
      );
      expect(
        await WaypointShareService.resolvePhoto('  ', store: store),
        isNull,
      );
    });
  });
}
