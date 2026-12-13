import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

/// One cartridge in the offline ballistics catalog.
///
/// Bullet diameter and default twist come from the SAAMI cartridge drawings
/// (test-barrel twist). They are starting points only; the twist of a given
/// rifle comes from its maker's spec sheet.
class CaliberSpec {
  final String id;
  final String name;
  final double bulletDiameterIn;
  final double defaultTwistIn;
  final String category;

  /// Lower-case alphanumeric aliases matched against free-text caliber input.
  final List<String> aliases;

  const CaliberSpec({
    required this.id,
    required this.name,
    required this.bulletDiameterIn,
    required this.defaultTwistIn,
    required this.category,
    required this.aliases,
  });

  /// Normalise free text: lower-case letters and digits only.
  static String normalize(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  static final List<MapEntry<String, CaliberSpec>> _aliasIndex = () {
    final entries = <MapEntry<String, CaliberSpec>>[];
    for (final c in kCaliberTable) {
      for (final a in {...c.aliases, normalize(c.name), c.id}) {
        entries.add(MapEntry(a, c));
      }
    }
    // Longest alias first so "22250" wins over "22lr", "300wsm" over "300".
    entries.sort((a, b) => b.key.length.compareTo(a.key.length));
    return entries;
  }();

  /// Resolve a free-text caliber (e.g. ".308 Win", "6.5 CM") to a spec.
  static CaliberSpec? lookup(String caliber) {
    final n = normalize(caliber);
    if (n.isEmpty) return null;
    for (final c in kCaliberTable) {
      if (c.id == n || normalize(c.name) == n) return c;
    }
    for (final e in _aliasIndex) {
      if (n.startsWith(e.key)) return e.value;
    }
    for (final e in _aliasIndex) {
      if (e.key.length >= 4 && n.contains(e.key)) return e.value;
    }
    return null;
  }

  static CaliberSpec? byId(String id) {
    for (final c in kCaliberTable) {
      if (c.id == id) return c;
    }
    return null;
  }

  factory CaliberSpec.fromJson(Map<String, dynamic> j) => CaliberSpec(
    id: j['id'] as String,
    name: j['name'] as String,
    bulletDiameterIn: (j['bulletDiameterIn'] as num).toDouble(),
    defaultTwistIn: (j['defaultTwistIn'] as num).toDouble(),
    category: j['category'] as String,
    aliases: (j['aliases'] as List).cast<String>(),
  );
}

/// Built-in caliber table (kept in sync with assets/ballistics/catalog.json;
/// a unit test enforces this) so diameter/twist lookups stay synchronous.
const List<CaliberSpec> kCaliberTable = [
  CaliberSpec(
    id: '22lr',
    name: '.22 LR',
    bulletDiameterIn: 0.223,
    defaultTwistIn: 16.0,
    category: 'Rimfire',
    aliases: ['22lr', '22longrifle'],
  ),
  CaliberSpec(
    id: '17hmr',
    name: '.17 HMR',
    bulletDiameterIn: 0.172,
    defaultTwistIn: 9.0,
    category: 'Rimfire',
    aliases: ['17hmr'],
  ),
  CaliberSpec(
    id: '223rem',
    name: '.223 Rem',
    bulletDiameterIn: 0.224,
    defaultTwistIn: 12.0,
    category: 'Centerfire Rifle',
    aliases: ['223rem', '223remington', '556nato', '556x45', '223'],
  ),
  CaliberSpec(
    id: '22250',
    name: '.22-250 Rem',
    bulletDiameterIn: 0.224,
    defaultTwistIn: 14.0,
    category: 'Centerfire Rifle',
    aliases: ['22250'],
  ),
  CaliberSpec(
    id: '243win',
    name: '.243 Win',
    bulletDiameterIn: 0.243,
    defaultTwistIn: 10.0,
    category: 'Centerfire Rifle',
    aliases: ['243win', '243winchester', '243'],
  ),
  CaliberSpec(
    id: '6cm',
    name: '6mm Creedmoor',
    bulletDiameterIn: 0.243,
    defaultTwistIn: 7.5,
    category: 'Centerfire Rifle',
    aliases: ['6mmcreedmoor', '6mmcm', '6creedmoor'],
  ),
  CaliberSpec(
    id: '65cm',
    name: '6.5 Creedmoor',
    bulletDiameterIn: 0.264,
    defaultTwistIn: 8.0,
    category: 'Centerfire Rifle',
    aliases: ['65creedmoor', '65cm', '65mmcreedmoor'],
  ),
  CaliberSpec(
    id: '65prc',
    name: '6.5 PRC',
    bulletDiameterIn: 0.264,
    defaultTwistIn: 8.0,
    category: 'Centerfire Rifle',
    aliases: ['65prc'],
  ),
  CaliberSpec(
    id: '2506',
    name: '.25-06 Rem',
    bulletDiameterIn: 0.257,
    defaultTwistIn: 10.0,
    category: 'Centerfire Rifle',
    aliases: ['2506'],
  ),
  CaliberSpec(
    id: '270win',
    name: '.270 Win',
    bulletDiameterIn: 0.277,
    defaultTwistIn: 10.0,
    category: 'Centerfire Rifle',
    aliases: ['270win', '270winchester'],
  ),
  CaliberSpec(
    id: '270wsm',
    name: '.270 WSM',
    bulletDiameterIn: 0.277,
    defaultTwistIn: 10.0,
    category: 'Centerfire Rifle',
    aliases: ['270wsm', '270winshortmagnum', '270winchestershortmagnum'],
  ),
  CaliberSpec(
    id: '708',
    name: '7mm-08 Rem',
    bulletDiameterIn: 0.284,
    defaultTwistIn: 9.5,
    category: 'Centerfire Rifle',
    aliases: ['7mm08', '708'],
  ),
  CaliberSpec(
    id: '280rem',
    name: '.280 Rem',
    bulletDiameterIn: 0.284,
    defaultTwistIn: 10.0,
    category: 'Centerfire Rifle',
    aliases: ['280rem', '280remington'],
  ),
  CaliberSpec(
    id: '7rm',
    name: '7mm Rem Mag',
    bulletDiameterIn: 0.284,
    defaultTwistIn: 9.5,
    category: 'Centerfire Rifle',
    aliases: [
      '7mmremmag',
      '7mmremingtonmag',
      '7mmremmagnum',
      '7mmremingtonmagnum',
      '7mmrm',
    ],
  ),
  CaliberSpec(
    id: '7prc',
    name: '7mm PRC',
    bulletDiameterIn: 0.284,
    defaultTwistIn: 8.0,
    category: 'Centerfire Rifle',
    aliases: ['7mmprc', '7prc'],
  ),
  CaliberSpec(
    id: '3030',
    name: '.30-30 Win',
    bulletDiameterIn: 0.308,
    defaultTwistIn: 12.0,
    category: 'Straight-Wall / Brush',
    aliases: ['3030'],
  ),
  CaliberSpec(
    id: '308win',
    name: '.308 Win',
    bulletDiameterIn: 0.308,
    defaultTwistIn: 12.0,
    category: 'Centerfire Rifle',
    aliases: ['308win', '308winchester', '762x51', '308'],
  ),
  CaliberSpec(
    id: '3006',
    name: '.30-06 Springfield',
    bulletDiameterIn: 0.308,
    defaultTwistIn: 10.0,
    category: 'Centerfire Rifle',
    aliases: ['3006'],
  ),
  CaliberSpec(
    id: '300wm',
    name: '.300 Win Mag',
    bulletDiameterIn: 0.308,
    defaultTwistIn: 10.0,
    category: 'Centerfire Rifle',
    aliases: ['300winmag', '300winmagnum', '300winchestermagnum', '300wm'],
  ),
  CaliberSpec(
    id: '300prc',
    name: '.300 PRC',
    bulletDiameterIn: 0.308,
    defaultTwistIn: 8.5,
    category: 'Centerfire Rifle',
    aliases: ['300prc'],
  ),
  CaliberSpec(
    id: '300wsm',
    name: '.300 WSM',
    bulletDiameterIn: 0.308,
    defaultTwistIn: 10.0,
    category: 'Centerfire Rifle',
    aliases: ['300wsm', '300winshortmagnum', '300winchestershortmagnum'],
  ),
  CaliberSpec(
    id: '300blk',
    name: '.300 Blackout',
    bulletDiameterIn: 0.308,
    defaultTwistIn: 8.0,
    category: 'Centerfire Rifle',
    aliases: ['300blackout', '300blk', '300aac', '300aacblackout'],
  ),
  CaliberSpec(
    id: '338wm',
    name: '.338 Win Mag',
    bulletDiameterIn: 0.338,
    defaultTwistIn: 10.0,
    category: 'Centerfire Rifle',
    aliases: ['338winmag', '338winmagnum', '338winchestermagnum', '338wm'],
  ),
  CaliberSpec(
    id: '350legend',
    name: '.350 Legend',
    bulletDiameterIn: 0.357,
    defaultTwistIn: 16.0,
    category: 'Straight-Wall / Brush',
    aliases: ['350legend'],
  ),
  CaliberSpec(
    id: '450bm',
    name: '.450 Bushmaster',
    bulletDiameterIn: 0.452,
    defaultTwistIn: 24.0,
    category: 'Straight-Wall / Brush',
    aliases: ['450bushmaster', '450bm'],
  ),
  CaliberSpec(
    id: '4570',
    name: '.45-70 Govt',
    bulletDiameterIn: 0.458,
    defaultTwistIn: 20.0,
    category: 'Straight-Wall / Brush',
    aliases: ['4570'],
  ),
];

/// A factory rifle configuration from the maker's spec sheet.
class RiflePreset {
  final String id;
  final String make;
  final String model;
  final String caliberId;
  final double barrelLengthIn;
  final double twistRateIn;
  final double defaultSightHeightIn;
  final String sourceUrl;
  final String sourceNote;

