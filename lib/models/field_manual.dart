import '../services/region_lookup.dart';

/// Offline Woodsman / Survival Field Manual: data model, bioregion + season
/// detection, relevance ranking and search. Content lives in
/// lib/data/field_manual_guides.dart.

/// Eight North American survival bioregions.
enum Bioregion {
  borealAcadian(
    'boreal_acadian',
    'Boreal & Acadian Forest',
    'Boreal & Acadian',
  ),
  subarcticTundra(
    'subarctic_tundra',
    'Subarctic & Tundra',
    'Subarctic & Tundra',
  ),
  aridDesert('arid_desert', 'Arid & Desert Southwest', 'Arid & Desert'),
  pnwRainforest(
    'pnw_rainforest',
    'Pacific Northwest Rainforest',
    'PNW Rainforest',
  ),
  mountainAlpine(
    'mountain_alpine',
    'Rocky Mountain & Alpine',
    'Mountain & Alpine',
  ),
  easternDeciduous(
    'eastern_deciduous',
    'Eastern & Appalachian Woods',
    'Eastern Woods',
  ),
  plainsPrairie('plains_prairie', 'Great Plains & Prairie', 'Plains & Prairie'),
  southeastCoastal(
    'southeast_coastal',
    'Southeast, Coastal & Warm-Climate',
    'Southeast & Warm',
  );

  final String id;
  final String label;
  final String shortLabel;
  const Bioregion(this.id, this.label, this.shortLabel);
}

enum Season {
  spring('Spring'),
  summer('Summer'),
  fall('Fall'),
  winter('Winter');

  final String label;
  const Season(this.label);
}

/// The ten categories, in survival-priority order. The last one,
/// Sanitation Protocols, is a tongue-in-cheek chapter.
enum FieldCategory {
  priorities('Priorities & First Aid'),
  shelter('Shelter'),
  fire('Fire'),
  water('Water'),
  knots('Knots & Campcraft'),
  navigation('Navigation & Signaling'),
  hazards('Regional Hazards & Foraging'),
  fishing('Fishing, Cleaning & Cooking Fish'),
  game('Field Dressing & Butchering Game'),
  sanitation('Sanitation Protocols');

  final String label;
  const FieldCategory(this.label);
}

/// Every state / province code [RegionLookup] can return (plus DC) → bioregion.
const Map<String, Bioregion> kRegionBioregion = {
  // Boreal & Acadian
  'NS': Bioregion.borealAcadian, 'NB': Bioregion.borealAcadian,
  'PE': Bioregion.borealAcadian, 'NL': Bioregion.borealAcadian,
  'QC': Bioregion.borealAcadian, 'ON': Bioregion.borealAcadian,
  'MB': Bioregion.borealAcadian, 'SK': Bioregion.borealAcadian,
  'ME': Bioregion.borealAcadian, 'NH': Bioregion.borealAcadian,
  'VT': Bioregion.borealAcadian, 'MN': Bioregion.borealAcadian,
  'MI': Bioregion.borealAcadian, 'WI': Bioregion.borealAcadian,
  // Subarctic & Tundra
  'AK': Bioregion.subarcticTundra, 'YT': Bioregion.subarcticTundra,
  'NT': Bioregion.subarcticTundra, 'NU': Bioregion.subarcticTundra,
  // Arid & Desert
  'NV': Bioregion.aridDesert, 'AZ': Bioregion.aridDesert,
  'NM': Bioregion.aridDesert, 'UT': Bioregion.aridDesert,
  // PNW
  'BC': Bioregion.pnwRainforest, 'WA': Bioregion.pnwRainforest,
  'OR': Bioregion.pnwRainforest,
  // Mountain
  'AB': Bioregion.mountainAlpine, 'MT': Bioregion.mountainAlpine,
  'ID': Bioregion.mountainAlpine, 'WY': Bioregion.mountainAlpine,
  'CO': Bioregion.mountainAlpine,
  // Eastern
  'NY': Bioregion.easternDeciduous, 'PA': Bioregion.easternDeciduous,
  'MA': Bioregion.easternDeciduous, 'CT': Bioregion.easternDeciduous,
  'RI': Bioregion.easternDeciduous, 'NJ': Bioregion.easternDeciduous,
  'DE': Bioregion.easternDeciduous, 'MD': Bioregion.easternDeciduous,
  'DC': Bioregion.easternDeciduous, 'VA': Bioregion.easternDeciduous,
  'WV': Bioregion.easternDeciduous, 'OH': Bioregion.easternDeciduous,
  'IN': Bioregion.easternDeciduous, 'IL': Bioregion.easternDeciduous,
  'KY': Bioregion.easternDeciduous, 'TN': Bioregion.easternDeciduous,
  'NC': Bioregion.easternDeciduous, 'MO': Bioregion.easternDeciduous,
  'AR': Bioregion.easternDeciduous,
  // Plains
  'ND': Bioregion.plainsPrairie, 'SD': Bioregion.plainsPrairie,
  'NE': Bioregion.plainsPrairie, 'KS': Bioregion.plainsPrairie,
  'OK': Bioregion.plainsPrairie, 'IA': Bioregion.plainsPrairie,
  'TX': Bioregion.plainsPrairie,
  // Southeast & warm
  'FL': Bioregion.southeastCoastal, 'GA': Bioregion.southeastCoastal,
  'SC': Bioregion.southeastCoastal, 'AL': Bioregion.southeastCoastal,
  'MS': Bioregion.southeastCoastal, 'LA': Bioregion.southeastCoastal,
  'CA': Bioregion.southeastCoastal, 'HI': Bioregion.southeastCoastal,
};

