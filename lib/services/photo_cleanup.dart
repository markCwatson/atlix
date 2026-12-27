import 'package:flutter/foundation.dart';

import 'plant_service.dart';
import 'camping/camping_storage_service.dart';
import 'poi_service.dart';
import 'saved_photo_store.dart';
import 'track_service.dart';

/// Startup housekeeping: delete stored photos that no saved record references
/// (left behind by a crash between copy and save, or by old builds).
///
/// Identification photos and waypoint photos are handled separately. Each
/// cleanup only runs if its records load cleanly, so a read problem can never
/// cost anyone a photo. Returns the total number of files removed.
Future<int> cleanupOrphanPhotos({
  PlantService? plants,
  TrackService? tracks,
  PoiService? pois,
  SavedPhotoStore? photos,
  SavedPhotoStore? waypointPhotos,
}) async {
  var removed = 0;
  try {
    final store = photos ?? SavedPhotoStore.instance;
    final referenced = <String>{
      ...await (plants ?? PlantService()).referencedPhotoNames(),
      ...await (tracks ?? TrackService()).referencedPhotoNames(),
    };
    removed += await store.deleteOrphans(referenced);
  } catch (e) {
    debugPrint('[PhotoCleanup] identification photos skipped: $e');
  }
  try {
    final store = waypointPhotos ?? SavedPhotoStore.waypoints;
    final referenced = <String>{
      ...await (pois ?? PoiService()).referencedPhotoNames(),
      ...await CampingStorageService.instance.referencedPhotoNames(),
    };
    removed += await store.deleteOrphans(referenced);
  } catch (e) {
    debugPrint('[PhotoCleanup] waypoint photos skipped: $e');
  }
  if (removed > 0) {
    debugPrint('[PhotoCleanup] removed $removed orphaned photo(s)');
  }
  return removed;
}
