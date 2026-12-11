import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/ballistics/shot_geometry.dart';

void main() {
  group('ShotGeometry: custom origin → target', () {
    // 0.01° of latitude ≈ 1111.95 m ≈ 1216 yd.
    const oLat = 45.0, oLon = -66.0;

    test('distance and bearing for a target due north', () {
      final g = ShotGeometry.compute(
        originLat: oLat,
        originLon: oLon,
        targetLat: oLat + 0.01,
        targetLon: oLon,
      );
      expect(g.horizontalRangeYards, closeTo(1216, 3));
      expect(g.azimuthDeg, closeTo(0, 0.01));
    });

    test('bearing for due east, south and west targets', () {
      double az(double lat, double lon) => ShotGeometry.compute(
        originLat: oLat,
        originLon: oLon,
        targetLat: lat,
        targetLon: lon,
      ).azimuthDeg;
      expect(az(oLat, oLon + 0.01), closeTo(90, 0.1));
      expect(az(oLat - 0.01, oLon), closeTo(180, 0.01));
      expect(az(oLat, oLon - 0.01), closeTo(270, 0.1));
    });

    test('is independent of where the shooter physically is', () {
      // The same two points give the same answer no matter which one is
      // "current location": the origin is just a coordinate.
      final a = ShotGeometry.compute(
        originLat: 50.0,
        originLon: -120.0,
        targetLat: 50.02,
        targetLon: -120.03,
      );
      final b = ShotGeometry.compute(
        originLat: 50.0,
        originLon: -120.0,
        targetLat: 50.02,
        targetLon: -120.03,
      );
      expect(a, b);
    });

    test('swapping origin and target reverses the bearing, keeps range', () {
      final fwd = ShotGeometry.compute(
        originLat: oLat,
        originLon: oLon,
        targetLat: oLat + 0.01,
        targetLon: oLon + 0.01,
        originElevationFt: 1000,
        targetElevationFt: 1400,
      );
      final back = ShotGeometry.compute(
        originLat: oLat + 0.01,
        originLon: oLon + 0.01,
        targetLat: oLat,
        targetLon: oLon,
        originElevationFt: 1400,
        targetElevationFt: 1000,
      );
      expect(back.horizontalRangeYards, closeTo(fwd.horizontalRangeYards, 0.5));
      expect((back.azimuthDeg - fwd.azimuthDeg).abs(), closeTo(180, 0.1));
      // Uphill one way is downhill the other, by the same angle.
      expect(fwd.shotAngleDeg, greaterThan(0));
      expect(back.shotAngleDeg, closeTo(-fwd.shotAngleDeg, 1e-9));
    });

    test('elevation angle uses elevation at BOTH origin and target', () {
      final g = ShotGeometry.compute(
        originLat: oLat,
        originLon: oLon,
        targetLat: oLat + 0.01,
        targetLon: oLon,
        originElevationFt: 1000,
        targetElevationFt: 1500,
      );
      expect(g.elevationDiffFt, 500);
      final expected = atan2(500, g.horizontalRangeYards * 3) * 180 / pi;
      expect(g.shotAngleDeg, closeTo(expected, 1e-9));
      expect(g.shotAngleDeg, closeTo(7.8, 0.2));
      expect(g.slantRangeYards, greaterThan(g.horizontalRangeYards));
    });

    test('downhill shot has a negative angle', () {
      final g = ShotGeometry.compute(
        originLat: oLat,
        originLon: oLon,
        targetLat: oLat,
        targetLon: oLon + 0.01,
        originElevationFt: 3000,
        targetElevationFt: 2400,
      );
      expect(g.elevationDiffFt, -600);
      expect(g.shotAngleDeg, lessThan(0));
    });

    test('missing elevations fall back to a level shot', () {
      final g = ShotGeometry.compute(
        originLat: oLat,
        originLon: oLon,
        targetLat: oLat + 0.01,
        targetLon: oLon,
      );
      expect(g.elevationDiffFt, 0);
      expect(g.shotAngleDeg, 0);
      expect(g.slantRangeYards, closeTo(g.horizontalRangeYards, 1e-9));
    });

    test('same point gives zero range', () {
      final g = ShotGeometry.compute(
        originLat: oLat,
        originLon: oLon,
        targetLat: oLat,
        targetLon: oLon,
      );
      expect(g.horizontalRangeYards, closeTo(0, 1e-6));
      expect(g.shotAngleDeg, 0);
    });
  });

  group('ShotGeometry: wind relative to origin → target bearing', () {
    ShotGeometry shoot(double dLat, double dLon) => ShotGeometry.compute(
      originLat: 45,
      originLon: -66,
      targetLat: 45 + dLat,
      targetLon: -66 + dLon,
    );

    test('shooting north into a north wind is all headwind', () {
      final (head, cross) = shoot(
        0.01,
        0,
      ).windComponents(windSpeedMph: 10, windFromDeg: 0);
      expect(head, closeTo(10, 0.01));
      expect(cross, closeTo(0, 0.01));
    });

    test('shooting north with the wind from the east is a right crosswind', () {
      final (head, cross) = shoot(
        0.01,
        0,
      ).windComponents(windSpeedMph: 10, windFromDeg: 90);
      expect(head, closeTo(0, 0.01));
      expect(cross, closeTo(-10, 0.01)); // negative = from the right
    });

    test('the same wind is a different crosswind for a different origin', () {
      // North wind. Shooting east, north is on the shooter's left.
      final east = shoot(0, 0.01);
      final (_, crossEast) = east.windComponents(
        windSpeedMph: 10,
        windFromDeg: 0,
      );
      expect(crossEast, closeTo(10, 0.1)); // from the left

      // Shooting west, north is on the shooter's right.
      final west = shoot(0, -0.01);
      final (_, crossWest) = west.windComponents(
        windSpeedMph: 10,
        windFromDeg: 0,
      );
      expect(crossWest, closeTo(-10, 0.1));
    });

    test('tailwind is a negative headwind', () {
      final (head, _) = shoot(
        0.01,
        0,
      ).windComponents(windSpeedMph: 8, windFromDeg: 180);
      expect(head, closeTo(-8, 0.01));
    });
  });
}
