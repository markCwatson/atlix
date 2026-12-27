import 'dart:convert';
import 'dart:io';

import 'package:atlix/blocs/profile_cubit.dart';
import 'package:atlix/models/ballistics_catalog.dart';
import 'package:atlix/models/rifle_profile.dart';
import 'package:atlix/models/weapon_profile.dart';
import 'package:atlix/screens/profile_screen.dart';
import 'package:atlix/services/profile_service.dart';
import 'package:atlix/widgets/ballistics_preset_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

class _CaptureCubit extends ProfileCubit {
  _CaptureCubit() : super(ProfileService());
  WeaponProfile? added;
  WeaponProfile? saved;
  @override
  Future<void> add(WeaponProfile profile) async => added = profile;
  @override
  Future<void> save(WeaponProfile profile, {int? index}) async =>
      saved = profile;
}

/// Calibres that are in the catalog for diameter/twist but have no
/// manufacturer load we could verify online (Winchester publishes .17 WSM
/// ballistics only through a JS calculator).
const _noVerifiedLoads = {'17wsm'};

RifleProfile _base({
  String caliber = '.308 Win',
  String? caliberId,
  double? customDiameter,
}) => RifleProfile(
  name: 'Test',
  caliber: caliber,
  caliberId: caliberId,
  customBulletDiameterInches: customDiameter,
  barrelLengthInches: 22,
  twistRateInches: 10,
  sightHeightInches: 1.75,
  zeroDistanceYards: 100,
  clickValueMoa: 0.25,
  muzzleVelocityFps: 3000,
  bulletWeightGrains: 55,
  ballisticCoefficient: 0.25,
  dragModel: DragModel.g1,
);

