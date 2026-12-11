import 'dart:typed_data';

import 'package:atlix/ballistics/pattern_engine.dart';
import 'package:atlix/blocs/profile_cubit.dart';
import 'package:atlix/blocs/shotgun_pattern_cubit.dart';
import 'package:atlix/models/calibration_record.dart';
import 'package:atlix/models/calibration_session.dart';
import 'package:atlix/models/shotgun_setup.dart';
import 'package:atlix/screens/profile_screen.dart';
import 'package:atlix/services/profile_service.dart';
import 'package:atlix/services/shotgun_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory calibration store keyed by profile id.
class _MemShotgunService extends ShotgunService {
  final records = <String, CalibrationRecord>{};
  final sessions = <String, List<CalibrationSession>>{};
  @override
  Future<void> saveCalibration(String id, CalibrationRecord r) async =>
      records[id] = r;
  @override
  Future<CalibrationRecord?> loadCalibration(String id) async => records[id];
  @override
  Future<void> deleteCalibration(String id) async {
    records.remove(id);
    sessions.remove(id);
  }

  @override
  Future<void> saveSession(String id, CalibrationSession s) async =>
      (sessions[id] ??= []).insert(0, s);
  @override
  Future<List<CalibrationSession>> loadSessions(String id) async =>
      sessions[id] ?? [];
}

ShotgunSetup _sg(String id, ChokeType choke) => ShotgunSetup(
  id: id,
  name: 'SG $id',
  gauge: Gauge.g12,
  barrelLengthInches: 28,
  chokeType: choke,
  loadName: '#6',
  shotCategory: ShotCategory.lead,
  shotSize: ShotSize.s6,
  pelletCount: 281,
  muzzleVelocityFps: 1330,
  wadType: WadType.plastic,
  ammoSpreadClass: AmmoSpreadClass.standard,
);

CalibrationSession _session(ShotgunSetup s, double mult) => CalibrationSession(
  distanceYards: 30,
  expectedPelletCount: 281,
  detectedPelletCount: 200,
  measuredSigmaInches: PatternEngine.modelSigmaInches(s, 30) * mult,
  measuredR50Inches: 0,
  measuredR75Inches: 0,
  pelletsIn10Circle: 0,
  pelletsIn20Circle: 0,
  poiOffsetXInches: 0.9,
  poiOffsetYInches: 0,
  clippingLikelihood: 0,
  sessionConfidence: 0.9,
  timestamp: DateTime(2026),
  pelletCoordinates: const [Offset(0, 0)],
);

void main() {
  group('ShotgunPatternCubit calibration flow', () {
    late _MemShotgunService svc;
    late ShotgunPatternCubit cubit;
    setUp(() {
      svc = _MemShotgunService();
      cubit = ShotgunPatternCubit(engine: PatternEngine(), service: svc);
    });
    tearDown(() => cubit.close());

    test(
      'accept from idle does not emit a coordinate-less PatternReady',
      () async {
        final a = _sg('a', ChokeType.modified);
        await cubit.acceptCalibration(
          session: _session(a, 1.2),
          setup: a,
          distanceYards: 30,
        );
        expect(cubit.state, isA<PatternIdle>());
        expect(svc.records['a']!.sigmaMultiplier, closeTo(1.2, 1e-9));
      },
    );

    test('accept restores the on-map pattern, re-predicted', () async {
      final a = _sg('a', ChokeType.modified);
      await cubit.predict(
        setup: a,
        distanceYards: 30,
        shooterLat: 1,
        shooterLon: 2,
        targetLat: 3,
        targetLon: 4,
        lineId: 'L1',
      );
      final before = (cubit.state as PatternReady).result;
      cubit.beginCalibration();
      cubit.emit(
        await cubit.buildCalibrationReady(
          session: _session(a, 1.2),
          setup: a,
          rectifiedImage: Uint8List(0),
        ),
      );
      await cubit.acceptCalibration(
        session: _session(a, 1.2),
        setup: a,
        distanceYards: 30,
      );
      final st = cubit.state as PatternReady;
      expect(st.lineId, 'L1');
      expect(st.shooterLat, 1);
      expect(st.result.isCalibrated, isTrue);
      expect(before.isCalibrated, isFalse);
      expect(st.result.r50Inches / before.r50Inches, closeTo(1.2, 1e-9));
    });

    test('cancel restores the previous pattern without saving', () async {
      final a = _sg('a', ChokeType.modified);
      await cubit.predict(setup: a, distanceYards: 30, lineId: 'L2');
      cubit.beginCalibration();
      cubit.emit(const CalibrationAnalyzing());
      await cubit.cancelCalibration();
      expect((cubit.state as PatternReady).lineId, 'L2');
      expect(svc.records, isEmpty);
    });

    test('profiles never see each other\'s calibration', () async {
      final a = _sg('a', ChokeType.modified);
      final b = _sg('b', ChokeType.modified);
      await cubit.acceptCalibration(
        session: _session(a, 0.8),
        setup: a,
        distanceYards: 30,
      );
      await cubit.predict(setup: b, distanceYards: 30);
      final rb = (cubit.state as PatternReady).result;
      expect(rb.isCalibrated, isFalse);
      await cubit.predict(setup: a, distanceYards: 30);
      final ra = (cubit.state as PatternReady).result;
      expect(ra.isCalibrated, isTrue);
      expect(ra.sigmaMultiplier, closeTo(0.8, 1e-9));
      // Angular POI: 0.9" at 30 yds → 1.2" at 40 yds.
      await cubit.predict(setup: a, distanceYards: 40);
      expect(
        (cubit.state as PatternReady).result.poiOffsetXInches,
        closeTo(1.2, 1e-9),
      );
    });

    test('effective-range σ comes from the profile\'s own record', () async {
      final a = _sg('a', ChokeType.modified);
      await cubit.acceptCalibration(
        session: _session(a, 1.3),
        setup: a,
        distanceYards: 30,
      );
      expect((await svc.loadCalibrationFor(a))!.sigmaMultiplier, 1.3);
      expect(await svc.loadCalibrationFor(_sg('b', ChokeType.full)), isNull);
    });
  });

  group('ProfileScreen calibration locking', () {
    Widget host(Widget child) => MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => ProfileCubit(ProfileService())),
        BlocProvider(
          create: (_) => ShotgunPatternCubit(
            engine: PatternEngine(),
            service: _MemShotgunService(),
          ),
        ),
      ],
      child: MaterialApp(home: child),
    );

    testWidgets('new shotgun profile cannot calibrate until saved', (
      tester,
    ) async {
      await tester.pumpWidget(host(const ProfileScreen()));
      await tester.tap(find.text('Shotgun'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('calibrate-button')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.text('Save this shotgun profile first to calibrate.'),
        findsOneWidget,
      );
      final btn = tester.widget<OutlinedButton>(
        find.byKey(const Key('calibrate-button')),
      );
      expect(btn.onPressed, isNull);
    });
  });
}