  const RiflePreset({
    required this.id,
    required this.make,
    required this.model,
    required this.caliberId,
    required this.barrelLengthIn,
    required this.twistRateIn,
    required this.defaultSightHeightIn,
    required this.sourceUrl,
    required this.sourceNote,
  });

  CaliberSpec? get caliber => CaliberSpec.byId(caliberId);
  String get displayName => '$make $model';

  factory RiflePreset.fromJson(Map<String, dynamic> j) => RiflePreset(
    id: j['id'] as String,
    make: j['make'] as String,
    model: j['model'] as String,
    caliberId: j['caliberId'] as String,
    barrelLengthIn: (j['barrelLengthIn'] as num).toDouble(),
    twistRateIn: (j['twistRateIn'] as num).toDouble(),
    defaultSightHeightIn: (j['defaultSightHeightIn'] as num).toDouble(),
    sourceUrl: j['sourceUrl'] as String,
    sourceNote: j['sourceNote'] as String,
  );
}

/// A factory load as published by the manufacturer.
class AmmoPreset {
  final String id;
  final String caliberId;
  final String brand;
  final String line;
  final String bulletName;
  final double bulletWeightGr;
  final double muzzleVelocityFps;
  final double? testBarrelIn;
  final double bcG1;

  /// Only set when the manufacturer publishes a G7 BC. Never derived.
  final double? bcG7;
  final String source;
  final String sourceUrl;

