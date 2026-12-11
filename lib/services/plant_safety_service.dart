/// Offline caution flags for common North American hazardous plants and
/// toxic lookalikes, matched against plant ID results.
///
/// This is a caution aid only. It never says a plant is safe: "no match"
/// simply means the plant is not on this short list.
library;

/// How serious a flagged plant is. Ordered from most to least severe.
enum PlantHazardSeverity {
  /// Small amounts can kill (e.g. water hemlock, poison hemlock).
  deadly,

  /// Poisonous if eaten or handled.
  toxic,

  /// Skin reaction on contact (rash, blisters, burns, stinging).
  contact,

  /// Not itself on the hazard list but easily confused with deadly plants.
  lookalike,
}

extension PlantHazardSeverityLabel on PlantHazardSeverity {
  String get label => switch (this) {
    PlantHazardSeverity.deadly => 'Deadly poisonous',
    PlantHazardSeverity.toxic => 'Poisonous',
    PlantHazardSeverity.contact => 'Skin hazard',
    PlantHazardSeverity.lookalike => 'Toxic lookalike',
  };
}

/// One entry in the hazard table.
class PlantHazard {
  /// Stable id, e.g. `poison_ivy`.
  final String id;

  /// Display name, e.g. "Poison Ivy".
  final String name;

  final PlantHazardSeverity severity;

  /// One-line description of the hazard.
  final String summary;

  /// Binomials ("genus species") or bare genera ("cicuta") that match.
  final List<String> scientificNames;

  /// Common names matched as whole words (e.g. "poison ivy" matches
  /// "Eastern Poison Ivy").
  final List<String> commonNames;

  /// Common names that contain a [commonNames] entry but are a different,
  /// unrelated plant (e.g. "false foxglove").
  final List<String> excludeCommonNames;

  const PlantHazard({
    required this.id,
    required this.name,
    required this.severity,
    required this.summary,
    required this.scientificNames,
    required this.commonNames,
    this.excludeCommonNames = const [],
  });
}

/// A hazard found in a list of candidate predictions.
class PlantHazardMatch {
  final PlantHazard hazard;

  /// Index of the candidate prediction that matched (0 = top result).
  final int candidateIndex;

  const PlantHazardMatch(this.hazard, this.candidateIndex);
}

/// Looks plant names up in the offline hazard table.
class PlantSafetyService {
  const PlantSafetyService._();

  /// Shown with every caution flag.
  static const String disclaimer =
      'AI identification can be wrong. Never rely on an app to decide whether '
      'a plant is safe to touch or eat. If exposed or swallowed, contact '
      'Poison Control (US 1-800-222-1222) or emergency services.';

  /// How many of the top candidates are checked by [checkCandidates].
  static const int candidatesChecked = 3;