/// Notes for states/provinces that span very different climates.
const Map<String, String> kSubRegionNotes = {
  'CA':
      'California spans climates: use Mountain & Alpine for the Sierra Nevada, Arid & Desert for the Mojave / Death Valley, and Southeast & Warm for the coast and Central Valley.',
  'AK':
      'Alaska: the Interior is dry subarctic (extreme cold, low snow moisture); the southeast coast is wet temperate rainforest — use PNW Rainforest there.',
  'TX':
      'Texas: West Texas (Big Bend, Trans-Pecos) is desert — switch to Arid & Desert. East Texas pine woods behave like Southeast & Warm.',
  'BC':
      'British Columbia: the coast is rainforest, but the Interior and Rockies are dry and alpine — switch to Mountain & Alpine there.',
  'QC':
      'Northern Quebec (Nunavik) is tundra — use Subarctic & Tundra north of the treeline.',
  'ON':
      'Far-northern Ontario (Hudson Bay Lowlands) is subarctic — use Subarctic & Tundra there.',
  'MB':
      'Northern Manitoba (Churchill) is subarctic — use Subarctic & Tundra there.',
  'NL': 'Labrador is subarctic and more extreme than Newfoundland island.',
  'OR':
      'Eastern Oregon is high desert — switch to Arid & Desert east of the Cascades.',
  'WA':
      'Eastern Washington is dry shrub-steppe — Arid & Desert techniques apply there.',
  'UT':
      'Utah high country (Uintas, Wasatch) is alpine — switch to Mountain & Alpine above ~2,500 m.',
  'HI':
      'Hawaii: treat high volcano summits (Mauna Kea, Haleakala) as alpine — freezing nights are possible.',
};

Bioregion? bioregionForCode(String? code) =>
    code == null ? null : kRegionBioregion[code.toUpperCase()];

/// Meteorological seasons (northern hemisphere).
Season seasonForMonth(int month) {
  if (month == 12 || month <= 2) return Season.winter;
  if (month <= 5) return Season.spring;
  if (month <= 8) return Season.summer;
  return Season.fall;
}

/// Result of auto-detecting where / when the user is.
class FieldContext {
  final Bioregion bioregion;
  final Season season;
  final String? regionCode;
  final bool detected;
  const FieldContext({
    required this.bioregion,
    required this.season,
    this.regionCode,
    this.detected = false,
  });

