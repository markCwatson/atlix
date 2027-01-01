import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:atlix/models/hunting_spot.dart';
import 'package:atlix/models/poi.dart';
import 'package:atlix/services/gpx/gpx_route_service.dart';
import 'package:atlix/services/hunting_spot_service.dart';
import 'package:atlix/services/poi_service.dart';
import 'package:hive/hive.dart';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/ballistics/pattern_engine.dart';
import 'package:atlix/ballistics/standalone_calculator.dart';
import 'package:atlix/blocs/profile_cubit.dart';
import 'package:atlix/blocs/shotgun_pattern_cubit.dart';
import 'package:atlix/blocs/subscription_cubit.dart';
import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/models/rifle_profile.dart';
import 'package:atlix/screens/ballistic_calculator_screen.dart';
import 'package:atlix/services/profile_service.dart';
import 'package:atlix/services/shotgun_service.dart';
import 'package:atlix/services/subscription_service.dart';
import 'package:atlix/services/units.dart';
import 'package:atlix/services/units_service.dart';

class _TestProfileCubit extends ProfileCubit {
  _TestProfileCubit(ProfileState initial) : super(ProfileService()) {
    emit(initial);
  }
}

class _TestUnitsCubit extends UnitsCubit {
  _TestUnitsCubit(Units initial) : super(UnitsService(), countryCode: 'US') {
    emit(initial);
  }
}

class _TestSubscriptionCubit extends SubscriptionCubit {
  _TestSubscriptionCubit({bool isPro = false}) : super(SubscriptionService()) {
    emit(isPro ? const SubscriptionPro() : const SubscriptionFree());
  }
}

class _TestShotgunPatternCubit extends ShotgunPatternCubit {
  _TestShotgunPatternCubit()
    : super(engine: PatternEngine(), service: ShotgunService());
}

