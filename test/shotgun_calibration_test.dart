import 'dart:io';
import 'dart:math';

import 'package:atlix/ballistics/calibration_math.dart';
import 'package:atlix/ballistics/pattern_engine.dart';
import 'package:atlix/ballistics/shotgun_ballistics.dart';
import 'package:atlix/blocs/profile_cubit.dart';
import 'package:atlix/models/calibration_record.dart';
import 'package:atlix/models/calibration_session.dart';
import 'package:atlix/models/shotgun_setup.dart';
import 'package:atlix/services/calibration_blender.dart';
import 'package:atlix/services/profile_service.dart';
import 'package:atlix/services/shotgun_service.dart';
import 'package:atlix/widgets/calibration_setup_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

ShotgunSetup _sg(ChokeType choke, {String? id, ShotSize size = ShotSize.s6}) =>
    ShotgunSetup(
      id: id,
      name: 'Test ${choke.label}',
      gauge: Gauge.g12,
      barrelLengthInches: 28,
      chokeType: choke,
      loadName: '#6 Lead',
      shotCategory: ShotCategory.lead,
      shotSize: size,
      pelletCount: size.isBuckshot ? 9 : 281,
      muzzleVelocityFps: 1330,
      wadType: WadType.plastic,
      ammoSpreadClass: AmmoSpreadClass.standard,
    );

/// Simulate one shot: circular Gaussian about [poi], keep only pellets that
/// land on the square sheet (the rest missed the paper).
List<Offset> _shoot(
  Random rng,
  int n,
  double sigma, {
  double sheet = 24,
  Offset poi = Offset.zero,
}) {
  final half = sheet / 2;
  final out = <Offset>[];
  for (var i = 0; i < n; i++) {
    final u1 = max(rng.nextDouble(), 1e-12);
    final u2 = rng.nextDouble();
    final r = sqrt(-2 * log(u1));
    final x = poi.dx + sigma * r * cos(2 * pi * u2);
    final y = poi.dy + sigma * r * sin(2 * pi * u2);
    if (x.abs() <= half && y.abs() <= half) out.add(Offset(x, y));
  }
  return out;
}

double _meanRecovered(
  ShotgunSetup setup,
  double d,
  double trueMult, {
  int trials = 40,
  int seed = 7,
  Offset poi = Offset.zero,
}) {
  final rng = Random(seed);
  final sigma = PatternEngine.modelSigmaInches(setup, d) * trueMult;
  var sum = 0.0;
  for (var t = 0; t < trials; t++) {
    final s = CalibrationSession.fromPellets(
      pellets: _shoot(rng, setup.pelletCount, sigma, poi: poi),
      expectedPelletCount: setup.pelletCount,
      sheetSizeInches: 24,
      distanceYards: d,
    );
    sum += CalibrationBlender.sessionMultiplier(s, setup);
  }
  return sum / trials;
}

const _chokes = [
  ChokeType.cylinder,
  ChokeType.improvedCylinder,
  ChokeType.modified,
  ChokeType.full,
  ChokeType.extraFull,
];

