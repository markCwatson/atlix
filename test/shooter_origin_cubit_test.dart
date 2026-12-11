import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/blocs/shooter_origin_cubit.dart';

void main() {
  group('ShooterOriginCubit', () {
    test('defaults to the current location (GPS), not picking', () {
      final cubit = ShooterOriginCubit();
      expect(cubit.state.isCustom, isFalse);
      expect(cubit.state.isPicking, isFalse);
      expect(cubit.state.pickMode, ShotPickMode.none);
      cubit.close();
    });

    test('resolve() uses GPS by default and null while GPS is unknown', () {
      const gps = ShooterOriginState();
      expect(gps.resolve(44.5, -63.5), (44.5, -63.5));
      expect(gps.resolve(null, null), isNull);
      expect(gps.resolve(44.5, null), isNull);
    });

    test('setCustom replaces GPS and resolve() ignores the GPS fix', () {
      final cubit = ShooterOriginCubit()..setCustom(50.1, -120.2);
      expect(cubit.state.isCustom, isTrue);
      expect(cubit.state.resolve(44.5, -63.5), (50.1, -120.2));
      // Even with no GPS fix at all, a custom origin still resolves.
      expect(cubit.state.resolve(null, null), (50.1, -120.2));
      cubit.close();
    });

    test('moving the origin replaces the previous custom point', () {
      final cubit = ShooterOriginCubit()
        ..setCustom(50.0, -120.0)
        ..setCustom(51.0, -121.0);
      expect(cubit.state.customLat, 51.0);
      expect(cubit.state.customLon, -121.0);
      cubit.close();
    });

    test('useGps resets back to the current location', () {
      final cubit = ShooterOriginCubit()
        ..setCustom(50.0, -120.0)
        ..useGps();
      expect(cubit.state.isCustom, isFalse);
      expect(cubit.state.resolve(44.5, -63.5), (44.5, -63.5));
      cubit.close();
    });

    test('startPick keeps the custom origin and sets the pick mode', () {
      final cubit = ShooterOriginCubit()..setCustom(50.0, -120.0);
      cubit.startPick(ShotPickMode.target);
      expect(cubit.state.isPicking, isTrue);
      expect(cubit.state.pickMode, ShotPickMode.target);
      expect(cubit.state.isCustom, isTrue);
      expect(cubit.state.customLat, 50.0);
      cubit.close();
    });

    test('cancelPick ends the pick without touching the origin', () {
      final cubit = ShooterOriginCubit()
        ..setCustom(50.0, -120.0)
        ..startPick(ShotPickMode.shooter)
        ..cancelPick();
      expect(cubit.state.isPicking, isFalse);
      expect(cubit.state.isCustom, isTrue);
      cubit.close();
    });

    test('setCustom completes a shooter pick', () {
      final cubit = ShooterOriginCubit()..startPick(ShotPickMode.shooter);
      expect(cubit.state.isPicking, isTrue);
      cubit.setCustom(46.0, -64.0);
      expect(cubit.state.isPicking, isFalse);
      expect(cubit.state.isCustom, isTrue);
      cubit.close();
    });

    test('useGps also cancels a pending pick', () {
      final cubit = ShooterOriginCubit()
        ..setCustom(46.0, -64.0)
        ..startPick(ShotPickMode.target)
        ..useGps();
      expect(cubit.state, const ShooterOriginState());
      cubit.close();
    });

    test('emits states in order', () async {
      final cubit = ShooterOriginCubit();
      final emitted = expectLater(
        cubit.stream,
        emitsInOrder([
          const ShooterOriginState(pickMode: ShotPickMode.shooter),
          const ShooterOriginState(customLat: 1, customLon: 2),
          const ShooterOriginState(),
        ]),
      );
      cubit
        ..startPick(ShotPickMode.shooter)
        ..setCustom(1, 2)
        ..useGps();
      await emitted;
      await cubit.close();
    });
  });
}