  const AmmoPreset({
    required this.id,
    required this.caliberId,
    required this.brand,
    required this.line,
    required this.bulletName,
    required this.bulletWeightGr,
    required this.muzzleVelocityFps,
    required this.testBarrelIn,
    required this.bcG1,
    required this.bcG7,
    required this.source,
    required this.sourceUrl,
  });

  CaliberSpec? get caliber => CaliberSpec.byId(caliberId);

  String get displayName =>
      '$brand ${caliber?.name ?? caliberId} ${_fmt(bulletWeightGr)} gr $line';

  static String _fmt(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  factory AmmoPreset.fromJson(Map<String, dynamic> j) => AmmoPreset(
    id: j['id'] as String,
    caliberId: j['caliberId'] as String,
    brand: j['brand'] as String,
    line: j['line'] as String,
    bulletName: j['bulletName'] as String,
    bulletWeightGr: (j['bulletWeightGr'] as num).toDouble(),
    muzzleVelocityFps: (j['muzzleVelocityFps'] as num).toDouble(),
    testBarrelIn: (j['testBarrelIn'] as num?)?.toDouble(),
    bcG1: (j['bcG1'] as num).toDouble(),
    bcG7: (j['bcG7'] as num?)?.toDouble(),
    source: j['source'] as String,
    sourceUrl: j['sourceUrl'] as String,
  );
}

/// Offline rifle / factory-ammo preset catalog (assets/ballistics/catalog.json).
///
/// Presets only prefill the profile editor; every value stays editable.
class BallisticsCatalog {
  static const assetPath = 'assets/ballistics/catalog.json';