void main() {
  final catalog = BallisticsCatalog.parse(
    File('assets/ballistics/catalog.json').readAsStringSync(),
  );

  group('expanded catalog', () {
    test('Mark\'s cartridges are present with SAAMI diameters', () {
      const expected = {
        '243win': 0.243,
        '22250': 0.224,
        '204ruger': 0.204,
        '22wmr': 0.224,
        '17hmr': 0.172,
        '17wsm': 0.172,
        '17mach2': 0.172,
      };
      expected.forEach((id, d) {
        expect(CaliberSpec.byId(id)?.bulletDiameterIn, d, reason: id);
      });
      expect(CaliberSpec.lookup('22 Mag')?.id, '22wmr');
      expect(CaliberSpec.lookup('.22 WMR')?.id, '22wmr');
      expect(CaliberSpec.lookup('17 WSM')?.id, '17wsm');
      expect(CaliberSpec.lookup('.204 Ruger')?.id, '204ruger');
      expect(CaliberSpec.lookup('22-250')?.id, '22250');
      expect(CaliberSpec.lookup('.222 Rem')?.id, '222rem');
      expect(CaliberSpec.lookup('6.5x55 Swede')?.id, '65x55');
    });

    test('every calibre has a sane diameter, twist, category and no dupes', () {
      final names = catalog.calibers.map((c) => c.name.toLowerCase());
      expect(names.toSet().length, names.length);
      for (final c in catalog.calibers) {
        expect(
          c.bulletDiameterIn,
          inInclusiveRange(0.170, 0.750),
          reason: c.id,
        );
        expect(c.defaultTwistIn, inInclusiveRange(5, 40), reason: c.id);
        expect(kCaliberCategoryOrder, contains(c.category), reason: c.id);
        expect(c.aliases, isNotEmpty, reason: c.id);
      }
    });

    test('every calibre (except listed) has verified factory loads', () {
      for (final c in catalog.calibers) {
        if (_noVerifiedLoads.contains(c.id)) continue;
        expect(catalog.searchLoads(caliberId: c.id), isNotEmpty, reason: c.id);
      }
      for (final l in catalog.loads) {
        expect(l.source, contains('published product data'), reason: l.id);
        expect(
          l.sourceUrl,
          anyOf(
            startsWith('https://www.hornady.com/'),
            startsWith('https://www.federalpremium.com/'),
          ),
          reason: l.id,
        );
      }
    });

    test('rifle presets reference catalog calibres with real twist', () {
      for (final r in catalog.rifles) {
        final c = CaliberSpec.byId(r.caliberId);
        expect(c, isNotNull, reason: r.id);
        expect(r.barrelLengthIn, inInclusiveRange(16, 28), reason: r.id);
        expect(r.twistRateIn, inInclusiveRange(7, 20), reason: r.id);
      }
      // A rimfire gun on a rimfire round, a varminter on a varmint round.
      expect(catalog.rifles.any((r) => r.caliberId == '22wmr'), isTrue);
      expect(catalog.rifles.any((r) => r.caliberId == '17hmr'), isTrue);
      expect(catalog.rifles.any((r) => r.caliberId == '204ruger'), isTrue);
      expect(catalog.rifles.any((r) => r.caliberId == '243win'), isTrue);
    });
  });

  group('alias edge cases', () {
    test('wildcats and look-alikes do not borrow another diameter', () {
      expect(CaliberSpec.lookup('6.5-300 Wby'), isNull);
      expect(CaliberSpec.lookup('6.5-300 Weatherby'), isNull);
      expect(CaliberSpec.lookup('.303 Savage'), isNull);
      expect(RifleProfile.bulletDiameterForCaliber('6.5-300 Wby'), 0.264);
      expect(CaliberSpec.lookup('270 Weatherby'), isNull);
    });
    test('real names still resolve', () {
      expect(CaliberSpec.lookup('.303 British')?.id, '303brit');
      expect(CaliberSpec.lookup('303')?.id, '303brit');
      expect(CaliberSpec.lookup('.300 Wby Mag')?.id, '300wby');
      expect(CaliberSpec.lookup('300 Weatherby Magnum')?.id, '300wby');
      expect(CaliberSpec.lookup('Hornady 6.5 CM')?.id, '65cm');
      expect(CaliberSpec.lookup('270')?.id, '270win');
      expect(CaliberSpec.lookup('.270')?.id, '270win');
      expect(CaliberSpec.lookup('270 WSM')?.id, '270wsm');
      expect(CaliberSpec.lookup('280')?.id, '280rem');
      expect(CaliberSpec.lookup('280 AI')?.id, '280ai');
      expect(CaliberSpec.lookup('243 Win')?.id, '243win');
      expect(CaliberSpec.lookup('45-70 Government')?.id, '4570');
    });
  });

  group('rifle preset sources', () {
    test('every preset links a product/spec page with an honest note', () {
      const makers = [
        'ruger.com',
        'savagearms.com',
        'czgunsusa.com',
        'tikka.fi',
        'browning.com',
        'henryusa.com',
        'marlinfirearms.com',
        'winchesterguns.com',
        'weatherby.com',
        'sako.global',
        'mossberg.com',
        'christensenarms.com',
        'bergara.online',
        'remarms.com',
      ];
      for (final r in catalog.rifles) {
        final u = Uri.parse(r.sourceUrl);
        expect(u.path.length, greaterThan(1), reason: '${r.id} homepage');
        final isMaker = makers.any((m) => u.host.endsWith(m));
        if (!isMaker) {
          expect(r.sourceNote, startsWith('Retailer listing'), reason: r.id);
        }
      }
      final ranch = catalog.rifles.firstWhere(
        (r) => r.id == 'ruger-american-ranch-762x39',
      );
      expect(ranch.model, contains('46921'));
      expect(ranch.barrelLengthIn, 16.1);
      expect(ranch.twistRateIn, 9.5);
      expect(ranch.sourceUrl, endsWith('specSheets/46921.html'));
    });
  });

  group('custom diameter validation', () {
    test('accepts a comma decimal (fr-CA keyboards)', () {
      expect(RifleProfile.validateCustomBulletDiameter('0,243'), isNull);
      expect(RifleProfile.parseBulletDiameter('0,243'), 0.243);
      expect(RifleProfile.parseBulletDiameter(' .224 '), 0.224);
      expect(RifleProfile.parseBulletDiameter('abc'), isNull);
      expect(RifleProfile.validateCustomBulletDiameter('0,9'), isNotNull);
    });

    test('rejects empty, non-numeric and out-of-range', () {
      for (final bad in [
        '',
        '  ',
        'abc',
        '.22 cal',
        '0.1',
        '0.169',
        '0.8',
        '22',
        '-0.3',
      ]) {
        expect(
          RifleProfile.validateCustomBulletDiameter(bad),
          isNotNull,
          reason: bad,
        );
      }
    });
    test('accepts valid diameters', () {
      for (final ok in ['0.170', '0.172', '.224', '0.308', '0.750']) {
        expect(
          RifleProfile.validateCustomBulletDiameter(ok),
          isNull,
          reason: ok,
        );
      }
    });
  });

  group('diameter resolution and legacy migration', () {
    test('catalog id drives diameter and twist default', () {
      final p = _base(caliber: '.204 Ruger', caliberId: '204ruger');
      expect(p.bulletDiameterInches, 0.204);
      expect(p.hasValidatedDiameter, isTrue);
    });

    test('custom diameter is used for a custom calibre', () {
      final p = _base(caliber: '.20 Tactical', customDiameter: 0.204);
      expect(p.caliberSpec, isNull);
      expect(p.bulletDiameterInches, 0.204);
      expect(p.hasValidatedDiameter, isTrue);
    });

    test('legacy JSON with only a calibre string migrates to a catalog id', () {
      final legacy = _base(caliber: '243 Winchester').toJson()
        ..remove('caliberId')
        ..remove('customBulletDiameterInches')
        ..remove('bulletDiameterInches');
      final p = RifleProfile.fromJson(
        jsonDecode(jsonEncode(legacy)) as Map<String, dynamic>,
      );
      expect(p.caliberId, '243win');
      expect(p.caliber, '243 Winchester');
      expect(p.bulletDiameterInches, 0.243);
    });

    test('unknown legacy text keeps the old estimate (not validated)', () {
      final legacy = _base(caliber: 'my wildcat').toJson()
        ..remove('caliberId')
        ..remove('customBulletDiameterInches');
      final p = RifleProfile.fromJson(legacy);
      expect(p.caliberId, isNull);
      expect(p.hasValidatedDiameter, isFalse);
      expect(
        p.bulletDiameterInches,
        RifleProfile.bulletDiameterForCaliber('my wildcat'),
      );
    });

    test('round-trips caliberId and custom diameter', () {
      final a = _base(caliber: '.20 Tactical', customDiameter: 0.204);
      final b = RifleProfile.fromJson(a.toJson());
      expect(b, a);
      final c = _base(caliber: '.22 WMR', caliberId: '22wmr');
      expect(RifleProfile.fromJson(c.toJson()), c);
    });

    test('diameter feeds Miller stability and spin drift', () {
      final small = _base(caliber: 'x', customDiameter: 0.204);
      final big = _base(caliber: 'x', customDiameter: 0.308);
      expect(small.gyroscopicStability, isNot(big.gyroscopicStability));
      expect(small.spinDriftInches(1.0), isNot(big.spinDriftInches(1.0)));
      expect(
        small.sectionalDensity,
        closeTo(55 / 7000 / (0.204 * 0.204), 1e-9),
      );
    });
  });

  group('ProfileScreen calibre picker', () {
    setUp(() => BallisticsCatalog.cached = catalog);
    tearDown(() => BallisticsCatalog.cached = null);

    Future<_CaptureCubit> pump(
      WidgetTester tester, {
      WeaponProfile? edit,
    }) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final cubit = _CaptureCubit();
      await tester.pumpWidget(
        BlocProvider<ProfileCubit>.value(
          value: cubit,
          child: MaterialApp(home: ProfileScreen(editProfile: edit)),
        ),
      );
      return cubit;
    }

    testWidgets('new rifle profile starts blank with no Tikka prefill', (
      tester,
    ) async {
      final cubit = await pump(tester);
      expect(find.textContaining('Tikka'), findsNothing);
      expect(find.text('Pick a calibre'), findsOneWidget);
      for (final label in [
        'Name',
        'Barrel length (in)',
        'Twist rate (1:X in)',
        'Sight height (in)',
        'Zero distance (yds)',
        'Click value (MOA)',
        'Muzzle velocity (fps)',
        'Bullet weight (gr)',
        'Ballistic coefficient',
      ]) {
        final f = tester.widget<TextFormField>(
          find.widgetWithText(TextFormField, label),
        );
        expect(f.controller!.text, isEmpty, reason: label);
      }
      await tester.tap(find.text('SAVE'));
      await tester.pumpAndSettle();
      expect(cubit.added, isNull);
    });

    Future<void> fillRequiredRifleFields(WidgetTester tester) async {
      final values = {
        'Name': 'Test Rifle',
        'Barrel length (in)': '22',
        'Twist rate (1:X in)': '10',
        'Sight height (in)': '1.75',
        'Zero distance (yds)': '100',
        'Click value (MOA)': '0.25',
        'Muzzle velocity (fps)': '3000',
        'Bullet weight (gr)': '55',
        'Ballistic coefficient': '0.25',
      };
      for (final e in values.entries) {
        await tester.enterText(
          find.widgetWithText(TextFormField, e.key),
          e.value,
        );
      }
    }

    testWidgets('no free-text calibre field; picking sets name + diameter', (
      tester,
    ) async {
      final cubit = await pump(tester);
      await fillRequiredRifleFields(tester);
      expect(find.widgetWithText(TextFormField, 'Caliber'), findsNothing);
      await tester.tap(find.byKey(const Key('caliber-picker')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('caliber-search')), '204');
      await tester.pumpAndSettle();
      expect(find.textContaining('.204 in · 5.18 mm'), findsOneWidget);
      await tester.tap(find.byKey(const Key('caliber-option-204ruger')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('caliber-diameter')), findsOneWidget);
      expect(find.textContaining('.204 in'), findsOneWidget);
      await tester.tap(find.text('SAVE'));
      await tester.pumpAndSettle();
      final p = cubit.added as RifleProfile;
      expect(p.caliber, '.204 Ruger');
      expect(p.caliberId, '204ruger');
      expect(p.bulletDiameterInches, 0.204);
    });

    testWidgets('rifle preset chamberings are listed first in the picker', (
      tester,
    ) async {
      await pump(tester);
      final state = tester.state(find.byType(ProfileScreen)) as dynamic;
      final preset = catalog.rifles.firstWhere(
        (r) => r.id == 'tikka-t3x-lite-243',
      );
      state.applyRiflePreset(preset, catalog: catalog);
      await tester.pump();
      expect(find.text('.243 Win'), findsOneWidget);
      await tester.tap(find.byKey(const Key('caliber-picker')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('CHAMBERED IN TIKKA T3X LITE'),
        findsOneWidget,
      );
      // T3x Lite presets: .308, .223 and .243 are offered first.
      final y243 = tester
          .getTopLeft(find.byKey(const Key('caliber-option-243win')))
          .dy;
      final y308 = tester
          .getTopLeft(find.byKey(const Key('caliber-option-308win')))
          .dy;
      final y22lr = tester
          .getTopLeft(find.byKey(const Key('caliber-option-22lr')))
          .dy;
      expect(y243, lessThan(y22lr));
      expect(y308, lessThan(y22lr));
    });

    testWidgets('custom calibre requires a name and a valid diameter', (
      tester,
    ) async {
      final cubit = await pump(tester);
      await fillRequiredRifleFields(tester);
      await tester.tap(find.byKey(const Key('caliber-picker')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('caliber-option-custom')),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.byKey(const Key('caliber-option-custom')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('SAVE'));
      await tester.pumpAndSettle();
      expect(cubit.added, isNull);
      expect(find.text('Bullet diameter is required'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Custom caliber name'),
        '.20 Tactical',
      );
      await tester.enterText(find.byKey(const Key('custom-diameter')), '0.9');
      await tester.tap(find.text('SAVE'));
      await tester.pumpAndSettle();
      expect(cubit.added, isNull);
      expect(find.textContaining('Must be between'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('custom-diameter')), 'abc');
      await tester.tap(find.text('SAVE'));
      await tester.pumpAndSettle();
      expect(cubit.added, isNull);

      await tester.enterText(find.byKey(const Key('custom-diameter')), '0.204');
      await tester.tap(find.text('SAVE'));
      await tester.pumpAndSettle();
      final p = cubit.added as RifleProfile;
      expect(p.caliber, '.20 Tactical');
      expect(p.caliberId, isNull);
      expect(p.customBulletDiameterInches, 0.204);
      expect(p.bulletDiameterInches, 0.204);
    });

    testWidgets('legacy profile with known text opens on the catalog calibre', (
      tester,
    ) async {
      final cubit = await pump(
        tester,
        edit: _base(caliber: '22-250 Remington'),
      );
      expect(find.text('.22-250 Rem'), findsOneWidget);
      await tester.tap(find.text('SAVE'));
      await tester.pumpAndSettle();
      final p = cubit.saved as RifleProfile;
      expect(p.caliberId, '22250');
      expect(p.caliber, '.22-250 Rem');
    });

    testWidgets(
      'legacy unknown text opens as custom with an estimate to confirm',
      (tester) async {
        await pump(tester, edit: _base(caliber: 'my wildcat'));
        expect(find.text('Custom calibre'), findsOneWidget);
        expect(
          find.textContaining('Estimated from your old calibre text'),
          findsOneWidget,
        );
      },
    );
    testWidgets('switching calibre shows a hint to pick matching ammo', (
      tester,
    ) async {
      await pump(
        tester,
        edit: _base(caliber: '.308 Win', caliberId: '308win'),
      );
      expect(find.byKey(const Key('ammo-caliber-hint')), findsNothing);
      final state = tester.state(find.byType(ProfileScreen)) as dynamic;
      state.applyCaliberPick(CaliberPick.catalog(CaliberSpec.byId('22wmr')!));
      await tester.pump();
      expect(find.byKey(const Key('ammo-caliber-hint')), findsOneWidget);
      expect(
        find.textContaining('Ammo below was set for .308 Win'),
        findsOneWidget,
      );
      // Picking a load for the new calibre clears the hint.
      final load = catalog.searchLoads(caliberId: '22wmr').first;
      state.applyAmmoPreset(load);
      await tester.pump();
      expect(find.byKey(const Key('ammo-caliber-hint')), findsNothing);
      // So does editing the ammo by hand after another switch.
      state.applyCaliberPick(CaliberPick.catalog(CaliberSpec.byId('17hmr')!));
      await tester.pump();
      expect(find.byKey(const Key('ammo-caliber-hint')), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Bullet weight (gr)'),
        '17',
      );
      await tester.pump();
      expect(find.byKey(const Key('ammo-caliber-hint')), findsNothing);
      // Switching back to the original calibre needs no hint.
      state.applyCaliberPick(CaliberPick.catalog(CaliberSpec.byId('17hmr')!));
      await tester.pump();
      expect(find.byKey(const Key('ammo-caliber-hint')), findsNothing);
    });

    testWidgets('custom diameter with a comma decimal saves', (tester) async {
      final cubit = await pump(tester);
      await fillRequiredRifleFields(tester);
      final state = tester.state(find.byType(ProfileScreen)) as dynamic;
      state.applyCaliberPick(const CaliberPick.custom());
      await tester.pump();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Custom caliber name'),
        '6.5-300 Wby',
      );
      await tester.enterText(find.byKey(const Key('custom-diameter')), '0,264');
      await tester.tap(find.text('SAVE'));
      await tester.pumpAndSettle();
      final p = cubit.added as RifleProfile;
      expect(p.customBulletDiameterInches, 0.264);
      expect(p.bulletDiameterInches, 0.264);
    });
  });
}
