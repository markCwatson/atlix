/// Per-jurisdiction hunting setback rules, decoupled from the tile geometry.
///
/// The setback PMTiles packs (built monthly from Overture Maps buildings) carry
/// only geometry: vector layer [kSetbackSourceLayer] holds non-overlapping
/// concentric rings around every building, each tagged with an integer
/// `band_m` from [kSetbackBandsM]. A ring tagged `band_m = B` covers the
/// distance range (previous band, B] metres from the nearest building, e.g.
/// the `183` ring covers 150 to 183 m.
///
/// Which rings matter, and what they mean, depends on local law. That lives
/// here, keyed by the setback region id (`ca-ns`, `us-me`, ...), so a law
/// change only needs an app update, never a tile rebuild.
///
/// Only entries with [SetbackRule.verified] = true have been checked against
/// the regulation text. Every other entry is a guide (or a conservative
/// fallback) and the UI always tells the hunter to check local regulations.
library;

/// Vector layer name inside every setback pack (`tippecanoe -l`).
const String kSetbackSourceLayer = 'setback_zone';

/// Fixed distance bands (metres) baked into the setback packs.
const List<int> kSetbackBandsM = [50, 75, 100, 150, 183, 300, 402, 500];

const double _mPerYd = 0.9144;
const double _mPerFt = 0.3048;

/// Whether a zone is an outright ban or applies only without the owner's /
/// occupant's permission.
enum SetbackRestriction { prohibited, withoutPermission }

/// Distance unit used by the regulation, for display.
enum SetbackUnit { metres, yards, feet }

/// One restricted zone, measured outward from a dwelling / building.
class SetbackZone {
  /// Weapons the zone applies to, for display (e.g. "All weapons").
  final String weapons;

  /// Distance as written in the regulation, in [unit].
  final double distance;
  final SetbackUnit unit;
  final SetbackRestriction restriction;

  /// Fill / line colour (ARGB).
  final int color;

  const SetbackZone({
    required this.weapons,
    required this.distance,
    required this.unit,
    this.restriction = SetbackRestriction.prohibited,
    required this.color,
  });

  /// Regulation distance in metres.
  double get metres => switch (unit) {
    SetbackUnit.metres => distance,
    SetbackUnit.yards => distance * _mPerYd,
    SetbackUnit.feet => distance * _mPerFt,
  };

  /// Outermost tile band rendered for this zone: the smallest band that is
  /// at least [metres] (rounded up, so the drawn zone is never smaller than
  /// the legal one; 200 yd = 182.88 m draws to the 183 band).
  int get bandM => snapToBand(metres);

  String get distanceLabel {
    final d = distance == distance.roundToDouble()
        ? distance.toStringAsFixed(0)
        : distance.toStringAsFixed(1);
    return switch (unit) {
      SetbackUnit.metres => '$d m',
      SetbackUnit.yards => '$d yd (${metres.round()} m)',
      SetbackUnit.feet => '$d ft (${metres.round()} m)',
    };
  }
}

/// Setback rules for one province / state.
class SetbackRule {
  /// Setback region id, e.g. `ca-ns`, `us-me`.
  final String regionId;
  final String name;

  /// Zones ordered from the building outward (increasing distance).
  final List<SetbackZone> zones;

  /// Statute / regulation reference, or a note on where to look.
  final String citation;

  /// True only when checked against the regulation text.
  final bool verified;

  /// True when this is the generic conservative fallback rather than a
  /// jurisdiction-specific rule.
  final bool isFallback;

  const SetbackRule({
    required this.regionId,
    required this.name,
    required this.zones,
    required this.citation,
    this.verified = false,
    this.isFallback = false,
  });

  /// Legend rows: (colour, label) per zone, inner ring first.
  List<({int color, String label})> legendRows() {
    final rows = <({int color, String label})>[];
    String? prev;
    for (final z in zones) {
      final range = prev == null
          ? '< ${z.distanceLabel}'
          : '$prev – ${z.distanceLabel}';
      final perm = z.restriction == SetbackRestriction.withoutPermission
          ? ' · without permission'
          : '';
      rows.add((color: z.color, label: '${z.weapons} ($range)$perm'));
      prev = z.distanceLabel;
    }
    return rows;
  }

  /// Band range per zone as (exclusive lower band, inclusive upper band).
  /// The lower bound of the first zone is 0.
  List<({int lo, int hi, SetbackZone zone})> bandRanges() {
    final out = <({int lo, int hi, SetbackZone zone})>[];
    var lo = 0;
    for (final z in zones) {
      final hi = z.bandM;
      if (hi <= lo) continue; // collapsed onto the previous band
      out.add((lo: lo, hi: hi, zone: z));
      lo = hi;
    }
    return out;
  }
}

