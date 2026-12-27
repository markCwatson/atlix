import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'astronomy_engine.dart';
import 'sgp4.dart';
import 'sky_layers.dart';
import 'sky_projection.dart';
import 'star_catalog_service.dart';

/// Counts expensive sky computations so tests can verify that hidden layers
/// are not computed at all.
class SkyComputeStats {
  int starPositions = 0;
  int constellationPoints = 0;
  int boundaryPoints = 0;
  int planetEphemerides = 0;
  int sunMoonEphemerides = 0;
  int satellitePropagations = 0;

  void reset() {
    starPositions = 0;
    constellationPoints = 0;
    boundaryPoints = 0;
    planetEphemerides = 0;
    sunMoonEphemerides = 0;
    satellitePropagations = 0;
  }
}

class SceneStar {
  final CatalogStar star;
  final SkyVec vec;
  const SceneStar(this.star, this.vec);
}

class ScenePolyline {
  final List<SkyVec> points;
  const ScenePolyline(this.points);
}

class SceneConstellation {
  final ConstellationFigure figure;
  final List<ScenePolyline> lines;
  final SkyVec center;
  const SceneConstellation(this.figure, this.lines, this.center);
}

class SceneBody {
  final CelestialBody body;
  final SkyVec vec;
  final double magnitude;
  final MoonPhaseInfo? moonPhase;
  const SceneBody(this.body, this.vec, this.magnitude, this.moonPhase);
}

class SceneSatellite {
  final SkyVec vec;
  final SatelliteLookAngles look;
  const SceneSatellite(this.vec, this.look);
}

/// Sky positions at one instant, in horizontal coordinates. Independent of
/// where the device points, so it is recomputed only when time, location or
/// the visible layers change, not on every sensor frame.
class SkyScene {
  final DateTime utc;
  final List<SceneStar> stars;
  final List<SceneConstellation> constellations;
  final List<ScenePolyline> boundaries;
  final List<SceneBody> bodies;
  final SceneSatellite? iss;
  final SkyVec? pleiades;

  const SkyScene({
    required this.utc,
    required this.stars,
    required this.constellations,
    required this.boundaries,
    required this.bodies,
    required this.iss,
    required this.pleiades,
  });

  static final SkyScene empty = SkyScene(
    utc: DateTime.utc(2000),
    stars: const [],
    constellations: const [],
    boundaries: const [],
    bodies: const [],
    iss: null,
    pleiades: null,
  );
}

/// IAU constellation boundary polygons (J2000), from d3-celestial (BSD-3).
class ConstellationBoundaries {
  ConstellationBoundaries._();

  static const String assetPath = 'assets/sky/constellation_bounds.json.gz';
  static List<List<({double raDeg, double decDeg})>>? _cached;

  static Future<List<List<({double raDeg, double decDeg})>>> load(
      {AssetBundle? bundle}) async {
    if (_cached != null) return _cached!;
    final data = await (bundle ?? rootBundle).load(assetPath);
    final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    final map = jsonDecode(utf8.decode(gzip.decode(bytes))) as Map<String, dynamic>;
    _cached = parse(map);
    return _cached!;
  }

  static List<List<({double raDeg, double decDeg})>> parse(Map<String, dynamic> map) {
    final out = <List<({double raDeg, double decDeg})>>[];
    for (final b in (map['boundaries'] as List).cast<Map<String, dynamic>>()) {
      final pts = <({double raDeg, double decDeg})>[];
      for (final p in (b['pts'] as List).cast<List>()) {
        pts.add((raDeg: (p[0] as num).toDouble(), decDeg: (p[1] as num).toDouble()));
      }
      if (pts.length >= 2) out.add(pts);
    }
    return out;
  }
}

/// Builds a [SkyScene], skipping every computation for layers that are off.
/// Placeholder centre for constellations whose name label is not computed.
const SkyVec _noCentre = SkyVec(0, 0, 1, 0, 90);

class SkySceneBuilder {
  final SkyCatalog? catalog;
  final List<List<({double raDeg, double decDeg})>>? boundaries;
  final Tle? issTle;
  final double lat;
  final double lon;
  final SkyComputeStats stats;

  SkySceneBuilder({
    required this.catalog,
    required this.boundaries,
    required this.issTle,
    required this.lat,
    required this.lon,
    SkyComputeStats? stats,
  }) : stats = stats ?? SkyComputeStats();