  /// Uses [RegionLookup] on [lat]/[lon] (falls back to Boreal & Acadian when
  /// there is no fix or the point is outside the US/Canada).
  static FieldContext detect({double? lat, double? lon, DateTime? now}) {
    final season = seasonForMonth((now ?? DateTime.now()).month);
    String? code;
    if (lat != null && lon != null) code = RegionLookup.lookup(lat, lon);
    final b = bioregionForCode(code);
    return FieldContext(
      bioregion: b ?? Bioregion.borealAcadian,
      season: season,
      regionCode: b == null ? null : code,
      detected: b != null,
    );
  }
}

class EdiblePlant {
  final String name;
  final String parts;
  final String prep;
  final String lookAlike;
  final Set<Bioregion> regions;
  final Set<Season> seasons;
  const EdiblePlant({
    required this.name,
    required this.parts,
    required this.prep,
    required this.lookAlike,
    required this.regions,
    required this.seasons,
  });
}

class FieldGuide {
  final String id;
  final String title;
  final String subtitle;
  final FieldCategory category;

  /// Bioregions / seasons where this guide is a priority. Empty = everywhere.
  final Set<Bioregion> regions;
  final Set<Season> seasons;

  /// Base importance 1–5 (life-safety priorities rank higher).
  final int priority;
  final List<String> steps;
  final Map<Bioregion, String> regionNotes;
  final Map<Season, String> seasonNotes;
  final List<String> mistakes;
  final List<String> naturalMaterials;
  final List<String> packItems;
  final String source;

  const FieldGuide({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.category,
    required this.steps,
    required this.mistakes,
    this.regions = const {},
    this.seasons = const {},
    this.priority = 3,
    this.regionNotes = const {},
    this.seasonNotes = const {},
    this.naturalMaterials = const [],
    this.packItems = const [],
    this.source = '',
  });

  String get imageAsset => 'assets/images/field_manual/$id.webp';

  bool appliesTo(Bioregion b) => regions.isEmpty || regions.contains(b);
  bool appliesIn(Season s) => seasons.isEmpty || seasons.contains(s);

  /// Higher = more relevant for the active bioregion + season.
  int relevance(Bioregion b, Season s) {
    var score = priority;
    if (regions.contains(b)) score += 4;
    if (regions.isEmpty) score += 2;
    if (seasons.contains(s)) score += 4;
    if (seasons.isEmpty) score += 2;
    if (!appliesTo(b)) score -= 4;
    if (!appliesIn(s)) score -= 4;
    return score;
  }

  /// Case-insensitive search across title, subtitle, steps, notes, materials.
  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    final hay = [
      title,
      subtitle,
      category.label,
      ...steps,
      ...regionNotes.values,
      ...regionNotes.keys.map((b) => b.label),
      ...seasonNotes.values,
      ...mistakes,
      ...naturalMaterials,
      ...packItems,
    ].join('\n').toLowerCase();
    return q.split(RegExp(r'\s+')).every(hay.contains);
  }
}

/// Guides sorted by relevance (ties keep manual order).
List<FieldGuide> rankGuides(List<FieldGuide> guides, Bioregion b, Season s) {
  final indexed = guides.asMap().entries.toList();
  indexed.sort((x, y) {
    final c = y.value.relevance(b, s).compareTo(x.value.relevance(b, s));
    return c != 0 ? c : x.key.compareTo(y.key);
  });
  return [for (final e in indexed) e.value];
}

/// Top guides for the active bioregion + season. The joke Sanitation
/// Protocols guides are never recommended.
List<FieldGuide> recommendedGuides(
  List<FieldGuide> guides,
  Bioregion b,
  Season s, {
  int count = 6,
}) => rankGuides(
  guides
      .where(
        (g) =>
            g.category != FieldCategory.sanitation &&
            g.appliesTo(b) &&
            g.appliesIn(s),
      )
      .toList(),
  b,
  s,
).take(count).toList();

List<EdiblePlant> plantsFor(List<EdiblePlant> plants, Bioregion b, Season s) =>
    plants
        .where((p) => p.regions.contains(b) && p.seasons.contains(s))
        .toList();
