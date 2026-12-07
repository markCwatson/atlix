import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/ballistics/shotgun_ballistics.dart';
import 'package:atlix/models/shotgun_setup.dart';

void main() {
  group('Shotgun Pellet Density and Mass', () {
    test('Correct pellet densities: lead 11.34, steel 7.86, bismuth 9.6, TSS 18.0', () {
      expect(ShotCategory.lead.densityGcc, 11.34);
      expect(ShotCategory.steel.densityGcc, 7.86);
      expect(ShotCategory.bismuth.densityGcc, 9.60);
      expect(ShotCategory.tss.densityGcc, 18.00);
    });

    test('#4 steel mass is approximately 2.29 grains', () {
      final setup = ShotgunSetup(
        name: '#4 Steel Test',
        gauge: Gauge.g12,
        barrelLengthInches: 28,
        chokeType: ChokeType.modified,
        loadName: 'Steel #4',
        shotCategory: ShotCategory.steel,
        shotSize: ShotSize.s4,
        pelletCount: 200,
        muzzleVelocityFps: 1330,
        wadType: WadType.plastic,
        ammoSpreadClass: AmmoSpreadClass.standard,
        gameTarget: GameTarget.duck,
      );
      final massGr = ShotgunBallistics.pelletMassGrains(setup);
      expect(massGr, closeTo(2.29, 0.05));
    });

    test('#7.5 lead mass is approximately 1.29 grains', () {
      final setup = ShotgunSetup(
        name: '#7.5 Lead Test',
        gauge: Gauge.g12,
        barrelLengthInches: 28,
        chokeType: ChokeType.modified,
        loadName: 'Lead #7.5',
        shotCategory: ShotCategory.lead,
        shotSize: ShotSize.s7h,
        pelletCount: 350,
        muzzleVelocityFps: 1200,
        wadType: WadType.plastic,
        ammoSpreadClass: AmmoSpreadClass.standard,
        gameTarget: GameTarget.dove,
      );
      final massGr = ShotgunBallistics.pelletMassGrains(setup);
      expect(massGr, closeTo(1.29, 0.05));
    });
  });

  group('Shotgun Ballistics Trajectory & Published Points', () {
    final duckSetup = ShotgunSetup(
      name: 'Duck #4 Steel',
      gauge: Gauge.g12,
      barrelLengthInches: 28,
      chokeType: ChokeType.modified,
      loadName: '#4 Steel 1-1/8 oz',
      shotCategory: ShotCategory.steel,
      shotSize: ShotSize.s4,
      pelletCount: 216,
      muzzleVelocityFps: 1330,
      wadType: WadType.plastic,
      ammoSpreadClass: AmmoSpreadClass.standard,
      gameTarget: GameTarget.duck,
    );

    test('#4 steel at 1330 fps matches published velocities within 4%', () {
      final pt20 = ShotgunBallistics.trajectoryAtDistance(duckSetup, 20);
      final pt40 = ShotgunBallistics.trajectoryAtDistance(duckSetup, 40);

      // Published shotshell data: 20 yd ~ 870 fps, 40 yd ~ 640 fps
      expect(pt20.velocityFps, closeTo(870, 35));
      expect(pt40.velocityFps, closeTo(641, 30));

      // Supersonic drag causes rapid deceleration in first 20 yards (from 1330 to ~870 fps)
      expect(1330 - pt20.velocityFps, greaterThan(400));

      // Vertical drop is negative and computed
      expect(pt20.dropInches, lessThan(0));
      expect(pt40.dropInches, lessThan(pt20.dropInches));
    });

    test('#4 steel for duck: effective range is around 28 yards (not 42)', () {
      final effRange = ShotgunBallistics.effectiveRangeYards(duckSetup);
      // Target: around 28 yd (energy threshold 3.0 ft-lb drops below 3.0 at ~28 yd)
      expect(effRange, closeTo(27.5, 1.5));

      final pt27 = ShotgunBallistics.trajectoryAtDistance(duckSetup, 27);
      final pt28 = ShotgunBallistics.trajectoryAtDistance(duckSetup, 28);
      // At 27 yd energy is above 3.0 ft-lb; at 28 yd it is ~2.95 ft-lb
      expect(pt27.energyFtLbs, greaterThanOrEqualTo(3.0));
      expect(pt28.energyFtLbs, lessThan(3.0));
    });

    test('#7.5 lead for dove: effective range does not cap under 10 yd', () {
      final doveSetup = ShotgunSetup(
        name: 'Dove #7.5 Lead',
        gauge: Gauge.g12,
        barrelLengthInches: 28,
        chokeType: ChokeType.improvedCylinder,
        loadName: '#7.5 Lead 1 oz',
        shotCategory: ShotCategory.lead,
        shotSize: ShotSize.s7h,
        pelletCount: 350,
        muzzleVelocityFps: 1200,
        wadType: WadType.plastic,
        ammoSpreadClass: AmmoSpreadClass.standard,
        gameTarget: GameTarget.dove,
      );

      final effRange = ShotgunBallistics.effectiveRangeYards(doveSetup);
      // Dove effective range should reach 30+ yards
      expect(effRange, greaterThan(25));
      expect(effRange, lessThan(45));

      final pt20 = ShotgunBallistics.trajectoryAtDistance(doveSetup, 20);
      final pt40 = ShotgunBallistics.trajectoryAtDistance(doveSetup, 40);
      // Published data: 20 yd ~ 826 fps, 40 yd ~ 621 fps
      expect(pt20.velocityFps, closeTo(826, 30));
      expect(pt40.velocityFps, closeTo(621, 30));
      expect(pt40.energyFtLbs, greaterThan(0.85)); // exceeds dove min energy 0.85 ft-lb
    });
  });

  group('Lethality Thresholds (Tom Roster CONSEP guidance)', () {
    test('GameTarget thresholds match published lethality standards', () {
      expect(GameTarget.dove.minPelletEnergyFtLbs, 0.85);
      expect(GameTarget.rabbit.minPelletEnergyFtLbs, 1.2);
      expect(GameTarget.duck.minPelletEnergyFtLbs, 3.0);
      expect(GameTarget.pheasant.minPelletEnergyFtLbs, 3.5);
      expect(GameTarget.turkey.minPelletEnergyFtLbs, 1.5);
      expect(GameTarget.goose.minPelletEnergyFtLbs, 6.0);
    });
  });
}
