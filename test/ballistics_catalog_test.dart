import 'dart:io';

import 'package:atlix/blocs/profile_cubit.dart';
import 'package:atlix/models/ballistics_catalog.dart';
import 'package:atlix/models/rifle_profile.dart';
import 'package:atlix/models/weapon_profile.dart';
import 'package:atlix/screens/profile_screen.dart';
import 'package:atlix/widgets/ballistics_preset_sheet.dart';
import 'package:atlix/services/profile_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

class _CaptureCubit extends ProfileCubit {
  _CaptureCubit() : super(ProfileService());
  WeaponProfile? added;
  @override
  Future<void> add(WeaponProfile profile) async => added = profile;
}

void main() {
  final catalog = BallisticsCatalog.parse(
    File('assets/ballistics/catalog.json').readAsStringSync(),
  );

  group('catalog data', () {
    test('parses with calibers, rifles and loads', () {
      expect(catalog.calibers.length, greaterThanOrEqualTo(50));
      expect(catalog.rifles.length, greaterThanOrEqualTo(30));
      expect(catalog.loads.length, greaterThanOrEqualTo(400));
    });

    test('ids are unique', () {
      for (final ids in [
        catalog.calibers.map((c) => c.id),
        catalog.rifles.map((r) => r.id),
        catalog.loads.map((l) => l.id),
      ]) {
        expect(ids.toSet().length, ids.length);
      }
    });

    test('every preset references a known caliber with sane values', () {
      final calIds = catalog.calibers.map((c) => c.id).toSet();
      for (final r in catalog.rifles) {
        expect(calIds, contains(r.caliberId), reason: r.id);
        expect(r.barrelLengthIn, inInclusiveRange(10, 34), reason: r.id);
        expect(r.twistRateIn, inInclusiveRange(5, 30), reason: r.id);
        expect(r.defaultSightHeightIn, inInclusiveRange(0.5, 3), reason: r.id);
        expect(r.sourceUrl, startsWith('https://'));
      }
      for (final l in catalog.loads) {
        expect(calIds, contains(l.caliberId), reason: l.id);
        expect(l.bulletWeightGr, inInclusiveRange(10, 600), reason: l.id);
        expect(l.muzzleVelocityFps, inInclusiveRange(700, 4500), reason: l.id);
        expect(l.bcG1, inExclusiveRange(0, 1.2), reason: l.id);
        if (l.bcG7 != null) {
          expect(l.bcG7!, inExclusiveRange(0, l.bcG1), reason: l.id);
        }
        expect(l.sourceUrl, startsWith('https://'));
      }
    });

    test('major hunting calibers have several factory loads', () {
      for (final id in [
        '243win',
        '65cm',
        '270win',
        '308win',
        '3006',
        '300wm',
      ]) {
        expect(
          catalog.searchLoads(caliberId: id).length,
          greaterThanOrEqualTo(4),
        );
      }
    });

    test('built-in caliber table matches the JSON catalog', () {
      expect(kCaliberTable.length, catalog.calibers.length);
      for (final c in catalog.calibers) {
        final b = CaliberSpec.byId(c.id)!;
        expect(b.name, c.name);
        expect(b.bulletDiameterIn, c.bulletDiameterIn);
        expect(b.defaultTwistIn, c.defaultTwistIn);
      }
    });
  });

  group('caliber resolution', () {
    test('every catalog caliber resolves its exact diameter and twist', () {
      for (final c in catalog.calibers) {
        expect(CaliberSpec.lookup(c.name)?.id, c.id, reason: c.name);
        expect(
          RifleProfile.bulletDiameterForCaliber(c.name),
          c.bulletDiameterIn,
        );
        expect(
          RifleProfile.defaultTwistRateForCaliber(c.name),
          c.defaultTwistIn,
        );
      }
    });

    test('no .308 fallback for non-.30 calibers', () {
      expect(RifleProfile.bulletDiameterForCaliber('.17 HMR'), 0.172);
      expect(RifleProfile.bulletDiameterForCaliber('.350 Legend'), 0.357);
      expect(RifleProfile.bulletDiameterForCaliber('.450 Bushmaster'), 0.452);
      expect(RifleProfile.bulletDiameterForCaliber('45-70 Government'), 0.458);
      expect(RifleProfile.bulletDiameterForCaliber('.25-06 Rem'), 0.257);
    });

    test('free-text variants resolve', () {
      expect(CaliberSpec.lookup('22-250')?.id, '22250');
      expect(CaliberSpec.lookup('.22 LR')?.id, '22lr');
      expect(CaliberSpec.lookup('300 WSM')?.id, '300wsm');
      expect(CaliberSpec.lookup('300 Win Mag')?.id, '300wm');
      expect(CaliberSpec.lookup('6.5 CM')?.id, '65cm');
      expect(CaliberSpec.lookup('7mm Rem Mag')?.id, '7rm');
      expect(CaliberSpec.lookup('.30-06 Sprg')?.id, '3006');
      expect(CaliberSpec.lookup('something odd'), isNull);
    });
  });

  group('search', () {
    test('rifle search by make/model and caliber filter', () {
      final tikka = catalog.searchRifles(query: 'tikka');
      expect(tikka, isNotEmpty);
      expect(tikka.every((r) => r.make == 'Tikka'), isTrue);
      final cm = catalog.searchRifles(caliberId: '65cm');
      expect(cm, isNotEmpty);
      expect(cm.every((r) => r.caliberId == '65cm'), isTrue);
    });

    test('ammo search filters by caliber and terms', () {
      final eldx = catalog.searchLoads(query: 'eld-x', caliberId: '65cm');
      expect(eldx, isNotEmpty);
      expect(eldx.every((l) => l.caliberId == '65cm'), isTrue);
      final f = catalog.searchLoads(query: 'federal 150', caliberId: '308win');
      expect(f, isNotEmpty);
      expect(
        f.every((l) => l.brand == 'Federal' && l.bulletWeightGr == 150),
        isTrue,
      );
      expect(catalog.searchLoads(query: 'zzzz'), isEmpty);
    });
  });

  group('ProfileScreen prefill', () {
    setUp(() => BallisticsCatalog.cached = catalog);
    tearDown(() => BallisticsCatalog.cached = null);

    Future<_CaptureCubit> pump(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final cubit = _CaptureCubit();
      await tester.pumpWidget(
        BlocProvider<ProfileCubit>.value(
          value: cubit,
          child: const MaterialApp(home: ProfileScreen()),
        ),
      );
      return cubit;
    }

    String fieldText(WidgetTester tester, String label) {
      final f = find.widgetWithText(TextFormField, label);
      return tester.widget<TextFormField>(f).controller!.text;
    }

    Future<void> edit(WidgetTester tester, String label, String v) async {
      await tester.enterText(find.widgetWithText(TextFormField, label), v);
      await tester.pump();
    }

    testWidgets('rifle preset prefills and every field stays editable', (
      tester,
    ) async {
      final cubit = await pump(tester);
      final rifle = catalog.rifles.firstWhere(
        (r) => r.id == 'tikka-t3x-lite-308',
      );
      await tester.tap(find.byKey(const Key('pick-rifle-preset')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('rifle-preset-search')),
        'tikka 308',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('rifle-preset-${rifle.id}')));
      await tester.pumpAndSettle();

      expect(find.text('.308 Win'), findsOneWidget);
      expect(find.byKey(const Key('caliber-diameter')), findsOneWidget);
      expect(find.textContaining('.308 in'), findsOneWidget);
      expect(fieldText(tester, 'Barrel length (in)'), '22.4');
      expect(fieldText(tester, 'Twist rate (1:X in)'), '10');
      expect(fieldText(tester, 'Sight height (in)'), '1.75');
      expect(fieldText(tester, 'Name'), contains('Tikka T3x Lite'));
      expect(find.byKey(const Key('prefill-note')), findsOneWidget);

      await edit(tester, 'Name', 'My Tikka');
      await edit(tester, 'Barrel length (in)', '20');
      await edit(tester, 'Twist rate (1:X in)', '11');
      await edit(tester, 'Sight height (in)', '1.9');
      await edit(tester, 'Zero distance (yds)', '200');
      await edit(tester, 'Click value (MOA)', '0.5');
      await edit(tester, 'Muzzle velocity (fps)', '2600');
      await edit(tester, 'Bullet weight (gr)', '165');
      await edit(tester, 'Ballistic coefficient', '0.45');
      await tester.tap(find.text('SAVE'));
      await tester.pumpAndSettle();

      final p = cubit.added as RifleProfile;
      expect(p.name, 'My Tikka');
      expect(p.caliber, '.308 Win');
      expect(p.caliberId, '308win');
      expect(p.bulletDiameterInches, 0.308);
      expect(p.barrelLengthInches, 20);
      expect(p.twistRateInches, 11);
      expect(p.sightHeightInches, 1.9);
      expect(p.zeroDistanceYards, 200);
      expect(p.clickValueMoa, 0.5);
      expect(p.muzzleVelocityFps, 2600);
      expect(p.bulletWeightGrains, 165);
      expect(p.ballisticCoefficient, 0.45);
    });

    testWidgets(
      'ammo preset prefills (filtered to caliber) and stays editable',
      (tester) async {
        final cubit = await pump(tester);
        final state = tester.state(find.byType(ProfileScreen)) as dynamic;
        state.applyCaliberPick(CaliberPick.catalog(CaliberSpec.byId('65cm')!));
        await tester.pump();
        final load = catalog.loads.firstWhere(
          (l) => l.id == 'hornady-65cm-143-eld-x-precision-hunter',
        );
        await tester.tap(find.byKey(const Key('pick-ammo-preset')));
        await tester.pumpAndSettle();
        // Starts filtered to the current caliber: no .308 loads listed.
        expect(find.textContaining('.308 Win ·'), findsNothing);
        await tester.enterText(
          find.byKey(const Key('ammo-preset-search')),
          'hornady 143',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('ammo-preset-${load.id}')));
        await tester.pumpAndSettle();

        expect(fieldText(tester, 'Bullet weight (gr)'), '143');
        expect(
          fieldText(tester, 'Muzzle velocity (fps)'),
          load.muzzleVelocityFps.toStringAsFixed(0),
        );
        // Blank new profile defaults to G1, so G1 BC is applied.
        expect(
          fieldText(tester, 'Ballistic coefficient'),
          load.bcG1.toString(),
        );
        expect(
          find.textContaining('All fields remain editable'),
          findsOneWidget,
        );

        await edit(tester, 'Name', 'My 6.5');
        await edit(tester, 'Barrel length (in)', '22');
        await edit(tester, 'Twist rate (1:X in)', '8');
        await edit(tester, 'Sight height (in)', '1.75');
        await edit(tester, 'Zero distance (yds)', '100');
        await edit(tester, 'Click value (MOA)', '0.25');
        await edit(tester, 'Muzzle velocity (fps)', '2650');
        await edit(tester, 'Ballistic coefficient', '0.61');
        await edit(tester, 'Bullet weight (gr)', '140');
        await tester.tap(find.text('SAVE'));
        await tester.pumpAndSettle();
        final p = cubit.added as RifleProfile;
        expect(p.caliber, '6.5 Creedmoor');
        expect(p.caliberId, '65cm');
        expect(p.bulletDiameterInches, 0.264);
        expect(p.muzzleVelocityFps, 2650);
        expect(p.ballisticCoefficient, 0.61);
        expect(p.bulletWeightGrains, 140);
        expect(p.dragModel, DragModel.g1);
      },
    );

    testWidgets('G7 BC is used only when published and G7 is selected', (
      tester,
    ) async {
      await pump(tester);
      final withG7 = catalog.loads.firstWhere((l) => l.bcG7 != null);
      await tester.ensureVisible(find.text('G7'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('G7'));
      await tester.pump();
      final state = tester.state(find.byType(ProfileScreen)) as dynamic;
      state.applyAmmoPreset(withG7);
      await tester.pump();
      expect(
        fieldText(tester, 'Ballistic coefficient'),
        withG7.bcG7.toString(),
      );
      expect(find.text(withG7.caliber!.name), findsOneWidget);

      final noG7 = catalog.loads.firstWhere((l) => l.bcG7 == null);
      state.applyAmmoPreset(noG7);
      await tester.pump();
      expect(fieldText(tester, 'Ballistic coefficient'), noG7.bcG1.toString());
    });
  });
}