/// Smallest band at least [metres] (within 0.5 m, so 182.88 m maps to 183);
/// the largest band when beyond every band.
int snapToBand(double metres, [List<int> bands = kSetbackBandsM]) {
  final sorted = [...bands]..sort();
  for (final b in sorted) {
    if (b + 0.5 >= metres) return b;
  }
  return sorted.last;
}

/// Mapbox filter selecting rings with lo < band_m <= hi.
List<Object> setbackBandFilter(int lo, int hi) => <Object>[
  'all',
  [
    '>',
    [
      'to-number',
      ['get', 'band_m'],
    ],
    lo,
  ],
  [
    '<=',
    [
      'to-number',
      ['get', 'band_m'],
    ],
    hi,
  ],
];

/// Canadian province / territory codes returned by RegionLookup.
const Set<String> kCanadianCodes = {
  'AB',
  'BC',
  'MB',
  'NB',
  'NL',
  'NS',
  'NT',
  'NU',
  'ON',
  'PE',
  'QC',
  'SK',
  'YT',
};

/// Setback region id for a RegionLookup code: `NS` to `ca-ns`, `ME` to
/// `us-me`. Null for null / empty input.
String? setbackRegionIdForCode(String? code) {
  if (code == null || code.isEmpty) return null;
  final c = code.toUpperCase();
  return '${kCanadianCodes.contains(c) ? 'ca' : 'us'}-${c.toLowerCase()}';
}

// ── Colours ──────────────────────────────────────────────────────────
const int kSetbackRed = 0xFFC62828;
const int kSetbackAmber = 0xFFFFA000;

/// Rules lookup.
class SetbackRules {
  SetbackRules._();

  /// Rule for [regionId] (`ca-ns`, `us-pa`, ...). Unknown or unlisted
  /// regions get [fallback] so something sensible is always drawn.
  static SetbackRule forRegion(String? regionId) {
    if (regionId == null || regionId.isEmpty) {
      return fallback(null, 'This area');
    }
    final id = regionId.toLowerCase();
    return _rules[id] ?? fallback(id, _names[id] ?? id.toUpperCase());
  }

  /// Display name for [regionId], or null when unknown.
  static String? nameFor(String regionId) => _names[regionId.toLowerCase()];

  /// Every region with a jurisdiction-specific (non-fallback) entry.
  static Iterable<String> get specificRegionIds => _rules.keys;

  /// All US state and Canadian province / territory region ids.
  static Iterable<String> get allRegionIds => _names.keys;

  /// Conservative fallback for regions whose rules are not encoded yet or
  /// vary by county / municipality: draws the strict Nova Scotia pattern
  /// (all weapons within 200 yd, rifle / slug within 440 yd), always flagged
  /// as a guide.
  static SetbackRule fallback(String? regionId, String name) => SetbackRule(
    regionId: regionId ?? '',
    name: name,
    isFallback: true,
    citation:
        'Rules vary by province/state and local bylaw. Conservative guide '
        'only: check local regulations.',
    zones: const [
      SetbackZone(
        weapons: 'Caution: all weapons',
        distance: 200,
        unit: SetbackUnit.yards,
        color: kSetbackRed,
      ),
      SetbackZone(
        weapons: 'Caution: rifle / slug',
        distance: 440,
        unit: SetbackUnit.yards,
        color: kSetbackAmber,
      ),
    ],
  );

  static SetbackRule _single(
    String id,
    String citation,
    double distance,
    SetbackUnit unit, {
    String weapons = 'Firearms',
    SetbackRestriction restriction = SetbackRestriction.withoutPermission,
  }) => SetbackRule(
    regionId: id,
    name: _names[id]!,
    citation: citation,
    zones: [
      SetbackZone(
        weapons: weapons,
        distance: distance,
        unit: unit,
        restriction: restriction,
        color: kSetbackRed,
      ),
    ],
  );

