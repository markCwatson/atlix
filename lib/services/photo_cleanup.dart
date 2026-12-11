import 'package:flutter/foundation.dart';

import 'plant_service.dart';
import 'saved_photo_store.dart';
import 'track_service.dart';

/// Startup housekeeping: delete stored photos that no saved identification
/// references (left behind by a crash between copy and save, or by old
/// builds). Does nothing if either record list can't be read, so a read
/// problem can never cost anyone a photo.
Future<int> cleanupOrphanPhotos({
  PlantService? plants,
  TrackService? tracks,
  SavedPhotoStore? photos,
}) async {
  try {
    final store = photos ?? SavedPhotoStore.instance;
    final referenced = <String>{
      ...await (plants ?? PlantService()).referencedPhotoNames(),
      ...await (tracks ?? TrackService()).referencedPhotoNames(),
    };
    final removed = await store.deleteOrphans(referenced);
    if (removed > 0) {
      debugPrint('[PhotoCleanup] removed $removed orphaned photo(s)');
    }
    return removed;
  } catch (e) {
    debugPrint('[PhotoCleanup] skipped: $e');
    return 0;
  }
}
