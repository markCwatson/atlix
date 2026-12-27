import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

/// Standard IAU constellation names keyed by the d3-celestial abbreviation.
/// The bundled d3-celestial data stores English translations ("Bull", "Ram",
/// "Charioteer", "Big Dipper"...), so names are normalised to the IAU Latin
/// names here when the catalog is parsed.
const Map<String, String> iauConstellationNames = {
  'And': 'Andromeda',
  'Ant': 'Antlia',
  'Aps': 'Apus',
  'Aqr': 'Aquarius',
  'Aql': 'Aquila',
  'Ara': 'Ara',
  'Ari': 'Aries',
  'Aur': 'Auriga',
  'Boo': 'Boötes',
  'Cae': 'Caelum',
  'Cam': 'Camelopardalis',
  'Cnc': 'Cancer',
  'CVn': 'Canes Venatici',
  'CMa': 'Canis Major',
  'CMi': 'Canis Minor',
  'Cap': 'Capricornus',
  'Car': 'Carina',
  'Cas': 'Cassiopeia',
  'Cen': 'Centaurus',
  'Cep': 'Cepheus',
  'Cet': 'Cetus',
  'Cha': 'Chamaeleon',
  'Cir': 'Circinus',
  'Col': 'Columba',
  'Com': 'Coma Berenices',
  'CrA': 'Corona Australis',
  'CrB': 'Corona Borealis',
  'Crv': 'Corvus',
  'Crt': 'Crater',
  'Cru': 'Crux',
  'Cyg': 'Cygnus',
  'Del': 'Delphinus',
  'Dor': 'Dorado',
  'Dra': 'Draco',
  'Equ': 'Equuleus',
  'Eri': 'Eridanus',
  'For': 'Fornax',
  'Gem': 'Gemini',
  'Gru': 'Grus',
  'Her': 'Hercules',
  'Hor': 'Horologium',
  'Hya': 'Hydra',
  'Hyi': 'Hydrus',
  'Ind': 'Indus',
  'Lac': 'Lacerta',
  'Leo': 'Leo',
  'LMi': 'Leo Minor',
  'Lep': 'Lepus',
  'Lib': 'Libra',
  'Lup': 'Lupus',
  'Lyn': 'Lynx',
  'Lyr': 'Lyra',
  'Men': 'Mensa',
  'Mic': 'Microscopium',
  'Mon': 'Monoceros',
  'Mus': 'Musca',
  'Nor': 'Norma',
  'Oct': 'Octans',
  'Oph': 'Ophiuchus',
  'Ori': 'Orion',
  'Pav': 'Pavo',
  'Peg': 'Pegasus',
  'Per': 'Perseus',
  'Phe': 'Phoenix',
  'Pic': 'Pictor',
  'Psc': 'Pisces',
  'PsA': 'Piscis Austrinus',
  'Pup': 'Puppis',
  'Pyx': 'Pyxis',
  'Ret': 'Reticulum',
  'Sge': 'Sagitta',
  'Sgr': 'Sagittarius',
  'Sco': 'Scorpius',
  'Scl': 'Sculptor',
  'Sct': 'Scutum',
  'Ser': 'Serpens',
  'Sex': 'Sextans',
  'Tau': 'Taurus',
  'Tel': 'Telescopium',
  'Tri': 'Triangulum',
  'TrA': 'Triangulum Australe',
  'Tuc': 'Tucana',
  'UMa': 'Ursa Major',
  'UMi': 'Ursa Minor',
  'Vel': 'Vela',
  'Vir': 'Virgo',
  'Vol': 'Volans',
  'Vul': 'Vulpecula',
};

/// One bright star from the Yale Bright Star Catalogue (BSC5, Public Domain).
class CatalogStar {
  final int hr;
  final double raDeg;
  final double decDeg;
  final double mag;
  final double? bv;
  final double pmRa;
  final double pmDec;
  final String name;
  final String designation;

  const CatalogStar({
    required this.hr,
    required this.raDeg,
    required this.decDeg,
    required this.mag,
    this.bv,
    required this.pmRa,
    required this.pmDec,
    required this.name,
    required this.designation,
  });

  String get displayName => name.isNotEmpty
      ? name
      : (designation.isNotEmpty ? designation : 'HR $hr');
}

/// One constellation figure from d3-celestial (BSD-3-Clause).
class ConstellationFigure {
  final String id;
  final String name;
  final double centerRaDeg;
  final double centerDecDeg;

  /// List of polylines, each polyline is a list of (raDeg, decDeg) points in J2000.
  final List<List<({double raDeg, double decDeg})>> lines;

  const ConstellationFigure({
    required this.id,
    required this.name,
    required this.centerRaDeg,
    required this.centerDecDeg,
    required this.lines,
  });
}

class SkyCatalog {
  final List<CatalogStar> stars;
  final List<ConstellationFigure> constellations;

  const SkyCatalog({required this.stars, required this.constellations});
}

/// Loads and caches the bundled compressed Yale BSC5 + d3-celestial catalog.
class StarCatalogService {
  StarCatalogService._();

  static const String assetPath = 'assets/sky/sky_catalog.json.gz';
  static SkyCatalog? _cached;

  static Future<SkyCatalog> load({AssetBundle? bundle}) async {
    if (_cached != null) return _cached!;
    final b = bundle ?? rootBundle;
    final data = await b.load(assetPath);
    final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    final decompressed = gzip.decode(bytes);
    final jsonMap = jsonDecode(utf8.decode(decompressed)) as Map<String, dynamic>;
    _cached = parseJson(jsonMap);
    return _cached!;
  }

  static SkyCatalog parseJson(Map<String, dynamic> jsonMap) {
    final rawStars = (jsonMap['stars'] as List).cast<List>();
    final stars = <CatalogStar>[];
    for (final row in rawStars) {
      stars.add(CatalogStar(
        hr: (row[0] as num).toInt(),
        raDeg: (row[1] as num).toDouble(),
        decDeg: (row[2] as num).toDouble(),
        mag: (row[3] as num).toDouble(),
        bv: row[4] == null ? null : (row[4] as num).toDouble(),
        pmRa: (row[5] as num).toDouble(),
        pmDec: (row[6] as num).toDouble(),
        name: row[7] as String,
        designation: row[8] as String,
      ));
    }

    final rawConsts = (jsonMap['constellations'] as List).cast<Map<String, dynamic>>();
    final constellations = <ConstellationFigure>[];
    for (final c in rawConsts) {
      final rawLines = (c['lines'] as List).cast<List>();
      final polylines = <List<({double raDeg, double decDeg})>>[];
      for (final pl in rawLines) {
        final pts = <({double raDeg, double decDeg})>[];
        for (final pt in pl.cast<List>()) {
          pts.add((
            raDeg: (pt[0] as num).toDouble(),
            decDeg: (pt[1] as num).toDouble(),
          ));
        }
        if (pts.length >= 2) polylines.add(pts);
      }
      constellations.add(ConstellationFigure(
        id: c['id'] as String,
        name: iauConstellationNames[c['id'] as String] ?? (c['name'] as String),
        centerRaDeg: (c['ra'] as num).toDouble(),
        centerDecDeg: (c['dec'] as num).toDouble(),
        lines: polylines,
      ));
    }

    return SkyCatalog(stars: stars, constellations: constellations);
  }

  /// Clears in-memory cache (for tests).
  static void clearCache() => _cached = null;
}
