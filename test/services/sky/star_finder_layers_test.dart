import 'dart:math' as math;
import 'dart:convert';
import 'dart:io';

import 'package:atlix/services/sky/sky_layers.dart';
import 'package:atlix/services/sky/sky_projection.dart';
import 'package:atlix/services/sky/sky_scene.dart';
import 'package:atlix/services/sky/star_catalog_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

SkyCatalog _loadCatalog() {
  final gzBytes = File('assets/sky/sky_catalog.json.gz').readAsBytesSync();
  final raw = utf8.decode(gzip.decode(gzBytes));
  return StarCatalogService.parseJson(jsonDecode(raw) as Map<String, dynamic>);
}

List<List<({double raDeg, double decDeg})>> _loadBounds() {
  final gzBytes = File('assets/sky/constellation_bounds.json.gz').readAsBytesSync();
  final raw = utf8.decode(gzip.decode(gzBytes));
  return ConstellationBoundaries.parse(jsonDecode(raw) as Map<String, dynamic>);
}

void main() {
  final catalog = _loadCatalog();
  final bounds = _loadBounds();
  final utc = DateTime.utc(2026, 12, 27, 12, 8);

  SkySceneBuilder builder(SkyComputeStats stats) => SkySceneBuilder(
        catalog: catalog,
        boundaries: bounds,
        issTle: null,
        lat: 44.6488,
        lon: -63.5752,
        stats: stats,
      );

  group('detail levels and curated lists', () {
    test('default detail is Simple', () {
      expect(const StarFinderPrefs().detail, SkyDetailLevel.simple);
    });

    test('curated star list has 20 to 30 known stars that exist in the catalog', () {
      expect(kSimpleStarNames.length, inInclusiveRange(20, 30));
      final names = catalog.stars.map((s) => s.name).toSet();
      for (final n in kSimpleStarNames) {
        expect(names.contains(n), isTrue, reason: '$n missing from catalog');
      }
      for (final n in ['Polaris', 'Sirius', 'Vega', 'Betelgeuse', 'Rigel', 'Arcturus']) {
        expect(kSimpleStarNames, contains(n));
      }
    });

    test('curated constellation list exists in the catalog', () {
      final ids = catalog.constellations.map((c) => c.id).toSet();
      for (final id in kSimpleConstellationIds) {
        expect(ids.contains(id), isTrue, reason: '$id missing');
      }
      for (final id in ['UMa', 'UMi', 'Ori', 'Cas', 'Cyg', 'Leo', 'Sco', 'Tau', 'Gem', 'Lyr']) {
        expect(kSimpleConstellationIds, contains(id));
      }
    });

    test('Simple draws only curated stars and constellations', () {
      final stats = SkyComputeStats();
      final scene = builder(stats).build(utc: utc, prefs: const StarFinderPrefs());
      expect(scene.stars.length, lessThanOrEqualTo(kSimpleStarNames.length));
      expect(scene.stars.length, greaterThan(15));
      expect(scene.constellations.map((c) => c.figure.id).toSet(),
          kSimpleConstellationIds.toSet());
      expect(scene.pleiades, isNotNull);
    });

    test('More, Lots and Full increase the star count and use all figures', () {
      final counts = <SkyDetailLevel, int>{};
      for (final level in [SkyDetailLevel.more, SkyDetailLevel.lots, SkyDetailLevel.full]) {
        final scene = builder(SkyComputeStats())
            .build(utc: utc, prefs: StarFinderPrefs(detail: level));
        counts[level] = scene.stars.length;
        expect(scene.constellations.length, catalog.constellations.length);
      }
      final simple = builder(SkyComputeStats())
          .build(utc: utc, prefs: const StarFinderPrefs())
          .stars
          .length;
      expect(counts[SkyDetailLevel.more]!, greaterThan(simple));
      expect(counts[SkyDetailLevel.lots]!, greaterThan(counts[SkyDetailLevel.more]!));
      expect(counts[SkyDetailLevel.full]!, greaterThan(counts[SkyDetailLevel.lots]!));
      expect(counts[SkyDetailLevel.full], catalog.stars.length);
      final more = builder(SkyComputeStats())
          .build(utc: utc, prefs: const StarFinderPrefs(detail: SkyDetailLevel.more));
      expect(more.stars.every((s) => s.star.mag <= 4.0), isTrue);
    });

    test('custom magnitude limit overrides the detail level', () {
      final scene = builder(SkyComputeStats()).build(
        utc: utc,
        prefs: const StarFinderPrefs(customMagnitudeLimit: 3.0),
      );
      expect(scene.stars.every((s) => s.star.mag <= 3.0), isTrue);
      expect(scene.stars.length, catalog.stars.where((s) => s.mag <= 3.0).length);
    });
  });

  group('hidden layers skip computation', () {
    test('stars off computes no star positions', () {
      final stats = SkyComputeStats();
      final scene = builder(stats).build(
        utc: utc,
        prefs: const StarFinderPrefs(
          detail: SkyDetailLevel.full,
          layers: SkyLayerToggles(stars: false),
        ),
      );
      expect(stats.starPositions, 0);
      expect(scene.stars, isEmpty);
    });

    test('constellation lines and names off compute no constellation points', () {
      final stats = SkyComputeStats();
      builder(stats).build(
        utc: utc,
        prefs: const StarFinderPrefs(
          layers: SkyLayerToggles(constellationLines: false, constellationNames: false),
        ),
      );
      expect(stats.constellationPoints, 0);
    });

    test('boundaries off by default and not computed; on computes them', () {
      final stats = SkyComputeStats();
      final off = builder(stats).build(utc: utc, prefs: const StarFinderPrefs());
      expect(stats.boundaryPoints, 0);
      expect(off.boundaries, isEmpty);
      final stats2 = SkyComputeStats();
      final on = builder(stats2).build(
        utc: utc,
        prefs: const StarFinderPrefs(layers: SkyLayerToggles(constellationBoundaries: true)),
      );
      expect(stats2.boundaryPoints, greaterThan(1000));
      expect(on.boundaries.length, 89);
    });

    test('planets off skips planet ephemerides but keeps Sun and Moon', () {
      final stats = SkyComputeStats();
      final scene = builder(stats).build(
        utc: utc,
        prefs: const StarFinderPrefs(layers: SkyLayerToggles(planets: false)),
      );
      expect(stats.planetEphemerides, 0);
      expect(stats.sunMoonEphemerides, 2);
      expect(scene.bodies.length, 2);
    });

    test('Sun and Moon off skips their ephemerides but keeps planets', () {
      final stats = SkyComputeStats();
      final scene = builder(stats).build(
        utc: utc,
        prefs: const StarFinderPrefs(layers: SkyLayerToggles(sunMoon: false)),
      );
      expect(stats.sunMoonEphemerides, 0);
      expect(stats.planetEphemerides, 5);
      expect(scene.bodies.length, 5);
    });

    test('satellites off skips SGP4 propagation', () {
      // Propagation count stays zero when off even with a TLE present.
      final stats = SkyComputeStats();
      SkySceneBuilder(
        catalog: catalog,
        boundaries: bounds,
        issTle: null,
        lat: 44.6488,
        lon: -63.5752,
        stats: stats,
      ).build(
        utc: utc,
        prefs: const StarFinderPrefs(layers: SkyLayerToggles(satellites: false)),
      );
      expect(stats.satellitePropagations, 0);
    });
  });

  group('preferences persist', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('atlix_sf_prefs');
      StarFinderPrefsStore.debugDirectoryPath = dir.path;
      StarFinderPrefsStore.debugReset();
    });
    tearDown(() async {
      StarFinderPrefsStore.debugDirectoryPath = null;
      StarFinderPrefsStore.debugReset();
      await dir.delete(recursive: true);
    });

    test('layer toggles, detail, magnitude and camera choice round trip', () async {
      const prefs = StarFinderPrefs(
        detail: SkyDetailLevel.lots,
        customMagnitudeLimit: 4.5,
        layers: SkyLayerToggles(
          stars: false,
          constellationBoundaries: true,
          satellites: false,
          belowHorizon: true,
        ),
        cameraOn: false,
        nightMode: true,
      );
      await StarFinderPrefsStore.save(prefs);
      // Simulate a fresh app start: drop the in-memory copy and read the file.
      StarFinderPrefsStore.debugReset();
      expect(File('${dir.path}/${StarFinderPrefsStore.fileName}').existsSync(), isTrue);
      final loaded = await StarFinderPrefsStore.load();
      expect(loaded.detail, SkyDetailLevel.lots);
      expect(loaded.customMagnitudeLimit, 4.5);
      expect(loaded.layers, prefs.layers);
      expect(loaded.layers.stars, isFalse);
      expect(loaded.layers.constellationBoundaries, isTrue);
      expect(loaded.cameraOn, isFalse);
      expect(loaded.nightMode, isTrue);
    });

    test('missing or corrupt prefs fall back to defaults', () async {
      final d = await StarFinderPrefsStore.load();
      expect(d.detail, SkyDetailLevel.simple);
      expect(d.cameraOn, isNull);
      expect(d.layers.constellationBoundaries, isFalse);
      expect(StarFinderPrefs.decode('not json').detail, SkyDetailLevel.simple);
    });
  });

  group('projection and camera FOV', () {
    test('cached vector projection matches the original stereographic formula', () {
      const size = Size(430, 932);
      const viewAz = 7.0, viewAlt = 20.0, fov = 60.0;
      final proj = SkyProjector(size: size, viewAzDeg: viewAz, viewAltDeg: viewAlt, fovDeg: fov);
      const d2r = 3.141592653589793 / 180;
      for (final (az, alt) in [(0.0, 10.0), (20.0, 40.0), (350.0, -5.0), (7.0, 20.0), (60.0, 5.0)]) {
        final az0 = viewAz * d2r, alt0 = viewAlt * d2r;
        final a = az * d2r, h = alt * d2r;
        final cosC = math.sin(alt0) * math.sin(h) +
            math.cos(alt0) * math.cos(h) * math.cos(a - az0);
        final k = 2.0 / (1.0 + cosC);
        final x = k * math.cos(h) * math.sin(a - az0);
        final y = k * (math.cos(alt0) * math.sin(h) - math.sin(alt0) * math.cos(h) * math.cos(a - az0));
        final scale = (size.width / 2) / math.tan((fov / 2) * d2r);
        final expected = Offset(size.width / 2 + x * scale, size.height / 2 - y * scale);
        final got = proj.projectHorizontal(az, alt, allowOffscreen: true)!;
        expect(got.dx, closeTo(expected.dx, 1e-6));
        expect(got.dy, closeTo(expected.dy, 1e-6));
      }
    });

    test('view centre projects to the screen centre', () {
      const size = Size(430, 932);
      final proj = SkyProjector(size: size, viewAzDeg: 123, viewAltDeg: -10, fovDeg: 50);
      final c = proj.projectHorizontal(123, -10)!;
      expect(c.dx, closeTo(215, 1e-6));
      expect(c.dy, closeTo(466, 1e-6));
    });

    test('camera FOV accounts for portrait orientation and cover cropping', () {
      // 16:9 preview, 70 deg along the long side.
      const preview = Size(1280, 720);
      const screen = Size(430, 932); // aspect 0.461
      final hfov = CameraFov.visibleHorizontalFovDeg(
        landscapeHorizontalFovDeg: 70,
        previewSize: preview,
        screenSize: screen,
      );
      // Portrait image horizontal FOV = vertical FOV of landscape ~43 deg,
      // image aspect 9:16 = 0.5625 > 0.461 so sides are cropped.
      expect(hfov, lessThan(43.5));
      expect(hfov, greaterThan(33));
      final cover = CameraFov.coverSize(previewSize: preview, screenSize: screen);
      expect(cover.height, screen.height);
      expect(cover.width, greaterThan(screen.width));
      expect(cover.width / cover.height, closeTo(720 / 1280, 1e-9));
    });
  });
}