  static const List<PlantHazard> hazards = [
    PlantHazard(
      id: 'poison_ivy',
      name: 'Poison Ivy',
      severity: PlantHazardSeverity.contact,
      summary: 'Urushiol oil causes an itchy, blistering rash. Never burn it.',
      scientificNames: ['toxicodendron radicans', 'toxicodendron rydbergii'],
      commonNames: ['poison ivy'],
    ),
    PlantHazard(
      id: 'poison_oak',
      name: 'Poison Oak',
      severity: PlantHazardSeverity.contact,
      summary: 'Urushiol oil causes an itchy, blistering rash. Never burn it.',
      scientificNames: [
        'toxicodendron diversilobum',
        'toxicodendron pubescens',
      ],
      commonNames: ['poison oak'],
    ),
    PlantHazard(
      id: 'poison_sumac',
      name: 'Poison Sumac',
      severity: PlantHazardSeverity.contact,
      summary: 'Urushiol oil causes a severe blistering rash. Never burn it.',
      scientificNames: ['toxicodendron vernix'],
      commonNames: ['poison sumac'],
    ),
    PlantHazard(
      id: 'toxicodendron',
      name: 'Poison Ivy / Oak / Sumac',
      severity: PlantHazardSeverity.contact,
      summary: 'Urushiol oil causes an itchy, blistering rash. Never burn it.',
      scientificNames: ['toxicodendron'],
      commonNames: [],
    ),
    PlantHazard(
      id: 'giant_hogweed',
      name: 'Giant Hogweed',
      severity: PlantHazardSeverity.contact,
      summary:
          'Sap plus sunlight causes severe burns and blisters; '
          'can harm eyes.',
      scientificNames: ['heracleum mantegazzianum'],
      commonNames: ['giant hogweed', 'hogweed'],
    ),
    PlantHazard(
      id: 'cow_parsnip',
      name: 'Cow Parsnip',
      severity: PlantHazardSeverity.contact,
      summary:
          'Sap plus sunlight can burn skin. Resembles giant hogweed '
          'and deadly hemlocks.',
      scientificNames: ['heracleum maximum', 'heracleum lanatum'],
      commonNames: ['cow parsnip'],
    ),
    PlantHazard(
      id: 'wild_parsnip',
      name: 'Wild Parsnip',
      severity: PlantHazardSeverity.contact,
      summary: 'Sap plus sunlight causes painful burns and blisters.',
      scientificNames: ['pastinaca sativa'],
      commonNames: ['wild parsnip', 'parsnip'],
    ),
    PlantHazard(
      id: 'water_hemlock',
      name: 'Water Hemlock',
      severity: PlantHazardSeverity.deadly,
      summary:
          'One of the most poisonous plants in North America. '
          'Every part, especially the root, can kill.',
      scientificNames: ['cicuta'],
      commonNames: ['water hemlock', 'cowbane'],
    ),
    PlantHazard(
      id: 'poison_hemlock',
      name: 'Poison Hemlock',
      severity: PlantHazardSeverity.deadly,
      summary: 'All parts are deadly if eaten. Looks like wild carrot.',
      scientificNames: ['conium maculatum'],
      commonNames: ['poison hemlock'],
    ),
    PlantHazard(
      id: 'deadly_nightshade',
      name: 'Deadly Nightshade',
      severity: PlantHazardSeverity.deadly,
      summary: 'Berries and leaves are highly poisonous.',
      scientificNames: ['atropa belladonna'],
      commonNames: ['deadly nightshade', 'belladonna'],
    ),
    PlantHazard(
      id: 'bittersweet_nightshade',
      name: 'Bittersweet Nightshade',
      severity: PlantHazardSeverity.toxic,
      summary: 'Red berries and leaves are poisonous.',
      scientificNames: ['solanum dulcamara'],
      commonNames: ['bittersweet nightshade', 'climbing nightshade'],
    ),
    PlantHazard(
      id: 'horse_nettle',
      name: 'Horse Nettle',
      severity: PlantHazardSeverity.toxic,
      summary: 'Spiny; berries and leaves are poisonous.',
      scientificNames: ['solanum carolinense'],
      commonNames: ['horse nettle', 'horsenettle'],
    ),
    PlantHazard(
      id: 'baneberry',
      name: 'Baneberry',
      severity: PlantHazardSeverity.toxic,
      summary: 'White or red berries are highly poisonous.',
      scientificNames: ['actaea'],
      commonNames: ['baneberry', 'dolls eyes'],
    ),
    PlantHazard(
      id: 'stinging_nettle',
      name: 'Stinging Nettle',
      severity: PlantHazardSeverity.contact,
      summary: 'Stinging hairs cause burning pain and rash on contact.',
      scientificNames: ['urtica', 'laportea canadensis'],
      commonNames: ['stinging nettle', 'wood nettle'],
    ),
    PlantHazard(
      id: 'pokeweed',
      name: 'Pokeweed',
      severity: PlantHazardSeverity.toxic,
      summary: 'Roots, berries and mature leaves are poisonous.',
      scientificNames: ['phytolacca americana'],
      commonNames: ['pokeweed', 'pokeberry', 'poke root'],
    ),
    PlantHazard(
      id: 'jimsonweed',
      name: 'Jimsonweed',
      severity: PlantHazardSeverity.deadly,
      summary: 'All parts, especially seeds, can cause fatal poisoning.',
      scientificNames: ['datura'],
      commonNames: ['jimsonweed', 'jimson weed', 'thorn apple', 'thornapple'],
    ),
    PlantHazard(
      id: 'death_camas',
      name: 'Death Camas',
      severity: PlantHazardSeverity.deadly,
      summary: 'Bulbs are deadly and look like edible camas and wild onion.',
      scientificNames: ['toxicoscordion', 'zigadenus', 'anticlea'],
      commonNames: ['death camas'],
    ),
    PlantHazard(
      id: 'foxglove',
      name: 'Foxglove',
      severity: PlantHazardSeverity.deadly,
      summary: 'Contains heart toxins; all parts are poisonous.',
      scientificNames: ['digitalis'],
      commonNames: ['foxglove'],
      excludeCommonNames: ['false foxglove'],
    ),
    PlantHazard(
      id: 'monkshood',
      name: 'Monkshood',
      severity: PlantHazardSeverity.deadly,
      summary: 'All parts are deadly; toxins can absorb through skin.',
      scientificNames: ['aconitum'],
      commonNames: ['monkshood', 'wolfsbane', 'aconite'],
    ),
    PlantHazard(
      id: 'lily_of_the_valley',
      name: 'Lily of the Valley',
      severity: PlantHazardSeverity.toxic,
      summary: 'Contains heart toxins; all parts are poisonous.',
      scientificNames: ['convallaria'],
      commonNames: ['lily of the valley'],
      excludeCommonNames: ['false lily of the valley'],
    ),
    PlantHazard(
      id: 'yew',
      name: 'Yew',
      severity: PlantHazardSeverity.deadly,
      summary: 'Needles and seeds are deadly; only the red flesh lacks toxin.',
      scientificNames: ['taxus'],
      commonNames: ['yew'],
    ),
    PlantHazard(
      id: 'false_hellebore',
      name: 'False Hellebore',
      severity: PlantHazardSeverity.deadly,
      summary: 'Highly poisonous; young shoots resemble edible ramps.',
      scientificNames: ['veratrum'],
      commonNames: ['false hellebore', 'corn lily'],
    ),
    PlantHazard(
      id: 'castor_bean',
      name: 'Castor Bean',
      severity: PlantHazardSeverity.deadly,
      summary: 'Seeds contain ricin and can be fatal.',
      scientificNames: ['ricinus communis'],
      commonNames: ['castor bean', 'castor oil plant'],
    ),
    PlantHazard(
      id: 'oleander',
      name: 'Oleander',
      severity: PlantHazardSeverity.deadly,
      summary: 'Contains heart toxins; all parts are poisonous.',
      scientificNames: ['nerium oleander'],
      commonNames: ['oleander'],
    ),
    PlantHazard(
      id: 'mountain_laurel',
      name: 'Mountain Laurel',
      severity: PlantHazardSeverity.toxic,
      summary: 'Leaves, flowers and honey from it are poisonous.',
      scientificNames: ['kalmia'],
      commonNames: ['mountain laurel', 'sheep laurel'],
    ),
    PlantHazard(
      id: 'mayapple',
      name: 'Mayapple',
      severity: PlantHazardSeverity.toxic,
      summary: 'Roots, leaves and unripe fruit are poisonous.',
      scientificNames: ['podophyllum peltatum'],
      commonNames: ['mayapple', 'may apple'],
    ),
    PlantHazard(
      id: 'jack_in_the_pulpit',
      name: 'Jack-in-the-Pulpit',
      severity: PlantHazardSeverity.toxic,
      summary: 'Calcium oxalate crystals burn the mouth and throat.',
      scientificNames: ['arisaema triphyllum'],
      commonNames: ['jack in the pulpit'],
    ),
    PlantHazard(
      id: 'larkspur',
      name: 'Larkspur',
      severity: PlantHazardSeverity.toxic,
      summary: 'All parts are poisonous, especially young plants and seeds.',
      scientificNames: ['delphinium'],
      commonNames: ['larkspur'],
    ),
    PlantHazard(
      id: 'carolina_jessamine',
      name: 'Carolina Jessamine',
      severity: PlantHazardSeverity.deadly,
      summary: 'All parts, including nectar, are poisonous.',
      scientificNames: ['gelsemium sempervirens'],
      commonNames: ['carolina jessamine', 'yellow jessamine'],
    ),
    PlantHazard(
      id: 'wild_carrot',
      name: 'Wild Carrot (lookalike)',
      severity: PlantHazardSeverity.lookalike,
      summary:
          'Easily confused with deadly poison hemlock and water '
          'hemlock. Do not forage white umbrella-flowered plants.',
      scientificNames: ['daucus carota'],
      commonNames: ['wild carrot', 'queen annes lace'],
    ),
  ];