void main() {
  final now = DateTime.utc(2026, 10, 1);
  final rifle = RifleProfile.default308();
  late Directory dir;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('atlix_calc_direct_');
    Hive.init(dir.path);
    for (final name in [
      HuntingSpotService.boxName,
      'poi_pins',
      GpxRouteService.boxName,
    ]) {
      await Hive.openBox<String>(name, bytes: Uint8List(0));
    }
    for (final id in ['nico', 'other']) {
      await PoiService().save(
        Poi(
          id: id,
          typeId: 'tree_stand',
          name: id == 'nico' ? 'Nico' : 'Other stand',
          latitude: 44.65,
          longitude: -63.57,
          timestamp: now,
        ),
      );
      await HuntingSpotService.instance.save(
        HuntingSpot(
          id: 'spot_${id}',
          standPoiId: id,
          linkedPoiIds: const ['cam'],
          createdAt: now,
          updatedAt: now,
        ),
      );
    }
  });

  tearDown(() async {
    await Hive.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  HuntingSpot? spot(String id) {
    final raw = Hive.box<String>(HuntingSpotService.boxName).get('spot_${id}');
    return raw == null
        ? null
        : HuntingSpot.fromJson(
            (jsonDecode(raw) as Map).cast<String, dynamic>(),
          );
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> openCalculator(
    WidgetTester tester, {
    String? directId,
  }) async {
    tester.view.physicalSize = const Size(1000, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ProfileCubit>.value(
            value: _TestProfileCubit(ProfileLoaded(rifle, profiles: [rifle])),
          ),
          BlocProvider<UnitsCubit>.value(
            value: _TestUnitsCubit(Units.imperial),
          ),
          BlocProvider<SubscriptionCubit>.value(value: _TestSubscriptionCubit()),
          BlocProvider<ShotgunPatternCubit>.value(
            value: _TestShotgunPatternCubit(),
          ),
        ],
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                key: const ValueKey('open-calculator'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => BallisticCalculatorScreen(
                      initialInput: const BallisticCalcInput(
                        distanceYards: 350,
                      ),
                      directSaveSpotId: directId,
                      directSaveSpotName: directId == null ? null : 'Nico',
                      directSaveShooterLat: directId == null ? null : 44.65,
                      directSaveShooterLon: directId == null ? null : -63.57,
                    ),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open-calculator')));
    await settle(tester);
    final save = find.byKey(const Key('ballistic-calc-save-to-spot'));
    await tester.ensureVisible(save);
    await tester.pump();
  }

  Future<void> tapSave(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('ballistic-calc-save-to-spot')));
    await settle(tester);
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    // Close boxes inside the test as well, alternating real and fake time.
    var closed = false;
    unawaited(Hive.close().then((_) => closed = true));
    for (var i = 0; i < 20 && !closed; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
  }

  testWidgets('calculator saves directly to the card spot with the stand as shooter', (
    tester,
  ) async {
    await openCalculator(tester, directId: 'spot_nico');
    expect(find.text('Save to Nico'), findsOneWidget);
    await tapSave(tester);

    expect(find.byKey(const ValueKey('pick-spot-spot_nico')), findsNothing);
    expect(find.byKey(const ValueKey('pick-spot-spot_other')), findsNothing);
    final field = find.byKey(const ValueKey('save-to-spot-label-field'));
    expect(field, findsOneWidget);
    await tester.enterText(field, 'Across the brook');
    await tester.tap(find.byKey(const ValueKey('save-to-spot-confirm')));
    await settle(tester);

    expect(tester.takeException(), isNull);
    final saved = spot('nico')!;
    expect(saved.ballisticSolutions, hasLength(1));
    final shot = saved.ballisticSolutions.single;
    expect(shot.label, 'Across the brook');
    expect(shot.rifleName, rifle.name);
    expect(shot.profileId, rifle.id);
    expect(shot.rangeYards, 350);
    expect(shot.shooterLat, 44.65);
    expect(shot.shooterLon, -63.57);
    expect(shot.targetLat, isNull);
    expect(shot.targetLon, isNull);
    expect(shot.hasMapCoordinates, isFalse);
    expect(saved.linkedPoiIds, ['cam']);
    expect(saved.updatedAt.isAfter(now), isTrue);
    expect(spot('other')!.ballisticSolutions, isEmpty);
    expect(spot('other')!.updatedAt.isAtSameMomentAs(now), isTrue);
    expect(find.byType(BallisticCalculatorScreen), findsNothing);
    expect(find.byKey(const ValueKey('open-calculator')), findsOneWidget);
    await finish(tester);
  });

  testWidgets('cancelling the direct save label stores nothing and stays in calculator', (
    tester,
  ) async {
    await openCalculator(tester, directId: 'spot_nico');
    await tapSave(tester);
    final dialog = find.byType(AlertDialog);
    expect(dialog, findsOneWidget);
    await tester.tap(
      find.descendant(of: dialog, matching: find.text('Cancel')),
    );
    await settle(tester);

    expect(spot('nico')!.ballisticSolutions, isEmpty);
    expect(spot('nico')!.updatedAt.isAtSameMomentAs(now), isTrue);
    expect(find.byType(BallisticCalculatorScreen), findsOneWidget);
    await finish(tester);
  });

  testWidgets('normal calculator still asks which hunting spot to save to', (
    tester,
  ) async {
    await openCalculator(tester);
    await tapSave(tester);
    expect(find.byKey(const ValueKey('pick-spot-spot_nico')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pick-spot-spot_other')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('save-to-spot-confirm')));
    await settle(tester);

    expect(tester.takeException(), isNull);
    expect(spot('nico')!.ballisticSolutions, isEmpty);
    final shot = spot('other')!.ballisticSolutions.single;
    expect(shot.shooterLat, isNull);
    expect(shot.shooterLon, isNull);
    expect(find.byType(BallisticCalculatorScreen), findsOneWidget);
    await finish(tester);
  });

  testWidgets('direct save to a deleted spot does not recreate it', (
    tester,
  ) async {
    await tester.runAsync(
      () => HuntingSpotService.instance.delete('spot_nico'),
    );
    await openCalculator(tester, directId: 'spot_nico');
    await tapSave(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('This hunting spot no longer exists.'), findsOneWidget);
    expect(spot('nico'), isNull);
    expect(spot('other')!.ballisticSolutions, isEmpty);
    expect(find.byType(BallisticCalculatorScreen), findsOneWidget);
    await finish(tester);
  });
}
