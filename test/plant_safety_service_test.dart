import 'package:atlix/services/plant_safety_service.dart';
import 'package:flutter_test/flutter_test.dart';

String? idOf({String? sci, String? common}) =>
    PlantSafetyService.lookup(scientificName: sci, commonName: common)?.id;

void main() {
  group('normalize', () {
    test('lowercases, strips punctuation, underscores and apostrophes', () {
      expect(
        PlantSafetyService.normalize('  Toxicodendron_radicans '),
        'toxicodendron radicans',
      );
      expect(
        PlantSafetyService.normalize("Queen Anne's-Lace!"),
        'queen annes lace',
      );
      expect(
        PlantSafetyService.normalize('Jack-in-the-Pulpit'),
        'jack in the pulpit',
      );
    });
  });

  group('scientific names', () {
    test('required North American hazards match', () {
      const expected = {
        'Toxicodendron radicans': 'poison_ivy',
        'Toxicodendron rydbergii': 'poison_ivy',
        'Toxicodendron diversilobum': 'poison_oak',
        'Toxicodendron pubescens': 'poison_oak',
        'Toxicodendron vernix': 'poison_sumac',
        'Heracleum mantegazzianum': 'giant_hogweed',
        'Heracleum maximum': 'cow_parsnip',
        'Pastinaca sativa': 'wild_parsnip',
        'Cicuta maculata': 'water_hemlock',
        'Cicuta douglasii': 'water_hemlock',
        'Conium maculatum': 'poison_hemlock',
        'Atropa belladonna': 'deadly_nightshade',
        'Actaea pachypoda': 'baneberry',
        'Actaea rubra': 'baneberry',
        'Urtica dioica': 'stinging_nettle',
        'Phytolacca americana': 'pokeweed',
        'Datura stramonium': 'jimsonweed',
        'Toxicoscordion venenosum': 'death_camas',
        'Zigadenus elegans': 'death_camas',
        'Digitalis purpurea': 'foxglove',
        'Aconitum columbianum': 'monkshood',
        'Convallaria majalis': 'lily_of_the_valley',
        'Taxus brevifolia': 'yew',
        'Daucus carota': 'wild_carrot',
      };
      expected.forEach((sci, id) {
        expect(idOf(sci: sci), id, reason: sci);
      });
    });

    test('case, underscores, authors and subspecies are ignored', () {
      expect(idOf(sci: 'toxicodendron_radicans'), 'poison_ivy');
      expect(idOf(sci: 'CONIUM MACULATUM L.'), 'poison_hemlock');
      expect(idOf(sci: 'Toxicodendron radicans subsp. negundo'), 'poison_ivy');
    });

    test('genus entries cover any species in the genus', () {
      expect(idOf(sci: 'Cicuta virosa'), 'water_hemlock');
      expect(idOf(sci: 'Actaea'), 'baneberry');
      expect(idOf(sci: 'Toxicodendron striatum'), 'toxicodendron');
    });

    test('species of a non-hazard genus do not match a hazard species', () {
      // Heracleum sphondylium is neither giant hogweed nor cow parsnip.
      expect(idOf(sci: 'Heracleum sphondylium'), isNull);
      // Same epithet, different genus.
      expect(idOf(sci: 'Lamium maculatum'), isNull);
    });
  });

  group('common names', () {
    test('whole-word matches, including qualifiers', () {
      expect(idOf(common: 'Eastern Poison Ivy'), 'poison_ivy');
      expect(idOf(common: 'Western Poison-Oak'), 'poison_oak');
      expect(idOf(common: 'Spotted Water Hemlock'), 'water_hemlock');
      expect(idOf(common: 'white baneberry'), 'baneberry');
      expect(idOf(common: "Queen Anne's Lace"), 'wild_carrot');
      expect(idOf(common: 'Cow Parsnip'), 'cow_parsnip');
      expect(idOf(common: 'Wild Parsnip'), 'wild_parsnip');
    });

    test('no false positives on unrelated plants', () {
      expect(idOf(common: 'Eastern Hemlock'), isNull); // Tsuga, a tree
      expect(idOf(common: 'False Foxglove'), isNull);
      expect(idOf(common: 'False Lily of the Valley'), isNull);
      expect(idOf(common: 'Purple Dead Nettle'), isNull);
      expect(idOf(common: 'Ivy-leaved toadflax'), isNull);
      expect(idOf(common: 'Poisonberry'), isNull);
    });

    test('scientific match wins over common name', () {
      expect(
        idOf(sci: 'Toxicodendron vernix', common: 'poison ivy'),
        'poison_sumac',
      );
    });
  });

  group('non-hazardous plants', () {
    test('return null', () {
      expect(idOf(sci: 'Acer saccharum', common: 'Sugar Maple'), isNull);
      expect(idOf(sci: 'Quercus alba', common: 'White Oak'), isNull);
      expect(
        idOf(sci: 'Vaccinium angustifolium', common: 'Lowbush Blueberry'),
        isNull,
      );
      expect(idOf(sci: '', common: ''), isNull);
      expect(idOf(), isNull);
    });
  });

  group('checkCandidates', () {
    test('finds the first hazard within the top three', () {
      final m = PlantSafetyService.checkCandidates([
        (scientificName: 'Daucus carota', commonName: 'Wild Carrot'),
        (scientificName: 'Conium maculatum', commonName: null),
      ]);
      expect(m!.hazard.id, 'wild_carrot');
      expect(m.candidateIndex, 0);

      final m2 = PlantSafetyService.checkCandidates([
        (scientificName: 'Acer rubrum', commonName: 'Red Maple'),
        (scientificName: 'Angelica atropurpurea', commonName: null),
        (scientificName: 'Cicuta maculata', commonName: null),
      ]);
      expect(m2!.hazard.id, 'water_hemlock');
      expect(m2.candidateIndex, 2);
    });

    test('ignores candidates past the third', () {
      final m = PlantSafetyService.checkCandidates([
        (scientificName: 'Acer rubrum', commonName: null),
        (scientificName: 'Acer saccharum', commonName: null),
        (scientificName: 'Quercus alba', commonName: null),
        (scientificName: 'Conium maculatum', commonName: null),
      ]);
      expect(m, isNull);
    });
  });

  group('table and disclaimer', () {
    test('ids are unique and every entry has names and a summary', () {
      final ids = PlantSafetyService.hazards.map((h) => h.id).toSet();
      expect(ids.length, PlantSafetyService.hazards.length);
      for (final h in PlantSafetyService.hazards) {
        expect(h.scientificNames, isNotEmpty, reason: h.id);
        expect(h.summary, isNotEmpty, reason: h.id);
      }
    });

    test('disclaimer warns about AI errors and poison control', () {
      const d = PlantSafetyService.disclaimer;
      expect(d, contains('AI identification can be wrong'));
      expect(d, contains('Never rely on an app'));
      expect(d, contains('Poison Control'));
    });

    test('nothing in the table claims a plant is safe or edible', () {
      for (final h in PlantSafetyService.hazards) {
        final text = '${h.summary} ${h.severity.label}'.toLowerCase();
        expect(text.contains('safe to eat'), isFalse, reason: h.id);
        expect(text.contains('is edible'), isFalse, reason: h.id);
      }
    });
  });
}