  final List<CaliberSpec> calibers;
  final List<RiflePreset> rifles;
  final List<AmmoPreset> loads;

  const BallisticsCatalog({
    required this.calibers,
    required this.rifles,
    required this.loads,
  });

  factory BallisticsCatalog.fromJson(Map<String, dynamic> j) =>
      BallisticsCatalog(
        calibers: (j['calibers'] as List)
            .map((e) => CaliberSpec.fromJson(e as Map<String, dynamic>))
            .toList(),
        rifles: (j['rifles'] as List)
            .map((e) => RiflePreset.fromJson(e as Map<String, dynamic>))
            .toList(),
        loads: (j['loads'] as List)
            .map((e) => AmmoPreset.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  factory BallisticsCatalog.parse(String json) =>
      BallisticsCatalog.fromJson(jsonDecode(json) as Map<String, dynamic>);

  static BallisticsCatalog? _cached;

  /// Test hook / cache.
  static set cached(BallisticsCatalog? c) => _cached = c;

  static Future<BallisticsCatalog> load() async {
    return _cached ??= BallisticsCatalog.parse(
      await rootBundle.loadString(assetPath),
    );
  }

  static bool _matches(String haystack, String query) {
    final terms = query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty);
    final h = haystack.toLowerCase();
    final hn = CaliberSpec.normalize(haystack);
    return terms.every((t) {
      final tn = CaliberSpec.normalize(t);
      return h.contains(t) || (tn.isNotEmpty && hn.contains(tn));
    });
  }

  /// Rifles, optionally restricted to [caliberId], matching [query]
  /// against make, model and caliber name.
  List<RiflePreset> searchRifles({String query = '', String? caliberId}) {
    return rifles.where((r) {
      if (caliberId != null && r.caliberId != caliberId) return false;
      if (query.trim().isEmpty) return true;
      return _matches('${r.make} ${r.model} ${r.caliber?.name ?? ''}', query);
    }).toList();
  }

  /// Factory loads, optionally restricted to [caliberId], matching [query]
  /// against brand, line, bullet, weight and caliber name.
  List<AmmoPreset> searchLoads({String query = '', String? caliberId}) {
    return loads.where((l) {
      if (caliberId != null && l.caliberId != caliberId) return false;
      if (query.trim().isEmpty) return true;
      return _matches(
        '${l.brand} ${l.line} ${l.bulletName} ${AmmoPreset._fmt(l.bulletWeightGr)} gr ${l.caliber?.name ?? ''}',
        query,
      );
    }).toList();
  }
}
