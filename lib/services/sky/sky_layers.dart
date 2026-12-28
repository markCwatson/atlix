import 'dart:convert';

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart' as path_provider;

/// Detail levels for the Star Finder, stepped from the main screen.
///
/// * [simple] (default): planets, Sun and Moon, the best-known named stars and
///   the stick figures and names of a short list of well-known constellations.
/// * [more]: every constellation figure, stars down to about magnitude 4.
/// * [lots]: every constellation figure, stars down to about magnitude 5.
/// * [full]: the whole star catalog and every constellation figure.
enum SkyDetailLevel {
  simple('Simple'),
  more('More'),
  lots('Lots'),
  full('Full');

  final String label;
  const SkyDetailLevel(this.label);

  SkyDetailLevel get next =>
      SkyDetailLevel.values[(index + 1) % SkyDetailLevel.values.length];

  SkyDetailLevel get previous => SkyDetailLevel
      .values[(index - 1 + SkyDetailLevel.values.length) % SkyDetailLevel.values.length];

  /// Faintest star magnitude drawn at this level (ignored for [simple], which
  /// uses the curated star list).
  double get magnitudeLimit => switch (this) {
        SkyDetailLevel.simple => 2.5,
        SkyDetailLevel.more => 4.0,
        SkyDetailLevel.lots => 5.0,
        SkyDetailLevel.full => 6.5,
      };

  /// Whether only the curated well-known constellations are drawn.
  bool get curatedConstellations => this == SkyDetailLevel.simple;

  /// Whether only the curated well-known stars are drawn.
  bool get curatedStars => this == SkyDetailLevel.simple;
}

/// Best-known named stars shown in the Simple view (Yale BSC5 proper names as
/// stored in assets/sky/sky_catalog.json.gz).
const List<String> kSimpleStarNames = [
  'Sirius',
  'Canopus',
  'Arcturus',
  'Rigil Kentaurus',
  'Vega',
  'Capella',
  'Rigel',
  'Procyon',
  'Achernar',
  'Betelgeuse',
  'Altair',
  'Aldebaran',
  'Antares',
  'Spica',
  'Pollux',
  'Fomalhaut',
  'Deneb',
  'Regulus',
  'Castor',
  'Polaris',
  'Dubhe',
  'Alioth',
  'Alkaid',
  'Schedar',
  'Bellatrix',
  'Alnilam',
  'Mizar',
  'Mirfak',
];

/// Well-known constellations (IAU abbreviations) whose stick figures and names
/// are shown in the Simple view.
const List<String> kSimpleConstellationIds = [
  'UMa', // Ursa Major (Big Dipper)
  'UMi', // Ursa Minor (Little Dipper)
  'Ori', // Orion
  'Cas', // Cassiopeia
  'Cyg', // Cygnus
  'Leo',
  'Sco', // Scorpius
  'Tau', // Taurus (the Pleiades sit in Taurus)
  'Gem', // Gemini
  'Lyr', // Lyra
  'Peg', // Pegasus
  'And', // Andromeda
  'Boo', // Bootes
  'CMa', // Canis Major
  'Aql', // Aquila
  'Cru', // Crux
  'Sgr', // Sagittarius
];

/// Centre of the Pleiades (M45), labelled in the Simple view.
const double kPleiadesRaDeg = 56.75;
const double kPleiadesDecDeg = 24.12;

/// Per-layer visibility toggles in the Star Finder filter sheet.
class SkyLayerToggles {
  final bool stars;
  final bool constellationLines;
  final bool constellationNames;
  final bool constellationBoundaries;
  final bool planets;
  final bool sunMoon;
  final bool satellites;
  final bool labels;
  final bool grid;

  /// Show stars, lines and labels below the horizon (faded). Default off.
  final bool belowHorizon;

  const SkyLayerToggles({
    this.stars = true,
    this.constellationLines = true,
    this.constellationNames = true,
    this.constellationBoundaries = false,
    this.planets = true,
    this.sunMoon = true,
    this.satellites = true,
    this.labels = true,
    this.grid = true,
    this.belowHorizon = false,
  });

  SkyLayerToggles copyWith({
    bool? stars,
    bool? constellationLines,
    bool? constellationNames,
    bool? constellationBoundaries,
    bool? planets,
    bool? sunMoon,
    bool? satellites,
    bool? labels,
    bool? grid,
    bool? belowHorizon,
  }) =>
      SkyLayerToggles(
        stars: stars ?? this.stars,
        constellationLines: constellationLines ?? this.constellationLines,
        constellationNames: constellationNames ?? this.constellationNames,
        constellationBoundaries:
            constellationBoundaries ?? this.constellationBoundaries,
        planets: planets ?? this.planets,
        sunMoon: sunMoon ?? this.sunMoon,
        satellites: satellites ?? this.satellites,
        labels: labels ?? this.labels,
        grid: grid ?? this.grid,
        belowHorizon: belowHorizon ?? this.belowHorizon,
      );

  Map<String, dynamic> toJson() => {
        'stars': stars,
        'constellationLines': constellationLines,
        'constellationNames': constellationNames,
        'constellationBoundaries': constellationBoundaries,
        'planets': planets,
        'sunMoon': sunMoon,
        'satellites': satellites,
        'labels': labels,
        'grid': grid,
        'belowHorizon': belowHorizon,
      };