  /// Jurisdiction-specific rules. Only `ca-ns` is verified; the others are
  /// commonly cited statutory distances pending verification (flagged in the
  /// legend). Everything else uses [fallback].
  static final Map<String, SetbackRule> _rules = {
    'ca-ns': const SetbackRule(
      regionId: 'ca-ns',
      name: 'Nova Scotia',
      verified: true,
      citation: 'N.S. Reg. 144/1989 (Wildlife General Regulations), s. 11',
      zones: [
        SetbackZone(
          weapons: 'All weapons',
          distance: 200,
          unit: SetbackUnit.yards,
          color: kSetbackRed,
        ),
        SetbackZone(
          weapons: 'Rifle / slug',
          distance: 440,
          unit: SetbackUnit.yards,
          color: kSetbackAmber,
        ),
      ],
    ),
    'ca-sk': _single(
      'ca-sk',
      'Saskatchewan Wildlife Regulations: occupied building (unverified)',
      500,
      SetbackUnit.metres,
    ),
    'us-me': _single(
      'us-me',
      '12 M.R.S. §11209: dwelling (unverified)',
      100,
      SetbackUnit.yards,
    ),
    'us-nh': _single(
      'us-nh',
      'RSA 207:3-a: occupied building (unverified)',
      300,
      SetbackUnit.feet,
    ),
    'us-vt': _single(
      'us-vt',
      '10 V.S.A. §4705: dwelling (unverified)',
      500,
      SetbackUnit.feet,
    ),
    'us-ma': _single(
      'us-ma',
      'M.G.L. c.131 §58: dwelling (unverified)',
      500,
      SetbackUnit.feet,
    ),
    'us-ct': _single(
      'us-ct',
      'Connecticut hunting regulations: occupied building (unverified)',
      500,
      SetbackUnit.feet,
    ),
    'us-ny': _single(
      'us-ny',
      'NY ECL §11-0931: dwelling, firearms (unverified)',
      500,
      SetbackUnit.feet,
    ),
    'us-nj': _single(
      'us-nj',
      'New Jersey: occupied building, firearms (unverified)',
      450,
      SetbackUnit.feet,
    ),
    'us-pa': _single(
      'us-pa',
      '34 Pa.C.S. §2505: occupied structure safety zone (unverified)',
      150,
      SetbackUnit.yards,
    ),
    'us-mi': _single(
      'us-mi',
      'MCL 324.43510: occupied building, firearms (unverified)',
      450,
      SetbackUnit.feet,
    ),
    'us-wi': _single(
      'us-wi',
      'Wisconsin: 100 yd building rule (unverified)',
      100,
      SetbackUnit.yards,
    ),
  };

  /// Display names for every region id.
  static const Map<String, String> _names = {
    'ca-ab': 'Alberta',
    'ca-bc': 'British Columbia',
    'ca-mb': 'Manitoba',
    'ca-nb': 'New Brunswick',
    'ca-nl': 'Newfoundland and Labrador',
    'ca-ns': 'Nova Scotia',
    'ca-nt': 'Northwest Territories',
    'ca-nu': 'Nunavut',
    'ca-on': 'Ontario',
    'ca-pe': 'Prince Edward Island',
    'ca-qc': 'Quebec',
    'ca-sk': 'Saskatchewan',
    'ca-yt': 'Yukon',
    'us-al': 'Alabama',
    'us-ak': 'Alaska',
    'us-az': 'Arizona',
    'us-ar': 'Arkansas',
    'us-ca': 'California',
    'us-co': 'Colorado',
    'us-ct': 'Connecticut',
    'us-de': 'Delaware',
    'us-fl': 'Florida',
    'us-ga': 'Georgia',
    'us-hi': 'Hawaii',
    'us-id': 'Idaho',
    'us-il': 'Illinois',
    'us-in': 'Indiana',
    'us-ia': 'Iowa',
    'us-ks': 'Kansas',
    'us-ky': 'Kentucky',
    'us-la': 'Louisiana',
    'us-me': 'Maine',
    'us-md': 'Maryland',
    'us-ma': 'Massachusetts',
    'us-mi': 'Michigan',
    'us-mn': 'Minnesota',
    'us-ms': 'Mississippi',
    'us-mo': 'Missouri',
    'us-mt': 'Montana',
    'us-ne': 'Nebraska',
    'us-nv': 'Nevada',
    'us-nh': 'New Hampshire',
    'us-nj': 'New Jersey',
    'us-nm': 'New Mexico',
    'us-ny': 'New York',
    'us-nc': 'North Carolina',
    'us-nd': 'North Dakota',
    'us-oh': 'Ohio',
    'us-ok': 'Oklahoma',
    'us-or': 'Oregon',
    'us-pa': 'Pennsylvania',
    'us-ri': 'Rhode Island',
    'us-sc': 'South Carolina',
    'us-sd': 'South Dakota',
    'us-tn': 'Tennessee',
    'us-tx': 'Texas',
    'us-ut': 'Utah',
    'us-vt': 'Vermont',
    'us-va': 'Virginia',
    'us-wa': 'Washington',
    'us-wv': 'West Virginia',
    'us-wi': 'Wisconsin',
    'us-wy': 'Wyoming',
  };
}