void main() {
  group('Calibration math (24" sheet, Monte Carlo)', () {
    for (final choke in _chokes) {
      for (final d in [20.0, 25.0, 30.0, 35.0, 40.0]) {
        test('${choke.label} @ ${d.toInt()} yds recovers 1.0×', () {
          final m = _meanRecovered(_sg(choke), d, 1.0);
          expect(m, closeTo(1.0, 0.06));
        });
      }
    }

    for (final choke in [
      ChokeType.cylinder,
      ChokeType.modified,
      ChokeType.full,
    ]) {
      for (final d in [20.0, 30.0, 40.0]) {
        test('${choke.label} @ ${d.toInt()} yds recovers 0.8× and 1.3×', () {
          expect(_meanRecovered(_sg(choke), d, 0.8), closeTo(0.8, 0.06));
          expect(_meanRecovered(_sg(choke), d, 1.3), closeTo(1.3, 0.08));
        });
      }
    }

    test('off-centre pattern still recovers σ and POI', () {
      final setup = _sg(ChokeType.modified);
      final rng = Random(3);
      final sigma = PatternEngine.modelSigmaInches(setup, 30);
      var mult = 0.0, px = 0.0, py = 0.0;
      const trials = 30;
      for (var t = 0; t < trials; t++) {
        final s = CalibrationSession.fromPellets(
          pellets: _shoot(rng, 281, sigma, poi: const Offset(2, -1.5)),
          expectedPelletCount: 281,
          sheetSizeInches: 24,
          distanceYards: 30,
        );
        mult += CalibrationBlender.sessionMultiplier(s, setup);
        px += s.poiOffsetXInches;
        py += s.poiOffsetYInches;
      }
      expect(mult / trials, closeTo(1.0, 0.06));
      expect(px / trials, closeTo(2.0, 0.5));
      expect(py / trials, closeTo(-1.5, 0.5));
    });

    test('old dual-ratio maths would have shrunk a textbook pattern', () {
      // Regression guard: a model-perfect pattern must NOT calibrate tighter.
      final m = _meanRecovered(_sg(ChokeType.cylinder), 40, 1.0);
      expect(m, greaterThan(0.94));
    });

    test('multiplier clamped to [0.5, 2.0]', () {
      expect(CalibrationMath.sigmaMultiplier(100, 10), 2.0);
      expect(CalibrationMath.sigmaMultiplier(1, 10), 0.5);
      expect(CalibrationMath.sigmaMultiplier(0, 10), 1.0);
    });

    test('wide pattern is not penalised for pellets off the sheet', () {
      final setup = _sg(ChokeType.cylinder);
      final rng = Random(11);
      final s = CalibrationSession.fromPellets(
        pellets: _shoot(rng, 281, PatternEngine.modelSigmaInches(setup, 40)),
        expectedPelletCount: 281,
        sheetSizeInches: 24,
        distanceYards: 40,
      );
      expect(s.detectedPelletCount, lessThan(150)); // most missed the paper
      expect(s.sessionConfidence, greaterThan(0.6));
    });

    test('erf matches known values', () {
      expect(CalibrationMath.erf(0), closeTo(0, 1e-7));
      expect(CalibrationMath.erf(1), closeTo(0.8427008, 1e-6));
      expect(CalibrationMath.erf(-0.5), closeTo(-0.5204999, 1e-6));
    });
  });

  group('Distance defaults & overflow warning', () {
    test('choke-smart defaults', () {
      double rec(ChokeType c) =>
          CalibrationMath.recommendedDistanceYards(_sg(c));
      expect(rec(ChokeType.cylinder), 25);
      expect(rec(ChokeType.skeet), 25);
      expect(rec(ChokeType.improvedCylinder), 25);
      expect(rec(ChokeType.modified), 30);
      expect(rec(ChokeType.improvedModified), 30);
      expect(rec(ChokeType.full), 35);
      expect(rec(ChokeType.extraFull), 40);
      expect(
        CalibrationMath.recommendedDistanceYards(
          _sg(ChokeType.cylinder, size: ShotSize.buck00),
        ),
        20,
      );
    });

    test('warns for cylinder at 40 yds on 24", not at its default', () {
      final s = _sg(ChokeType.cylinder);
      expect(overflowWarning(s, 40, 24), isNotNull);
      expect(overflowWarning(s, 25, 24), isNull);
      expect(overflowWarning(s, 40, 48), isNull);
    });
  });

  group('Angular POI & blending', () {
    final setup = _sg(ChokeType.modified, id: 'p1');

    CalibrationSession session(double d, double conf, double sigma) =>
        CalibrationSession(
          distanceYards: d,
          expectedPelletCount: 281,
          detectedPelletCount: 200,
          measuredSigmaInches: sigma,
          measuredR50Inches: 0,
          measuredR75Inches: 0,
          pelletsIn10Circle: 0,
          pelletsIn20Circle: 0,
          poiOffsetXInches: 1.0,
          poiOffsetYInches: -0.5,
          clippingLikelihood: 0,
          sessionConfidence: conf,
          timestamp: DateTime(2026),
          pelletCoordinates: const [],
        );

    test('POI stored per yard and scales with distance', () {
      final rec = CalibrationBlender.blend(
        session: session(20, 0.8, PatternEngine.modelSigmaInches(setup, 20)),
        setup: setup,
      );
      expect(rec.poiXInchesPerYard, closeTo(0.05, 1e-9));
      final r40 = PatternEngine().predict(
        setup: setup,
        distanceYards: 40,
        calibration: rec,
      );
      expect(r40.poiOffsetXInches, closeTo(2.0, 1e-9));
      expect(r40.poiOffsetYInches, closeTo(-1.0, 1e-9));
    });

    test('confidence-weighted blend; first photo not adopted at 100%', () {
      final model = PatternEngine.modelSigmaInches(setup, 30);
      final a = CalibrationBlender.blend(
        session: session(30, 0.2, model * 1.4),
        setup: setup,
      );
      final b = CalibrationBlender.blend(
        existing: a,
        session: session(30, 0.8, model * 1.0),
        setup: setup,
      );
      // (0.2·1.4 + 0.8·1.0) / 1.0 = 1.08
      expect(b.sigmaMultiplier, closeTo(1.08, 1e-6));
      expect(b.sampleCount, 2);
      expect(b.weightSum, closeTo(1.0, 1e-9));
      expect(b.aggregateConfidence, inInclusiveRange(0.0, 1.0));
      expect(b.aggregateConfidence, greaterThan(a.aggregateConfidence));
    });

    test('aggregate confidence stays bounded', () {
      CalibrationRecord? rec;
      for (var i = 0; i < 50; i++) {
        rec = CalibrationBlender.blend(
          existing: rec,
          session: session(30, 1.0, PatternEngine.modelSigmaInches(setup, 30)),
          setup: setup,
        );
      }
      expect(rec!.aggregateConfidence, lessThanOrEqualTo(1.0));
      expect(rec.sigmaMultiplier, closeTo(1.0, 1e-9));
    });

    test('stale record (different load) is replaced, not mixed', () {
      final model = PatternEngine.modelSigmaInches(setup, 30);
      final old = CalibrationBlender.blend(
        session: session(30, 1.0, model * 1.5),
        setup: setup,
      );
      final newLoad = setup.copyWith(chokeType: ChokeType.full);
      expect(old.isStaleFor(newLoad.calibrationFingerprint), isTrue);
      final fresh = CalibrationBlender.blend(
        existing: old,
        session: session(30, 1.0, PatternEngine.modelSigmaInches(newLoad, 30)),
        setup: newLoad,
      );
      expect(fresh.sampleCount, 1);
      expect(fresh.sigmaMultiplier, closeTo(1.0, 1e-9));
    });

    test('engine flags stale calibration', () {
      final rec = CalibrationBlender.blend(
        session: session(30, 1, PatternEngine.modelSigmaInches(setup, 30)),
        setup: setup,
      );
      final changed = setup.copyWith(shotSize: ShotSize.s4);
      expect(
        PatternEngine()
            .predict(setup: changed, distanceYards: 30, calibration: rec)
            .calibrationStale,
        isTrue,
      );
      expect(
        PatternEngine()
            .predict(setup: setup, distanceYards: 30, calibration: rec)
            .calibrationStale,
        isFalse,
      );
    });

    test('fingerprint ignores name, tracks choke/shot/load', () {
      expect(
        setup.copyWith(name: 'Renamed').calibrationFingerprint,
        setup.calibrationFingerprint,
      );
      for (final changed in [
        setup.copyWith(chokeType: ChokeType.full),
        setup.copyWith(shotSize: ShotSize.s4),
        setup.copyWith(pelletCount: 200),
        setup.copyWith(gauge: Gauge.g20),
        setup.copyWith(loadName: 'Other shell'),
      ]) {
        expect(
          changed.calibrationFingerprint,
          isNot(setup.calibrationFingerprint),
        );
      }
    });
  });

  group('Legacy records', () {
    test('v1 JSON deserialises without crashing and is never applied', () {
      final rec = CalibrationRecord.fromJson({
        'setupId': 'old',
        'diameterMultiplier': 0.55,
        'sigmaMultiplier': 0.9,
        'poiOffsetXInches': 1.0,
        'poiOffsetYInches': -2.0,
        'sampleCount': 2,
        'aggregateConfidence': 0.6,
      });
      expect(rec.isLegacy, isTrue);
      expect(rec.poiXInchesPerYard, closeTo(0.05, 1e-9));
      final setup = _sg(ChokeType.modified);
      final uncal = PatternEngine().predict(setup: setup, distanceYards: 30);
      final r = PatternEngine().predict(
        setup: setup,
        distanceYards: 30,
        calibration: rec,
      );
      expect(r.isCalibrated, isFalse);
      expect(r.r50Inches, uncal.r50Inches);
    });

    test('v2 round-trip', () {
      const rec = CalibrationRecord(
        setupId: 'x',
        sigmaMultiplier: 1.2,
        poiXInchesPerYard: 0.01,
        poiYInchesPerYard: 0.02,
        sampleCount: 3,
        weightSum: 2.1,
        aggregateConfidence: 0.88,
        calibrationDistanceYards: 30,
        fingerprint: 'fp',
      );
      expect(CalibrationRecord.fromJson(rec.toJson()), rec);
    });
  });

  group('Effective range uses calibration', () {
    test('tighter pattern extends, wider shortens', () {
      var anyDiffers = false;
      for (final t in GameTarget.values) {
        final s = _sg(ChokeType.modified).copyWith(gameTarget: t);
        final base = ShotgunBallistics.effectiveRangeYards(s);
        final tight = ShotgunBallistics.effectiveRangeYards(s, null, 0.8);
        final wide = ShotgunBallistics.effectiveRangeYards(s, null, 1.3);
        expect(tight, greaterThanOrEqualTo(base), reason: t.label);
        expect(wide, lessThanOrEqualTo(base), reason: t.label);
        expect(ShotgunBallistics.effectiveRangeYards(s, null, 1.0), base);
        if (tight > wide) anyDiffers = true;
      }
      expect(anyDiffers, isTrue);
    });
  });

  group('Profile scoping (Hive)', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('atlix_cal_');
      Hive.init(dir.path);
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    CalibrationRecord recFor(ShotgunSetup s, double mult) => CalibrationRecord(
      setupId: s.id,
      sigmaMultiplier: mult,
      sampleCount: 1,
      aggregateConfidence: 0.5,
      fingerprint: s.calibrationFingerprint,
    );

    test(
      'editing a non-active profile does not overwrite the active one',
      () async {
        final svc = ProfileService();
        final a = _sg(ChokeType.modified, id: 'a');
        final b = _sg(ChokeType.full, id: 'b');
        await svc.saveProfiles([a, b]);
        await svc.saveActiveIndex(0);
        await svc.saveProfile(b.copyWith(name: 'B edited'), index: 1);
        final list = await svc.loadProfiles();
        expect(list.map((p) => p.id), ['a', 'b']);
        expect(list[0].name, a.name);
        expect(list[1].name, 'B edited');
      },
    );

    test('two profiles keep separate calibrations', () async {
      final svc = ShotgunService();
      final a = _sg(ChokeType.modified, id: 'a');
      final b = _sg(ChokeType.modified, id: 'b');
      await svc.saveCalibration(a.id, recFor(a, 0.8));
      await svc.saveCalibration(b.id, recFor(b, 1.3));
      expect((await svc.loadCalibrationFor(a))!.sigmaMultiplier, 0.8);
      expect((await svc.loadCalibrationFor(b))!.sigmaMultiplier, 1.3);
    });

    test('deleting a profile deletes its calibration only', () async {
      final shotgunSvc = ShotgunService();
      final cubit = ProfileCubit(ProfileService(), shotgunService: shotgunSvc);
      final a = _sg(ChokeType.modified, id: 'a');
      final b = _sg(ChokeType.full, id: 'b');
      await ProfileService().saveProfiles([a, b]);
      await shotgunSvc.saveCalibration(a.id, recFor(a, 0.9));
      await shotgunSvc.saveCalibration(b.id, recFor(b, 1.1));
      await cubit.deleteAt(0);
      expect(await shotgunSvc.loadCalibration('a'), isNull);
      expect(await shotgunSvc.loadCalibration('b'), isNotNull);
      await cubit.close();
    });

    test('deleting a non-active profile keeps the active one active', () async {
      final cubit = ProfileCubit(ProfileService());
      final a = _sg(ChokeType.modified, id: 'a');
      final b = _sg(ChokeType.full, id: 'b');
      final c = _sg(ChokeType.cylinder, id: 'c');
      await ProfileService().saveProfiles([a, b, c]);
      await ProfileService().saveActiveIndex(2);
      await cubit.deleteAt(0);
      final st = cubit.state as ProfileLoaded;
      expect(st.profile.id, 'c');
      await cubit.close();
    });

    test('legacy record is rebuilt from stored sessions', () async {
      final svc = ShotgunService();
      final setup = _sg(ChokeType.modified, id: 'leg');
      final box = await Hive.openBox<String>('shotgun_calibrations');
      await box.put(
        'cal_leg',
        '{"setupId":"leg","diameterMultiplier":0.5,"sigmaMultiplier":0.9,'
            '"poiOffsetXInches":0,"poiOffsetYInches":0,"sampleCount":1,'
            '"aggregateConfidence":0.5}',
      );
      final pellets = _shoot(
        Random(5),
        281,
        PatternEngine.modelSigmaInches(setup, 20),
      );
      await svc.saveSession(
        'leg',
        CalibrationSession.fromPellets(
          pellets: pellets,
          expectedPelletCount: 281,
          sheetSizeInches: 24,
          distanceYards: 20,
        ),
      );
      final rec = await svc.loadCalibrationFor(setup);
      expect(rec, isNotNull);
      expect(rec!.isLegacy, isFalse);
      expect(rec.sigmaMultiplier, closeTo(1.0, 0.15));
      expect(rec.fingerprint, setup.calibrationFingerprint);
    });

    test('corrupt record returns null instead of throwing', () async {
      final box = await Hive.openBox<String>('shotgun_calibrations');
      await box.put('cal_bad', 'not json');
      expect(await ShotgunService().loadCalibration('bad'), isNull);
    });
  });

  group('Calibration setup sheet', () {
    testWidgets('defaults to choke distance and warns when too far', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CalibrationSetupSheet(setup: _sg(ChokeType.cylinder)),
          ),
        ),
      );
      expect(find.text('25 yds'), findsOneWidget);
      expect(
        find.byKey(const Key('calibration-overflow-warning')),
        findsNothing,
      );
      await tester.tap(find.text('50'));
      await tester.pump();
      expect(find.text('50 yds'), findsOneWidget);
      expect(
        find.byKey(const Key('calibration-overflow-warning')),
        findsOneWidget,
      );
    });
  });
}