  factory SkyLayerToggles.fromJson(Map<String, dynamic> j) {
    const d = SkyLayerToggles();
    bool b(String k, bool def) => j[k] is bool ? j[k] as bool : def;
    return SkyLayerToggles(
      stars: b('stars', d.stars),
      constellationLines: b('constellationLines', d.constellationLines),
      constellationNames: b('constellationNames', d.constellationNames),
      constellationBoundaries:
          b('constellationBoundaries', d.constellationBoundaries),
      planets: b('planets', d.planets),
      sunMoon: b('sunMoon', d.sunMoon),
      satellites: b('satellites', d.satellites),
      labels: b('labels', d.labels),
      grid: b('grid', d.grid),
      belowHorizon: b('belowHorizon', d.belowHorizon),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SkyLayerToggles &&
      jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// All persisted Star Finder preferences.
class StarFinderPrefs {
  final SkyDetailLevel detail;

  /// Custom faint-star limit from the filter sheet slider; null = follow the
  /// detail level.
  final double? customMagnitudeLimit;
  final SkyLayerToggles layers;

  /// Camera background preference. Null = default (on).
  final bool? cameraOn;
  final bool nightMode;

  const StarFinderPrefs({
    this.detail = SkyDetailLevel.simple,
    this.customMagnitudeLimit,
    this.layers = const SkyLayerToggles(),
    this.cameraOn,
    this.nightMode = false,
  });

  static const double minMagnitudeLimit = 1.0;
  static const double maxMagnitudeLimit = 6.5;

  /// Effective faintest magnitude for non-curated levels.
  double get effectiveMagnitudeLimit =>
      customMagnitudeLimit ?? detail.magnitudeLimit;

  StarFinderPrefs copyWith({
    SkyDetailLevel? detail,
    double? customMagnitudeLimit,
    bool clearCustomMagnitude = false,
    SkyLayerToggles? layers,
    bool? cameraOn,
    bool? nightMode,
  }) =>
      StarFinderPrefs(
        detail: detail ?? this.detail,
        customMagnitudeLimit: clearCustomMagnitude
            ? null
            : (customMagnitudeLimit ?? this.customMagnitudeLimit),
        layers: layers ?? this.layers,
        cameraOn: cameraOn ?? this.cameraOn,
        nightMode: nightMode ?? this.nightMode,
      );

  Map<String, dynamic> toJson() => {
        'detail': detail.name,
        'customMagnitudeLimit': customMagnitudeLimit,
        'layers': layers.toJson(),
        'cameraOn': cameraOn,
        'nightMode': nightMode,
      };

  factory StarFinderPrefs.fromJson(Map<String, dynamic> j) {
    final detail = SkyDetailLevel.values.firstWhere(
      (d) => d.name == j['detail'],
      orElse: () => SkyDetailLevel.simple,
    );
    final custom = j['customMagnitudeLimit'];
    return StarFinderPrefs(
      detail: detail,
      customMagnitudeLimit: custom is num
          ? custom.toDouble().clamp(minMagnitudeLimit, maxMagnitudeLimit)
          : null,
      layers: j['layers'] is Map
          ? SkyLayerToggles.fromJson(Map<String, dynamic>.from(j['layers'] as Map))
          : const SkyLayerToggles(),
      cameraOn: j['cameraOn'] is bool ? j['cameraOn'] as bool : null,
      nightMode: j['nightMode'] is bool ? j['nightMode'] as bool : false,
    );
  }

  String encode() => jsonEncode(toJson());

  static StarFinderPrefs decode(String? s) {
    if (s == null || s.isEmpty) return const StarFinderPrefs();
    try {
      return StarFinderPrefs.fromJson(jsonDecode(s) as Map<String, dynamic>);
    } catch (_) {
      return const StarFinderPrefs();
    }
  }
}

/// Loads and saves [StarFinderPrefs].
///
/// Stored as a small JSON file in the app documents directory rather than a
/// Hive box: Hive throws an unhandled async error (from an internal
/// completer) when it is used before initialization, which widget tests that
/// pump the Star Finder directly would hit.
class StarFinderPrefsStore {
  StarFinderPrefsStore._();

  static const String fileName = 'star_finder_prefs_v1.json';

  /// Test override for the directory that holds the prefs file.
  @visibleForTesting
  static String? debugDirectoryPath;

  /// In-memory copy so repeated saves/loads in a session are consistent even
  /// if the file cannot be written.
  static StarFinderPrefs? _memory;

  /// Test override that records saves instead of writing a file.
  @visibleForTesting
  static void Function(StarFinderPrefs prefs)? debugOnSave;

  static Future<File?> _file() async {
    try {
      final dir = debugDirectoryPath ??
          (await path_provider.getApplicationDocumentsDirectory()).path;
      return File('$dir/$fileName');
    } catch (_) {
      return null;
    }
  }

  static Future<StarFinderPrefs> load() async {
    if (_memory != null) return _memory!;
    try {
      final f = await _file();
      if (f != null && await f.exists()) {
        _memory = StarFinderPrefs.decode(await f.readAsString());
        return _memory!;
      }
    } catch (_) {}
    return const StarFinderPrefs();
  }

  static Future<void> save(StarFinderPrefs prefs) async {
    _memory = prefs;
    debugOnSave?.call(prefs);
    try {
      final f = await _file();
      if (f != null) {
        // Atomic write: a crash mid-write leaves the previous file intact.
        final tmp = File('${f.path}.tmp');
        await tmp.writeAsString(prefs.encode(), flush: true);
        await tmp.rename(f.path);
      }
    } catch (_) {}
  }

  /// Clears the in-memory cache so the next [load] reads from disk (e.g.
  /// after restoring a backup).
  static void clearMemoryCache() {
    _memory = null;
  }

  @visibleForTesting
  static void debugReset() {
    _memory = null;
    debugOnSave = null;
  }
}
