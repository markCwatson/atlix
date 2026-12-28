import 'dart:io';

import 'package:atlix/data/field_manual_guides.dart';
import 'package:atlix/models/field_manual.dart';
import 'package:atlix/screens/field_manual_detail_screen.dart';
import 'package:atlix/screens/field_manual_screen.dart';
import 'package:atlix/services/region_lookup.dart';
import 'package:atlix/widgets/toolbar_sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final polyBytes = File('assets/models/region_polygons.bin').readAsBytesSync();

  setUpAll(() => RegionLookup.loadFromBytes(polyBytes));

  void bigScreen(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  group('bioregion mapping', () {
    test(
      'every state / province in the boundary asset maps to a bioregion',
      () {
        final codes = decodeRegionPolygons(polyBytes).keys.toSet();
        expect(codes.length, greaterThanOrEqualTo(63));
        final unmapped = codes
            .where((c) => bioregionForCode(c) == null)
            .toList();
        expect(unmapped, isEmpty, reason: 'unmapped: ${unmapped.join(', ')}');
      },
    );

    test('64 codes (50 states + DC + 13 provinces/territories) all mapped', () {
      expect(kRegionBioregion.length, 64);
      for (final b in Bioregion.values) {
        expect(kRegionBioregion.values, contains(b));
      }
    });

    test('spot checks', () {
      expect(bioregionForCode('NS'), Bioregion.borealAcadian);
      expect(bioregionForCode('ak'), Bioregion.subarcticTundra);
      expect(bioregionForCode('NV'), Bioregion.aridDesert);
      expect(bioregionForCode('XX'), isNull);
      expect(bioregionForCode(null), isNull);
    });

    test('GPS auto-detect via RegionLookup', () {
      final halifax = FieldContext.detect(
        lat: 44.65,
        lon: -63.57,
        now: DateTime(2026, 12, 12),
      );
      expect(halifax.bioregion, Bioregion.borealAcadian);
      expect(halifax.regionCode, 'NS');
      expect(halifax.season, Season.winter);
      expect(halifax.detected, isTrue);
      final vegas = FieldContext.detect(
        lat: 36.17,
        lon: -115.14,
        now: DateTime(2026, 7, 1),
      );
      expect(vegas.bioregion, Bioregion.aridDesert);
      expect(vegas.season, Season.summer);
      final fairbanks = FieldContext.detect(lat: 64.84, lon: -147.72);
      expect(fairbanks.bioregion, Bioregion.subarcticTundra);
    });

    test('graceful fallback without a fix or outside North America', () {
      final none = FieldContext.detect(now: DateTime(2026, 4, 1));
      expect(none.detected, isFalse);
      expect(none.bioregion, Bioregion.borealAcadian);
      expect(none.season, Season.spring);
      expect(FieldContext.detect(lat: 51.5, lon: -0.12).detected, isFalse);
    });

    test('season from month', () {
      expect(
        [for (var m = 1; m <= 12; m++) seasonForMonth(m)],
        [
          Season.winter,
          Season.winter,
          Season.spring,
          Season.spring,
          Season.spring,
          Season.summer,
          Season.summer,
          Season.summer,
          Season.fall,
          Season.fall,
          Season.fall,
          Season.winter,
        ],
      );
    });
  });

  group('guides', () {
    test('46 guides, unique ids, all 10 categories covered', () {
      expect(kFieldGuides.length, 46);
      expect(kFieldGuides.map((g) => g.id).toSet().length, kFieldGuides.length);
      for (final c in FieldCategory.values) {
        expect(
          kFieldGuides.where((g) => g.category == c),
          isNotEmpty,
          reason: c.label,
        );
      }
    });

    for (final g in kFieldGuides) {
      test('${g.id} is complete and has its diagram', () {
        expect(g.title, isNotEmpty);
        expect(g.subtitle, isNotEmpty);
        expect(g.steps.length, greaterThanOrEqualTo(4));
        expect(g.steps.every((s) => s.trim().isNotEmpty), isTrue);
        expect(g.mistakes, isNotEmpty);
        expect(g.regionNotes.isNotEmpty || g.seasonNotes.isNotEmpty, isTrue);
        final f = File(g.imageAsset);
        expect(f.existsSync(), isTrue, reason: g.imageAsset);
        expect(f.lengthSync(), greaterThan(10000));
      });
    }

    test('diagram step panels match written steps 1:1 (2x3 grids)', () {
      // Every diagram is a 2x3 grid: exactly one numbered panel per step.
      for (final g in kFieldGuides) {
        expect(g.steps.length, 6, reason: g.id);
      }
    });

    test('every bioregion x season has recommendations', () {
      for (final b in Bioregion.values) {
        for (final s in Season.values) {
          final rec = recommendedGuides(kFieldGuides, b, s);
          expect(
            rec.length,
            greaterThanOrEqualTo(4),
            reason: '${b.id}/${s.name}',
          );
        }
      }
    });

    test('relevance surfaces the right guides', () {
      final nsWinter = recommendedGuides(
        kFieldGuides,
        Bioregion.borealAcadian,
        Season.winter,
      ).map((g) => g.id);
      expect(nsWinter, contains('hypothermia_cold'));
      final akWinter = rankGuides(
        kFieldGuides,
        Bioregion.subarcticTundra,
        Season.winter,
      ).take(10).map((g) => g.id);
      expect(
        akWinter,
        containsAll(['snow_trench_quinzhee', 'snow_platform_fire']),
      );
      final nvSummer = recommendedGuides(
        kFieldGuides,
        Bioregion.aridDesert,
        Season.summer,
      ).map((g) => g.id);
      expect(nvSummer, contains('heat_illness'));
      final nvTop = rankGuides(
        kFieldGuides,
        Bioregion.aridDesert,
        Season.summer,
      ).take(10).map((g) => g.id);
      expect(nvTop, contains('desert_shade_trench'));
      expect(nvTop, isNot(contains('snow_trench_quinzhee')));
    });

    test('search matches titles, steps and notes', () {
      expect(
        kFieldGuides.where((g) => g.matches('quinzhee')).map((g) => g.id),
        contains('snow_trench_quinzhee'),
      );
      expect(
        kFieldGuides.where((g) => g.matches('water hemlock')).map((g) => g.id),
        contains('foraging_edible_plants'),
      );
      expect(
        kFieldGuides.where((g) => g.matches('birch bark')).length,
        greaterThanOrEqualTo(1),
      );
      expect(kFieldGuides.where((g) => g.matches('zzznotfound')), isEmpty);
      expect(kFieldGuides.every((g) => g.matches('')), isTrue);
    });

    test('sanitation joke guides: 11 guides, searchable, never recommended', () {
      final joke = kFieldGuides
          .where((g) => g.category == FieldCategory.sanitation)
          .toList();
      expect(joke.length, 11);
      for (final q in ['poop', 'cathole', 'toilet paper']) {
        final hits = kFieldGuides.where((g) => g.matches(q)).map((g) => g.id);
        for (final g in joke) {
          expect(hits, contains(g.id), reason: '"$q" should find ${g.id}');
        }
      }
      for (final b in Bioregion.values) {
        for (final s in Season.values) {
          final rec = recommendedGuides(kFieldGuides, b, s, count: 28);
          expect(
            rec.where((g) => g.category == FieldCategory.sanitation),
            isEmpty,
            reason: '${b.id}/${s.name}',
          );
        }
      }
    });


    test('fish and game sections load with sourced content', () {
      final fish = kFieldGuides
          .where((g) => g.category == FieldCategory.fishing)
          .map((g) => g.id)
          .toList();
      final game = kFieldGuides
          .where((g) => g.category == FieldCategory.game)
          .map((g) => g.id)
          .toList();
      expect(fish, ['fishing_basics', 'cleaning_fish', 'cooking_fish_safely']);
      expect(game, [
        'field_dressing_deer',
        'skinning_quartering_deer',
        'small_game_and_birds',
        'game_meat_safety',
      ]);
      for (final g in kFieldGuides.where(
        (g) =>
            g.category == FieldCategory.fishing ||
            g.category == FieldCategory.game,
      )) {
        expect(g.steps.length, 6, reason: g.id);
        expect(g.source, isNotEmpty, reason: g.id);
        expect(g.mistakes, isNotEmpty, reason: g.id);
        expect(g.packItems, isNotEmpty, reason: g.id);
      }
      String all(String id) {
        final g = kFieldGuides.firstWhere((g) => g.id == id);
        return [...g.steps, ...g.mistakes].join('\n');
      }

      final basics = all('fishing_basics');
      expect(basics, contains('Palomar'));
      expect(basics, contains('Improved clinch'));
      expect(basics, contains('licence'));
      final cook = all('cooking_fish_safely');
      expect(cook, contains('145 °F (63 °C)'));
      expect(cook, contains('70 °C (158 °F)'));
      expect(cook, contains('advisory'));
      expect(cook, contains('−20 °C'));
      final deer = all('field_dressing_deer').toLowerCase();
      expect(deer, contains('tag'));
      expect(deer, contains('urethra'));
      final safety = all('game_meat_safety');
      expect(safety, contains('160 °F (71 °C)'));
      expect(safety, contains('145 °F (63 °C)'));
      expect(safety, contains('3-minute rest'));
      expect(safety, contains('165 °F (74 °C)'));
      expect(safety, contains('74 °C (165 °F)'));
      expect(safety, contains('positive'));
      expect(all('small_game_and_birds').toLowerCase(), contains('tularemia'));
      // New sections sit before the joke Sanitation chapter.
      final cats = FieldCategory.values;
      expect(
        cats.indexOf(FieldCategory.game),
        lessThan(cats.indexOf(FieldCategory.sanitation)),
      );
    });

    test('fish and game guides are searchable', () {
      expect(
        kFieldGuides.where((g) => g.matches('fillet')).map((g) => g.id),
        contains('cleaning_fish'),
      );
      expect(
        kFieldGuides.where((g) => g.matches('palomar')).map((g) => g.id),
        contains('fishing_basics'),
      );
      expect(
        kFieldGuides.where((g) => g.matches('chronic wasting')).map((g) => g.id),
        contains('game_meat_safety'),
      );
      expect(
        kFieldGuides.where((g) => g.matches('squirrel')).map((g) => g.id),
        contains('small_game_and_birds'),
      );
    });

    test(
      'edible plants exist for most region/season pairs and all carry warnings',
      () {
        expect(kEdiblePlants.every((p) => p.lookAlike.isNotEmpty), isTrue);
        expect(
          plantsFor(
            kEdiblePlants,
            Bioregion.aridDesert,
            Season.summer,
          ).map((p) => p.name),
          contains('Prickly pear'),
        );
        for (final b in Bioregion.values) {
          expect(
            plantsFor(kEdiblePlants, b, Season.summer),
            isNotEmpty,
            reason: b.id,
          );
        }
      },
    );
  });

  group('widgets', () {
    testWidgets(
      'home shows detected region + season, recommendations and 10 categories',
      (tester) async {
        bigScreen(tester);
        await tester.pumpWidget(
          MaterialApp(
            home: FieldManualScreen(
              latitude: 44.65,
              longitude: -63.57,
              now: DateTime(2026, 12, 12),
            ),
          ),
        );
        expect(find.text('Boreal & Acadian (NS)'), findsOneWidget);
        expect(find.text('Winter'), findsOneWidget);
        expect(find.byKey(const ValueKey('recommended-strip')), findsOneWidget);
        for (final c in FieldCategory.values) {
          expect(find.byKey(ValueKey('category-${c.name}')), findsOneWidget);
        }
      },
    );

    testWidgets('search filters guides', (tester) async {
      bigScreen(tester);
      await tester.pumpWidget(
        MaterialApp(home: FieldManualScreen(now: DateTime(2026, 7, 1))),
      );
      await tester.enterText(
        find.byKey(const ValueKey('field-manual-search')),
        'dakota',
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('guide-dakota_fire_hole')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('guide-debris_hut')), findsNothing);
      expect(find.text('1 result'), findsOneWidget);
    });

    testWidgets('switching bioregion and season updates the selector', (
      tester,
    ) async {
      bigScreen(tester);
      await tester.pumpWidget(
        MaterialApp(home: FieldManualScreen(now: DateTime(2026, 12, 12))),
      );
      await tester.tap(find.byKey(const ValueKey('bioregion-chip')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('bioregion-arid_desert')));
      await tester.pumpAndSettle();
      expect(find.text('Arid & Desert'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('season-chip')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('season-summer')));
      await tester.pumpAndSettle();
      expect(
        find.text('Recommended now · Arid & Desert · Summer'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('recommended-heat_illness')),
        findsOneWidget,
      );
    });

    testWidgets('detail renders steps, active notes and mistakes', (
      tester,
    ) async {
      bigScreen(tester);
      final g = kFieldGuides.firstWhere((g) => g.id == 'snow_trench_quinzhee');
      await tester.pumpWidget(
        MaterialApp(
          home: FieldManualDetailScreen(
            guide: g,
            bioregion: Bioregion.borealAcadian,
            season: Season.winter,
          ),
        ),
      );
      expect(find.byKey(const ValueKey('active-context-box')), findsOneWidget);
      expect(
        find.text(g.regionNotes[Bioregion.borealAcadian]!),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('avoid-mistakes')), findsOneWidget);
      expect(find.text('Avoid These Mistakes'), findsOneWidget);
      expect(find.text(g.steps.first), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.byKey(const ValueKey('open-plant-id')), findsNothing);
    });

    testWidgets('foraging guide shows plants and wires the Plant ID button', (
      tester,
    ) async {
      bigScreen(tester);
      var opened = 0;
      final g = kFieldGuides.firstWhere(
        (g) => g.id == 'foraging_edible_plants',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: FieldManualDetailScreen(
            guide: g,
            bioregion: Bioregion.aridDesert,
            season: Season.summer,
            onOpenPlantId: () => opened++,
          ),
        ),
      );
      expect(find.byKey(const ValueKey('plant-Prickly pear')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('open-plant-id')));
      expect(opened, 1);
    });

    testWidgets('Hike menu no longer offers Field Manual', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HikeMenuSheet(
              isPro: true,
              onStart: () {},
              onSaved: () {},
              onUpgrade: () {},
            ),
          ),
        ),
      );
      expect(find.text('Field Manual'), findsNothing);
      expect(find.text('Saved Hikes'), findsOneWidget);
    });
  });
}