  SkyVec _star(double ra, double dec, {double pmRa = 0, double pmDec = 0, required DateTime utc}) {
    final h = AstronomyEngine.starPosition(
      raJ2000Deg: ra,
      decJ2000Deg: dec,
      pmRaArcsecYr: pmRa,
      pmDecArcsecYr: pmDec,
      utc: utc,
      latDeg: lat,
      lonDeg: lon,
    );
    return SkyVec.fromHorizontal(h.azimuthDeg, h.altitudeDeg);
  }

  SkyScene build({
    required DateTime utc,
    required StarFinderPrefs prefs,
  }) {
    final layers = prefs.layers;
    final cat = catalog;
    final stars = <SceneStar>[];
    final figures = <SceneConstellation>[];
    final bounds = <ScenePolyline>[];
    final bodies = <SceneBody>[];
    SceneSatellite? iss;
    SkyVec? pleiades;

    if (cat != null && layers.stars) {
      final curated = prefs.detail.curatedStars && prefs.customMagnitudeLimit == null;
      final limit = prefs.effectiveMagnitudeLimit;
      for (final s in cat.stars) {
        if (curated) {
          if (s.name.isEmpty || !kSimpleStarNames.contains(s.name)) continue;
        } else if (s.mag > limit) {
          continue;
        }
        stats.starPositions++;
        stars.add(SceneStar(
          s,
          _star(s.raDeg, s.decDeg, pmRa: s.pmRa, pmDec: s.pmDec, utc: utc),
        ));
      }
    }

    if (cat != null && (layers.constellationLines || layers.constellationNames)) {
      final curated = prefs.detail.curatedConstellations;
      // Centres are only used for constellation name labels.
      final needCentres = layers.constellationNames && layers.labels;
      for (final c in cat.constellations) {
        if (curated && !kSimpleConstellationIds.contains(c.id)) continue;
        final lines = <ScenePolyline>[];
        if (layers.constellationLines) {
          for (final poly in c.lines) {
            final pts = <SkyVec>[];
            for (final p in poly) {
              stats.constellationPoints++;
              pts.add(_star(p.raDeg, p.decDeg, utc: utc));
            }
            if (pts.length >= 2) lines.add(ScenePolyline(pts));
          }
        }
        SkyVec centre;
        if (needCentres) {
          stats.constellationPoints++;
          centre = _star(c.centerRaDeg, c.centerDecDeg, utc: utc);
        } else {
          centre = _noCentre;
        }
        figures.add(SceneConstellation(c, lines, centre));
      }
      if (curated && layers.constellationNames && layers.labels) {
        pleiades = _star(kPleiadesRaDeg, kPleiadesDecDeg, utc: utc);
      }
    }

    final b = boundaries;
    if (b != null && layers.constellationBoundaries) {
      for (final ring in b) {
        final pts = <SkyVec>[];
        for (final p in ring) {
          stats.boundaryPoints++;
          pts.add(_star(p.raDeg, p.decDeg, utc: utc));
        }
        bounds.add(ScenePolyline(pts));
      }
    }

    for (final body in CelestialBody.values) {
      final isSunMoon = body == CelestialBody.sun || body == CelestialBody.moon;
      if (isSunMoon ? !layers.sunMoon : !layers.planets) continue;
      if (isSunMoon) {
        stats.sunMoonEphemerides++;
      } else {
        stats.planetEphemerides++;
      }
      final pos = AstronomyEngine.bodyPosition(
        body: body,
        utc: utc,
        latDeg: lat,
        lonDeg: lon,
      );
      bodies.add(SceneBody(
        body,
        SkyVec.fromHorizontal(pos.horizontal.azimuthDeg, pos.horizontal.altitudeDeg),
        pos.magnitude,
        body == CelestialBody.moon ? AstronomyEngine.moonPhase(utc) : null,
      ));
    }

    final tle = issTle;
    if (tle != null && layers.satellites) {
      stats.satellitePropagations++;
      final la = Sgp4Propagator(tle).lookAngles(utc: utc, latDeg: lat, lonDeg: lon);
      if (la != null) {
        iss = SceneSatellite(SkyVec.fromHorizontal(la.azimuthDeg, la.elevationDeg), la);
      }
    }

    return SkyScene(
      utc: utc,
      stars: stars,
      constellations: figures,
      boundaries: bounds,
      bodies: bodies,
      iss: iss,
      pleiades: pleiades,
    );
  }
}