  /// Lowercases, drops apostrophes, turns every other non-alphanumeric run
  /// (underscores, hyphens, punctuation) into one space, and trims.
  static String normalize(String input) => input
      .toLowerCase()
      .replaceAll(RegExp(r"['’`]"), '')
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  /// The hazard matching [scientificName] or [commonName], or null.
  ///
  /// Scientific names win: a binomial entry matches when the genus and
  /// species epithet are the first two words (so authors, varieties and
  /// subspecies are ignored); a genus entry matches on the first word.
  /// Common names match as whole words, e.g. "Western Poison Oak".
  static PlantHazard? lookup({String? scientificName, String? commonName}) {
    if (scientificName != null) {
      final hit = _lookupScientific(scientificName);
      if (hit != null) return hit;
    }
    if (commonName != null) return _lookupCommon(commonName);
    return null;
  }

  /// The first hazard among the top [candidatesChecked] candidates, as
  /// `(scientificName, commonName)` records in rank order.
  static PlantHazardMatch? checkCandidates(
    List<({String scientificName, String? commonName})> candidates,
  ) {
    final n = candidates.length < candidatesChecked
        ? candidates.length
        : candidatesChecked;
    for (var i = 0; i < n; i++) {
      final c = candidates[i];
      final hazard = lookup(
        scientificName: c.scientificName,
        commonName: c.commonName,
      );
      if (hazard != null) return PlantHazardMatch(hazard, i);
    }
    return null;
  }

  static PlantHazard? _lookupScientific(String raw) {
    final words = normalize(raw).split(' ');
    if (words.isEmpty || words.first.isEmpty) return null;
    final genus = words.first;
    final binomial = words.length >= 2 ? '$genus ${words[1]}' : null;
    // Species-level entries first so "toxicodendron radicans" reports
    // Poison Ivy rather than the genus-wide entry.
    if (binomial != null) {
      for (final h in hazards) {
        if (h.scientificNames.contains(binomial)) return h;
      }
    }
    for (final h in hazards) {
      if (h.scientificNames.contains(genus)) return h;
    }
    return null;
  }

  static PlantHazard? _lookupCommon(String raw) {
    final padded = ' ${normalize(raw)} ';
    if (padded.trim().isEmpty) return null;
    for (final h in hazards) {
      final excluded = h.excludeCommonNames.any(
        (e) => padded.contains(' ${normalize(e)} '),
      );
      if (excluded) continue;
      final hit = h.commonNames.any(
        (c) => padded.contains(' ${normalize(c)} '),
      );
      if (hit) return h;
    }
    return null;
  }
}
