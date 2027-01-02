import 'package:atlix/services/backup/backup_service.dart';
import 'package:atlix/services/pending_map_focus.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(PendingMapFocus.clear);

  test('resolveFromShare prioritizes stand > gpxRoute > hikeTrack > poi', () {
    expect(PendingMapFocus.resolveFromShare(const {}), isNull);

    expect(
      PendingMapFocus.resolveFromShare({
        'hunting_spots': ['spot-1'],
        'pois': ['poi-1'],
        'gpx_routes': ['route-1'],
      }),
      const MapFocusTarget(kind: MapFocusKind.stand, id: 'spot-1'),
    );

    expect(
      PendingMapFocus.resolveFromShare({
        'gpx_routes': ['route-1'],
        'pois': ['poi-1'],
      }),
      const MapFocusTarget(kind: MapFocusKind.gpxRoute, id: 'route-1'),
    );

    expect(
      PendingMapFocus.resolveFromShare({
        'hike_tracks': ['hike-1'],
        'pois': ['poi-1'],
      }),
      const MapFocusTarget(kind: MapFocusKind.hikeTrack, id: 'hike-1'),
    );

    expect(
      PendingMapFocus.resolveFromShare({
        'pois': ['poi-1'],
      }),
      const MapFocusTarget(kind: MapFocusKind.poi, id: 'poi-1'),
    );
  });

  test('PendingMapFocus.request notifies listeners and take consumes once', () {
    var notified = 0;
    void listener() => notified++;
    PendingMapFocus.pending.addListener(listener);
    addTearDown(() => PendingMapFocus.pending.removeListener(listener));

    const target = MapFocusTarget(kind: MapFocusKind.gpxRoute, id: 'r-42');
    PendingMapFocus.request(target);
    expect(notified, 1);
    expect(PendingMapFocus.take(), target);
    expect(PendingMapFocus.take(), isNull);
  });

  test('BackupImportResult carries resolvedIds for share imports', () {
    const res = BackupImportResult(
      {'hunting_spots': 0},
      {'hunting_spots': 1},
      0,
      resolvedIds: {'hunting_spots': ['spot-existing']},
    );
    expect(
      PendingMapFocus.resolveFromShare(res.resolvedIds),
      const MapFocusTarget(kind: MapFocusKind.stand, id: 'spot-existing'),
    );
  });
}
