import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/ballistics/atmosphere.dart';
import 'package:atlix/ballistics/drag_tables.dart';

import 'package:atlix/ballistics/shotgun_ballistics.dart';
import 'package:atlix/models/shotgun_setup.dart';

void main() {
  group('Shotgun Pellet Density and Mass', () {
    test(
      'Correct pellet densities: lead 11.34, steel 7.86, bismuth 9.6, TSS 18.0',
      () {
        expect(ShotCategory.lead.densityGcc, 11.34);
        expect(ShotCategory.steel.densityGcc, 7.86);
        expect(ShotCategory.bismuth.densityGcc, 9.60);
        expect(ShotCategory.tss.densityGcc, 18.00);
      },
    );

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
      expect(
        pt40.energyFtLbs,
        greaterThan(0.85),
      ); // exceeds dove min energy 0.85 ft-lb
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

  group('RK4 position update uses the start-of-step velocity', () {
    // Independent fine-step (2e-5 s) RK4 of the same point-mass model.
    double referenceTimeOfFlight(ShotgunSetup s, double yards) {
      final bc = ShotgunBallistics.pelletBc(s);
      final spline = PchipSpline.fromTable(sphereDragTable);
      final atmo = AtmoState.icao();
      const dt = 0.00002;
      double x = 0, y = 0, vx = s.muzzleVelocityFps, vy = 0, t = 0;
      while (x < yards * 3) {
        final (dr, mach) = atmo.densityAndMachAt(atmo.baseAltitudeFt + y);
        (double, double) a(double ux, double uy) {
          final sp = sqrt(ux * ux + uy * uy);
          final km = dr * spline.eval(sp / mach) * 2.08551e-04 / bc;
          return (-km * ux * sp, -km * uy * sp - 32.17405);
        }

        final (a1x, a1y) = a(vx, vy);
        final (a2x, a2y) = a(vx + .5 * dt * a1x, vy + .5 * dt * a1y);
        final (a3x, a3y) = a(vx + .5 * dt * a2x, vy + .5 * dt * a2y);
        final (a4x, a4y) = a(vx + dt * a3x, vy + dt * a3y);
        final v1x = vx, v1y = vy;
        vx += dt / 6 * (a1x + 2 * a2x + 2 * a3x + a4x);
        vy += dt / 6 * (a1y + 2 * a2y + 2 * a3y + a4y);
        x +=
            dt /
            6 *
            (v1x +
                2 * (v1x + .5 * dt * a1x) +
                2 * (v1x + .5 * dt * a2x) +
                (v1x + dt * a3x));
        y +=
            dt /
            6 *
            (v1y +
                2 * (v1y + .5 * dt * a1y) +
                2 * (v1y + .5 * dt * a2y) +
                (v1y + dt * a3y));
        t += dt;
      }
      return t;
    }

    test(
      'time of flight matches a fine-step reference (old code was ~1% slow)',
      () {
        final s = ShotgunSetup.default12gaMod();
        for (final yd in [20.0, 40.0, 60.0]) {
          final tof = ShotgunBallistics.trajectoryAtDistance(
            s,
            yd,
          ).timeOfFlightSec;
          // Fixed code is within ~2e-5 s; the old advanced-velocity update was off by 1.4e-3 s at 40 yd.
          expect(
            tof,
            closeTo(referenceTimeOfFlight(s, yd), 1e-4),
            reason: '$yd yd',
          );
        }
      },
    );

    test('pinned values for #6 lead 1330 fps (40 yd)', () {
      final p = ShotgunBallistics.trajectoryAtDistance(
        ShotgunSetup.default12gaMod(),
        40,
      );
      expect(p.timeOfFlightSec, closeTo(0.12891, 0.0001));
      expect(p.velocityFps, closeTo(712.16, 0.5));
      expect(p.dropInches, closeTo(-2.657, 0.02));
    });
  });

  group('Default game target', () {
    test('birdshot sizes default to Duck, buckshot to Deer', () {
      for (final size in ShotSize.values) {
        expect(
          GameTarget.defaultForShot(size),
          size.diameterInches >= 0.24 ? GameTarget.deer : GameTarget.duck,
          reason: size.label,
        );
      }
      expect(GameTarget.defaultForShot(ShotSize.s6), GameTarget.duck);
      expect(GameTarget.defaultForShot(ShotSize.t), GameTarget.duck);
      expect(GameTarget.defaultForShot(ShotSize.buck4), GameTarget.deer);
      expect(GameTarget.defaultForShot(ShotSize.buck000), GameTarget.deer);
    });

    test('built-in profiles and unspecified targets use the load default', () {
      expect(ShotgunSetup.default12gaMod().gameTarget, GameTarget.duck);
      expect(ShotgunSetup.default12ga00Buck().gameTarget, GameTarget.deer);
      final s = ShotgunSetup.default12gaMod().copyWith(
        shotSize: ShotSize.buck00,
      );
      expect(
        s.gameTarget,
        GameTarget.duck,
      ); // copyWith keeps an existing target
      final fresh = ShotgunSetup(
        name: 'x',
        gauge: Gauge.g12,
        barrelLengthInches: 28,
        chokeType: ChokeType.modified,
        loadName: 'x',
        shotCategory: ShotCategory.lead,
        shotSize: ShotSize.buck00,
        pelletCount: 9,
        muzzleVelocityFps: 1300,
        wadType: WadType.plastic,
        ammoSpreadClass: AmmoSpreadClass.standard,
      );
      expect(fresh.gameTarget, GameTarget.deer);
    });

    test(
      'default birdshot profile has a real effective range; default buckshot too',
      () {
        expect(
          ShotgunBallistics.effectiveRangeYards(ShotgunSetup.default12gaMod()),
          closeTo(28.7, 1.0),
        );
        expect(
          ShotgunBallistics.effectiveRangeYards(
            ShotgunSetup.default12ga00Buck(),
          ),
          closeTo(22.7, 1.0),
        );
      },
    );

    test('profiles saved before gameTarget existed still load as Duck', () {
      final json = ShotgunSetup.default12gaMod().toJson()..remove('gameTarget');
      expect(ShotgunSetup.fromJson(json).gameTarget, GameTarget.duck);
    });
  });

  group('Effective range is 0 when the load is not effective', () {
    final birdshot = ShotgunSetup.default12gaMod();

    test(
      'energy never reaches the per-pellet threshold (#6 birdshot on Coyote / Deer / Hog)',
      () {
        for (final t in [GameTarget.coyote, GameTarget.deer, GameTarget.hog]) {
          expect(
            ShotgunBallistics.effectiveRangeYards(
              birdshot.copyWith(gameTarget: t),
            ),
            0,
            reason: t.label,
          );
        }
      },
    );

    test(
      'energy is fine but too few pellets can deliver the vital energy: 0, not the energy range',
      () {
        // One #4 Buck pellet: 78 ft-lb at the muzzle (>= 45 per-pellet), but Deer needs
        // 150 ft-lb in the vital zone = 2 pellet hits, and there is only 1 pellet.
        final one = ShotgunSetup(
          name: 'one pellet',
          gauge: Gauge.g12,
          barrelLengthInches: 28,
          chokeType: ChokeType.modified,
          loadName: 'x',
          shotCategory: ShotCategory.lead,
          shotSize: ShotSize.buck4,
          pelletCount: 1,
          muzzleVelocityFps: 1300,
          wadType: WadType.plastic,
          ammoSpreadClass: AmmoSpreadClass.standard,
          gameTarget: GameTarget.deer,
        );
        expect(
          ShotgunBallistics.energyAtDistance(one, 0),
          greaterThan(GameTarget.deer.minPelletEnergyFtLbs),
        );
        expect(ShotgunBallistics.effectiveRangeYards(one), 0);
      },
    );

    test('no pellets: 0', () {
      expect(
        ShotgunBallistics.effectiveRangeYards(
          birdshot.copyWith(pelletCount: 0),
        ),
        0,
      );
    });

    test(
      'effective loads are unchanged and never exceed the energy-limited range',
      () {
        final duck = ShotgunSetup.default12gaMod();
        final r = ShotgunBallistics.effectiveRangeYards(duck);
        expect(r, greaterThan(ShotgunBallistics.minEffectiveYards));
        expect(
          ShotgunBallistics.energyAtDistance(duck, r),
          greaterThanOrEqualTo(GameTarget.duck.minPelletEnergyFtLbs - 0.2),
        );
      },
    );
  });
}
