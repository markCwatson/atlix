import 'dart:io';

import 'package:atlix/services/last_location_store.dart';
import 'package:atlix/services/startup_camera_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

const halifax = LatLonPoint(44.6488, -63.5752);
const halifaxLater = LatLonPoint(44.6500, -63.5700);
const cached = LatLonPoint(44.6400, -63.5800);

void main() {
  group('StartupCameraController', () {
    test(
      'location arrives before map is created -> centres once map ready',
      () {
        final c = StartupCameraController();
        c.setLiveFix(halifax);
        expect(c.takeNextMove(), StartupCameraMove.none); // map not ready
        expect(c.initialCenter, halifax);
        c.markMapReady();
        expect(c.takeNextMove(), StartupCameraMove.centerOnLiveFix);
        expect(c.takeNextMove(), StartupCameraMove.none);
        c.setLiveFix(halifaxLater);
        expect(c.takeNextMove(), StartupCameraMove.none); // only once
      },
    );

    test('map created before location, with last known -> shows last known, '
        'then centres on live fix', () {
      final c = StartupCameraController();
      c.setLastKnown(cached);
      c.markMapReady();
      expect(c.initialCenter, cached);
      expect(c.takeNextMove(), StartupCameraMove.jumpToLastKnown);
      expect(c.takeNextMove(), StartupCameraMove.none);
      expect(c.appliedTarget, cached);
      c.setLiveFix(halifax);
      expect(c.takeNextMove(), StartupCameraMove.centerOnLiveFix);
      expect(c.appliedTarget, halifax);
      c.setLiveFix(halifaxLater);
      expect(c.takeNextMove(), StartupCameraMove.none);
    });

    test(
      'map created before location, no last known -> centres on live fix',
      () {
        final c = StartupCameraController();
        c.markMapReady();
        expect(c.initialCenter, isNull);
        expect(c.takeNextMove(), StartupCameraMove.none);
        c.setLiveFix(halifax);
        expect(c.takeNextMove(), StartupCameraMove.centerOnLiveFix);
      },
    );

    test('last known loaded after map created -> jumps to it', () {
      final c = StartupCameraController();
      c.markMapReady();
      expect(c.takeNextMove(), StartupCameraMove.none);
      c.setLastKnown(cached);
      expect(c.takeNextMove(), StartupCameraMove.jumpToLastKnown);
    });

    test('live fix before map, last known loaded later -> live fix wins', () {
      final c = StartupCameraController();
      c.setLiveFix(halifax);
      c.setLastKnown(cached);
      expect(c.initialCenter, halifax);
      c.markMapReady();
      expect(c.takeNextMove(), StartupCameraMove.centerOnLiveFix);
      expect(c.appliedTarget, halifax);
    });

    test('user pans before live fix arrives -> does not recentre', () {
      final c = StartupCameraController();
      c.setLastKnown(cached);
      c.markMapReady();
      expect(c.takeNextMove(), StartupCameraMove.jumpToLastKnown);
      c.markUserMovedMap();
      c.setLiveFix(halifax);
      expect(c.takeNextMove(), StartupCameraMove.none);
      expect(c.appliedTarget, isNull);
      expect(c.suppressed, isTrue);
    });

    test('user pans before map is created -> no automatic move at all', () {
      final c = StartupCameraController();
      c.setLastKnown(cached);
      c.markUserMovedMap();
      c.markMapReady();
      c.setLiveFix(halifax);
      expect(c.takeNextMove(), StartupCameraMove.none);
    });

    test('deep link / explicit target on startup -> GPS does not override', () {
      final c = StartupCameraController();
      c.markMapReady();
      c.markExplicitTarget();
      c.setLiveFix(halifax);
      expect(c.takeNextMove(), StartupCameraMove.none);
      expect(c.explicitTarget, isTrue);
    });

    test('explicit target after centring -> style reload does not reapply', () {
      final c = StartupCameraController();
      c.markMapReady();
      c.setLiveFix(halifax);
      expect(c.takeNextMove(), StartupCameraMove.centerOnLiveFix);
      c.markExplicitTarget();
      expect(c.appliedTarget, isNull);
    });

    test('no GPS and no saved location -> stays put, no crash', () {
      final c = StartupCameraController();
      c.setLastKnown(null);
      c.markMapReady();
      expect(c.initialCenter, isNull);
      expect(c.takeNextMove(), StartupCameraMove.none);
      expect(c.appliedTarget, isNull);
    });

    test('invalid coordinates are ignored', () {
      final c = StartupCameraController();
      c.setLastKnown(const LatLonPoint(0, 0));
      c.setLastKnown(const LatLonPoint(double.nan, 5));
      c.setLastKnown(const LatLonPoint(95, 5));
      c.setLiveFix(const LatLonPoint(10, 200));
      c.markMapReady();
      expect(c.initialCenter, isNull);
      expect(c.takeNextMove(), StartupCameraMove.none);
    });

    test('map re-created after centring does not recentre again', () {
      final c = StartupCameraController();
      c.markMapReady();
      c.setLiveFix(halifax);
      expect(c.takeNextMove(), StartupCameraMove.centerOnLiveFix);
      c.markMapReady();
      expect(c.takeNextMove(), StartupCameraMove.none);
    });
  });

  group('saved map viewport', () {
    const vp = MapViewport(LatLonPoint(45.07, -64.49), 12.5);

    test(
      'saved viewport exists -> restored; live GPS fix does not override',
      () {
        final c = StartupCameraController();
        c.setSavedViewport(vp);
        c.setLastKnown(cached);
        expect(c.initialCenter, vp.center);
        expect(c.initialZoom, 12.5);
        c.markMapReady();
        expect(c.takeNextMove(), StartupCameraMove.restoreViewport);
        expect(c.takeNextMove(), StartupCameraMove.none);
        c.setLiveFix(halifax);
        expect(c.takeNextMove(), StartupCameraMove.none);
        expect(c.appliedTarget, vp.center);
      },
    );

    test(
      'live fix arrives before map, saved viewport exists -> viewport wins',
      () {
        final c = StartupCameraController();
        c.setLiveFix(halifax);
        c.setSavedViewport(vp);
        expect(c.initialCenter, vp.center);
        c.markMapReady();
        expect(c.takeNextMove(), StartupCameraMove.restoreViewport);
        expect(c.takeNextMove(), StartupCameraMove.none);
      },
    );

    test('saved viewport loaded late (after GPS centred) -> restores viewport '
        'unless the user moved the map', () {
      final c = StartupCameraController();
      c.markMapReady();
      c.setLiveFix(halifax);
      expect(c.takeNextMove(), StartupCameraMove.centerOnLiveFix);
      c.setSavedViewport(vp);
      expect(c.takeNextMove(), StartupCameraMove.restoreViewport);

      final d = StartupCameraController();
      d.markMapReady();
      d.setLiveFix(halifax);
      expect(d.takeNextMove(), StartupCameraMove.centerOnLiveFix);
      d.markUserMovedMap();
      d.setSavedViewport(vp);
      expect(d.takeNextMove(), StartupCameraMove.none);
    });

    test('explicit target / deep link wins over saved viewport', () {
      final c = StartupCameraController();
      c.setSavedViewport(vp);
      c.markMapReady();
      c.markExplicitTarget();
      expect(c.takeNextMove(), StartupCameraMove.none);
      c.setLiveFix(halifax);
      expect(c.takeNextMove(), StartupCameraMove.none);
      expect(c.appliedTarget, isNull);
    });

    test('no saved viewport (first launch) -> last known then live fix', () {
      final c = StartupCameraController();
      c.setSavedViewport(null);
      c.setLastKnown(cached);
      expect(c.initialZoom, isNull);
      c.markMapReady();
      expect(c.takeNextMove(), StartupCameraMove.jumpToLastKnown);
      c.setLiveFix(halifax);
      expect(c.takeNextMove(), StartupCameraMove.centerOnLiveFix);
    });

    test('invalid saved viewport is ignored', () {
      final c = StartupCameraController();
      c.setSavedViewport(const MapViewport(LatLonPoint(0, 0), 10));
      c.setSavedViewport(const MapViewport(halifax, double.nan));
      c.setSavedViewport(const MapViewport(halifax, 40));
      expect(c.savedViewport, isNull);
    });

    test('shouldSaveViewport rejects the untouched USA fallback', () {
      const usa = MapViewport(LatLonPoint(39.8283, -98.5795), 4.0);
      final c = StartupCameraController();
      c.markMapReady();
      expect(c.shouldSaveViewport(usa), isFalse);
      expect(c.shouldSaveViewport(vp), isFalse); // nothing real shown yet
      c.setLiveFix(halifax);
      expect(c.takeNextMove(), StartupCameraMove.centerOnLiveFix);
      expect(c.shouldSaveViewport(vp), isTrue);
      expect(c.shouldSaveViewport(usa), isFalse);

      final d = StartupCameraController();
      d.markMapReady();
      d.markUserMovedMap(); // user panned away from the fallback
      expect(d.shouldSaveViewport(const MapViewport(halifax, 9)), isTrue);
    });
  });

  group('LastLocationStore', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('atlix_last_loc');
      Hive.init(dir.path);
    });
    tearDown(() async {
      await Hive.close();
      dir.deleteSync(recursive: true);
    });

    test('round-trips the last location across reopen', () async {
      const store = LastLocationStore();
      expect(await store.load(), isNull);
      final at = DateTime.fromMillisecondsSinceEpoch(1_800_000_000_000);
      await store.save(halifax, recordedAt: at);
      await Hive.close();
      Hive.init(dir.path);
      final loaded = await store.load();
      expect(loaded, isNotNull);
      expect(loaded!.point, halifax);
      expect(loaded.recordedAt, at);
    });

    test('corrupt or invalid stored values load as null', () async {
      const store = LastLocationStore();
      final box = await Hive.openBox(LastLocationStore.boxName);
      await box.put(LastLocationStore.key, 'not json');
      expect(await store.load(), isNull);
      await box.put(LastLocationStore.key, '{"lat": 0, "lon": 0}');
      expect(await store.load(), isNull);
      await box.put(LastLocationStore.key, 42);
      expect(await store.load(), isNull);
    });

    test('viewport round-trips across reopen', () async {
      const store = LastLocationStore();
      expect(await store.loadViewport(), isNull);
      const vp = MapViewport(LatLonPoint(45.07, -64.49), 12.5);
      await store.saveViewport(vp);
      await Hive.close();
      Hive.init(dir.path);
      expect(await store.loadViewport(), vp);
    });

    test('corrupt or invalid stored viewports load as null', () async {
      const store = LastLocationStore();
      final box = await Hive.openBox(LastLocationStore.boxName);
      await box.put(LastLocationStore.viewportKey, '{bad');
      expect(await store.loadViewport(), isNull);
      await box.put(
        LastLocationStore.viewportKey,
        '{"lat": 45.0, "lon": -64.0}', // missing zoom
      );
      expect(await store.loadViewport(), isNull);
      await box.put(
        LastLocationStore.viewportKey,
        '{"lat": 45.0, "lon": -64.0, "zoom": 99}',
      );
      expect(await store.loadViewport(), isNull);
      await box.put(LastLocationStore.viewportKey, 7);
      expect(await store.loadViewport(), isNull);
    });

    test('newestSavedLocation picks the newer record', () {
      final older = SavedLocation(cached, DateTime(2026, 12, 1));
      final newer = SavedLocation(halifax, DateTime(2026, 12, 18));
      expect(newestSavedLocation(older, newer)!.point, halifax);
      expect(newestSavedLocation(newer, older)!.point, halifax);
      expect(newestSavedLocation(null, older)!.point, cached);
      expect(newestSavedLocation(newer, null)!.point, halifax);
      expect(newestSavedLocation(null, null), isNull);
      final undated = SavedLocation(cached);
      expect(newestSavedLocation(undated, newer)!.point, halifax);
    });
  });
}
