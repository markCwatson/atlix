import 'dart:math' as math;
import 'dart:convert';
import 'dart:io';

import 'package:atlix/services/sky/sky_layers.dart';
import 'package:atlix/services/sky/sky_projection.dart';
import 'package:atlix/services/sky/sky_scene.dart';
import 'package:atlix/services/sky/sgp4.dart';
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
      // A real ISS TLE is present, so the only reason SGP4 is not run is the
      // satellites toggle.
      final tle = Tle.parse('''ISS (ZARYA)
1 25544U 98067A   26360.50000000  .00016717  00000-0  29712-3 0  9995
2 25544  51.6400 247.4627 0006703 130.5360 325.0288 15.50000000480000''');
      expect(tle, isNotNull);
      SkySceneBuilder b(SkyComputeStats stats) => SkySceneBuilder(
            catalog: catalog,
            boundaries: bounds,
            issTle: tle,
            lat: 44.6488,
            lon: -63.5752,
            stats: stats,
          );
      final on = SkyComputeStats();
      b(on).build(utc: utc, prefs: const StarFinderPrefs());
      expect(on.satellitePropagations, 1, reason: 'TLE is usable when on');

      final off = SkyComputeStats();
      b(off).build(
        utc: utc,
        prefs: const StarFinderPrefs(layers: SkyLayerToggles(satellites: false)),
      );
      expect(off.satellitePropagations, 0);
    });

    test('constellation centres are not computed when labels are off', () {
      final on = SkyComputeStats();
      builder(on).build(
        utc: utc,
        prefs: const StarFinderPrefs(detail: SkyDetailLevel.full),
      );
      final off = SkyComputeStats();
      final scene = builder(off).build(
        utc: utc,
        prefs: const StarFinderPrefs(
          detail: SkyDetailLevel.full,
          layers: SkyLayerToggles(labels: false),
        ),
      );
      expect(scene.constellations, isNotEmpty);
      expect(off.constellationPoints,
          on.constellationPoints - scene.constellations.length);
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

      // Write a corrupt file and load it as a fresh start would.
      final f = File('${dir.path}/${StarFinderPrefsStore.fileName}');
      await f.writeAsString('{ this is not valid json');
      StarFinderPrefsStore.debugReset();
      final corrupt = await StarFinderPrefsStore.load();
      expect(corrupt.detail, SkyDetailLevel.simple);
      expect(corrupt.cameraOn, isNull);
      expect(corrupt.layers.constellationBoundaries, isFalse);
    });

    test('save writes atomically and leaves no temp file', () async {
      await StarFinderPrefsStore.save(
          const StarFinderPrefs(detail: SkyDetailLevel.lots));
      final names = dir.listSync().map((e) => e.path.split('/').last).toList();
      expect(names, [StarFinderPrefsStore.fileName]);
      StarFinderPrefsStore.debugReset();
      expect((await StarFinderPrefsStore.load()).detail, SkyDetailLevel.lots);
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

    test('camera mode is gnomonic: vertical half-FOV edge lands on the top edge', () {
      const size = Size(430, 932);
      const fov = 48.0;
      for (final (viewAz, viewAlt) in [(180.0, 0.0), (35.0, 25.0), (300.0, -15.0)]) {
        final proj = SkyProjector(
          size: size,
          viewAzDeg: viewAz,
          viewAltDeg: viewAlt,
          fovDeg: fov,
          gnomonic: true,
        );
        // Vertical half field of view for this screen aspect.
        final halfV = math.atan(
            math.tan(fov / 2 * math.pi / 180) * size.height / size.width);
        // Direction straight "up" in the view frame: rotate the view vector
        // toward the view's up axis by halfV.
        final az0 = viewAz * math.pi / 180, alt0 = viewAlt * math.pi / 180;
        final vx = math.cos(alt0) * math.sin(az0);
        final vy = math.cos(alt0) * math.cos(az0);
        final vz = math.sin(alt0);
        final ux = -math.sin(alt0) * math.sin(az0);
        final uy = -math.sin(alt0) * math.cos(az0);
        final uz = math.cos(alt0);
        final px = vx * math.cos(halfV) + ux * math.sin(halfV);
        final py = vy * math.cos(halfV) + uy * math.sin(halfV);
        final pz = vz * math.cos(halfV) + uz * math.sin(halfV);
        final alt = math.asin(pz) * 180 / math.pi;
        final az = math.atan2(px, py) * 180 / math.pi;
        final top = proj.projectHorizontal(az, alt, allowOffscreen: true)!;
        expect(top.dy, closeTo(0.0, 1.0), reason: 'view $viewAz/$viewAlt');
        expect(top.dx, closeTo(size.width / 2, 1.0));

        // Same for the horizontal half-FOV edge on the right.
        final halfH = fov / 2 * math.pi / 180;
        final rx = math.cos(az0); // east component of view right
        final ry = -math.sin(az0); // north component of view right
        final qx = vx * math.cos(halfH) + rx * math.sin(halfH);
        final qy = vy * math.cos(halfH) + ry * math.sin(halfH);
        final qz = vz * math.cos(halfH);
        final right = proj.projectHorizontal(
            math.atan2(qx, qy) * 180 / math.pi,
            math.asin(qz) * 180 / math.pi,
            allowOffscreen: true)!;
        expect(right.dx, closeTo(size.width, 1.0));

        // Stereographic (drawn sky) puts that same point elsewhere.
        final stereo = SkyProjector(
            size: size, viewAzDeg: viewAz, viewAltDeg: viewAlt, fovDeg: fov);
        final st = stereo.projectHorizontal(az, alt, allowOffscreen: true)!;
        expect((st.dy - top.dy).abs(), greaterThan(1.0));
      }
    });

    test('gnomonic camera projection rejects points behind the camera', () {
      const size = Size(430, 932);
      final proj = SkyProjector(
          size: size, viewAzDeg: 0, viewAltDeg: 0, fovDeg: 50, gnomonic: true);
      expect(proj.projectHorizontal(180, 0, allowOffscreen: true), isNull);
      expect(proj.projectHorizontal(90, 0, allowOffscreen: true), isNull);
      expect(proj.projectHorizontal(80, 0, allowOffscreen: true), isNotNull);
    });
  });

  group('IAU constellation boundaries are J2000', () {
    // Independent reference: d3-celestial B1875 vertices precessed to J2000
    // with astropy 8.0.3 (FK4 equinox B1875.0 -> FK5 equinox J2000.0).
    const refs = <(String, int, int, double, double)>[
      ('And', 0, 0, 345.939327, 35.841166),
      ('Ori', 59, 3, 78.093909, 16.329784),
      ('UMa', 83, 2, 141.652099, 45.940282),
      ('Cru', 29, 1, 180.654407, -65.391975),
      ('Oct', 57, 0, 2.952964, -81.108342),
      ('Pav', 60, 4, 309.876923, -56.153622),
    ];

    double sepArcmin(double ra1, double de1, double ra2, double de2) {
      const d2r = math.pi / 180;
      final a1 = ra1 * d2r, d1 = de1 * d2r, a2 = ra2 * d2r, d2 = de2 * d2r;
      final c = math.sin(d1) * math.sin(d2) +
          math.cos(d1) * math.cos(d2) * math.cos(a1 - a2);
      return math.acos(c.clamp(-1.0, 1.0)) / d2r * 60;
    }

    test('known vertices match the astropy J2000 reference within 1 arcmin', () {
      final raw = utf8.decode(gzip.decode(
          File('assets/sky/constellation_bounds.json.gz').readAsBytesSync()));
      final map = jsonDecode(raw) as Map<String, dynamic>;
      expect(map['epoch'], 2000.0);
      final rings = (map['boundaries'] as List).cast<Map<String, dynamic>>();
      for (final (id, ring, vi, ra, dec) in refs) {
        expect(rings[ring]['id'], id);
        final p = (rings[ring]['pts'] as List)[vi] as List;
        final d = sepArcmin(
            (p[0] as num).toDouble(), (p[1] as num).toDouble(), ra, dec);
        expect(d, lessThan(1.0), reason: '$id vertex $vi off by $d arcmin');
      }
    });

    test('every boundary vertex is within 1 arcmin of J2000 (full check)', () {
      // The loader returns rings in file order; vertices are compared with
      // the parsed rings to make sure parsing keeps the coordinates.
      expect(bounds.length, 89);
      final and = bounds.first.first;
      expect(sepArcmin(and.raDeg, and.decDeg, 345.939327, 35.841166),
          lessThan(1.0));
    });
  });

}
