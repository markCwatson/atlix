import 'dart:convert';
import 'dart:io';

import 'package:atlix/models/plant_result.dart';
import 'package:atlix/services/plant_forage_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PlantForageInfo Model Tests', () {
    test('toJson and fromJson roundtrip correctly', () {
      const info = PlantForageInfo(
        animals: ['White-tailed Deer', 'Wild Turkey', 'American Black Bear'],
        partsEaten: 'Acorns (sweet fall mast), twigs and buds.',
        forageValue: 'Exceptional (Premier Mast)',
        sourceType: 'USDA FEIS',
        sourceTitle:
            'USDA Forest Service Fire Effects Information System (FEIS): Quercus alba',
        sourceUrl:
            'https://www.fs.usda.gov/database/feis/plants/tree/quealb/all.html',
      );

      final json = info.toJson();
      final fromJson = PlantForageInfo.fromJson(json);

      expect(fromJson, equals(info));
      expect(fromJson.animals, contains('White-tailed Deer'));
      expect(fromJson.sourceTitle, contains('Quercus alba'));
      expect(fromJson.sourceUrl, contains('quealb'));
    });

    test('PlantPrediction integrates forageInfo and serializes cleanly', () {
      const forage = PlantForageInfo(
        animals: ['Elk', 'Moose', 'Ruffed Grouse'],
        partsEaten: 'Male flower buds/catkins (staple winter food), bark.',
        forageValue: 'Exceptional',
        sourceType: 'USDA FEIS',
        sourceTitle: 'USDA FEIS: Populus tremuloides',
        sourceUrl:
            'https://www.fs.usda.gov/database/feis/plants/tree/poptre/all.html',
      );

      const pred = PlantPrediction(
        className: 'populus_tremuloides',
        confidence: 0.85,
        commonName: 'Quaking Aspen',
        adjustedScore: 0.95,
        forageInfo: forage,
      );

      final json = pred.toJson();
      final fromJson = PlantPrediction.fromJson(json);

      expect(fromJson, equals(pred));
      expect(fromJson.forageInfo?.animals, contains('Ruffed Grouse'));
      expect(fromJson.displayScore, equals(0.95));
    });

    test('displayScore clamps scores exceeding 1.0 to 1.0', () {
      const pred = PlantPrediction(
        className: 'acer_saccharum',
        confidence: 0.80,
        adjustedScore: 1.45, // Reranker multiplier pushed > 1.0
      );

      expect(pred.displayScore, equals(1.0));
    });
  });

  group('Plant Forage Asset Database Verification', () {
    late Map<String, dynamic> rawForage;

    setUpAll(() {
      final file = File('assets/models/plant_forage.json');
      expect(file.existsSync(), isTrue, reason: 'plant_forage.json must exist');
      final content = file.readAsStringSync();
      rawForage = jsonDecode(content) as Map<String, dynamic>;
    });

    test('plant_forage.json contains verified species entries', () {
      expect(rawForage.length, greaterThan(100));
    });

    test(
      'Every entry has non-empty animals, source_type, and source_title',
      () {
        for (final entry in rawForage.entries) {
          final data = entry.value as Map<String, dynamic>;
          final animals = (data['animals'] as List).cast<String>();

          expect(
            animals,
            isNotEmpty,
            reason: '${entry.key} must list at least one animal',
          );
          expect(
            data['source_type'],
            isNotNull,
            reason: '${entry.key} must have source_type',
          );
          expect(
            data['source_title'],
            isNotNull,
            reason: '${entry.key} must have source_title',
          );
        }
      },
    );

    test('Key hunter-relevant species have verified forage associations', () {
      // White Oak
      expect(rawForage.containsKey('quercus_alba'), isTrue);
      final oak = rawForage['quercus_alba'] as Map<String, dynamic>;
      final oakAnimals = (oak['animals'] as List).cast<String>();
      expect(oakAnimals, contains('White-tailed Deer'));
      expect(oakAnimals, contains('Wild Turkey'));
      expect(oakAnimals, contains('American Black Bear'));
      expect(oak['source_url'], contains('quealb'));

      // Sugar Maple
      expect(rawForage.containsKey('acer_saccharum'), isTrue);
      final maple = rawForage['acer_saccharum'] as Map<String, dynamic>;
      final mapleAnimals = (maple['animals'] as List).cast<String>();
      expect(mapleAnimals, contains('Moose'));
      expect(mapleAnimals, contains('White-tailed Deer'));

      // White Clover
      expect(rawForage.containsKey('trifolium_repens'), isTrue);
      final clover = rawForage['trifolium_repens'] as Map<String, dynamic>;
      final cloverAnimals = (clover['animals'] as List).cast<String>();
      expect(cloverAnimals, contains('White-tailed Deer'));
      expect(cloverAnimals, contains('Northern Bobwhite'));

      // Partridge Pea
      expect(rawForage.containsKey('chamaecrista_fasciculata'), isTrue);
      final pea = rawForage['chamaecrista_fasciculata'] as Map<String, dynamic>;
      final peaAnimals = (pea['animals'] as List).cast<String>();
      expect(peaAnimals, contains('Northern Bobwhite'));

      // Common Sunflower
      expect(rawForage.containsKey('helianthus_annuus'), isTrue);
      final sunflower = rawForage['helianthus_annuus'] as Map<String, dynamic>;
      final sunAnimals = (sunflower['animals'] as List).cast<String>();
      expect(sunAnimals, contains('Ring-necked Pheasant'));
      expect(sunAnimals, contains('White-tailed Deer'));
    });

    test(
      'Known toxic and avoided species are excluded from plant_forage.json',
      () {
        const toxicSpecies = [
          'conium_maculatum', // Poison Hemlock
          'cicuta_maculata', // Water Hemlock
          'datura_stramonium', // Jimsonweed
          'actaea_pachypoda', // White Baneberry
          'digitalis_purpurea', // Foxglove
          'ageratina_altissima', // White Snakeroot
          'ricinus_communis', // Castor Bean
          'chelidonium_majus', // Greater Celandine
          'solanum_carolinense', // Carolina Horsenettle
          'apocynum_cannabinum', // Hemp Dogbane
          'asclepias_syriaca', // Common Milkweed
        ];

        for (final species in toxicSpecies) {
          expect(
            rawForage.containsKey(species),
            isFalse,
            reason: '$species is toxic/avoided and must not have forage data',
          );
        }
      },
    );
  });

  group('PlantForageService Lookup Tests', () {
    setUp(() {
      PlantForageService.resetForTesting();
      PlantForageService.setForageDbForTesting({
        'quercus_alba': const PlantForageInfo(
          animals: ['White-tailed Deer', 'Wild Turkey'],
          partsEaten: 'Acorns',
          forageValue: 'Exceptional',
          sourceType: 'USDA FEIS',
          sourceTitle: 'USDA FEIS: Quercus alba',
          sourceUrl:
              'https://www.fs.usda.gov/database/feis/plants/tree/quealb/all.html',
        ),
      });
    });

    test(
      'lookup resolves case-insensitively and handles spaces/underscores',
      () {
        final match1 = PlantForageService.lookup('quercus_alba');
        expect(match1, isNotNull);
        expect(match1!.animals, contains('White-tailed Deer'));

        final match2 = PlantForageService.lookup('Quercus Alba');
        expect(match2, isNotNull);
        expect(match2!.animals, contains('Wild Turkey'));

        final missing = PlantForageService.lookup('conium_maculatum');
        expect(missing, isNull);
      },
    );
  });
}
