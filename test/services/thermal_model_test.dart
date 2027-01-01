import 'dart:math' as math;
import 'dart:typed_data';

import 'package:atlix/services/stand_wind_service.dart';
import 'package:atlix/services/thermals/thermal_dem_service.dart';
import 'package:atlix/services/thermals/thermal_model.dart';
import 'package:atlix/models/poi.dart';
import 'package:flutter_test/flutter_test.dart';

class _SyntheticElevationSource implements ElevationGridSource {
  final double Function(double lat, double lon) fn;
  _SyntheticElevationSource(this.fn);

  @override
  Future<bool> ensureCoverage({
    required double minMx,
    required double maxMx,
    required double minMy,
    required double maxMy,
    required int demZoom,
  }) async =>
      true;

  @override
  double elevationAtMercator(double mx, double my, int demZoom) {
    return fn(mercatorYToLat(my), mercatorXToLon(mx));
  }
}

void main() {
  group('ThermalModel slope & aspect math', () {
    test('flat ground returns 0° slope and isNearlyFlat', () {
      final sa = ThermalModel.slopeAspectFromSamples(
        n: 120,
        s: 120,
        e: 120,
        w: 120,
        sampleDistM: 30,
      );
      expect(sa.slopeDeg, closeTo(0.0, 0.001));
      expect(sa.isNearlyFlat, isTrue);
      expect(sa.elevationM, closeTo(120.0, 0.001));
    });

    test('east-facing slope has upslope West (270°) and aspect East (90°)', () {
      // Higher to the West (w = 130), lower to the East (e = 110) over 60m span -> 20/60 = 1/3
      final sa = ThermalModel.slopeAspectFromSamples(
        n: 120,
        s: 120,
        e: 110,
        w: 130,
        sampleDistM: 30,
      );
      final expectedSlope = math.atan(20.0 / 60.0) * 180.0 / math.pi;
      expect(sa.slopeDeg, closeTo(expectedSlope, 0.05));
      expect(sa.upslopeBearingDeg, closeTo(270.0, 0.05));
      expect(sa.aspectDeg, closeTo(90.0, 0.05));
      expect(sa.isNearlyFlat, isFalse);
      expect(cardinal8(sa.aspectDeg), 'E');
    });

    test('south-facing slope has upslope North (0°) and aspect South (180°)', () {
      // Higher to the North (n = 200), lower to the South (s = 140)
      final sa = ThermalModel.slopeAspectFromSamples(
        n: 200,
        s: 140,
        e: 170,
        w: 170,
        sampleDistM: 30,
      );
      expect(sa.slopeDeg, closeTo(45.0, 0.05));
      expect(sa.upslopeBearingDeg, closeTo(0.0, 0.05));
      expect(sa.aspectDeg, closeTo(180.0, 0.05));
    });
  });

  group('ThermalModel classification', () {
    // Nova Scotia (Wolfville / Cobequid Hills area): 45.1°N, 64.3°W (UTC-3 summer / UTC-4 winter).
    const lat = 45.1;
    const lon = -64.3;

    test('sunlit east-facing slope at 10 AM local is rising upslope', () {
      final eastSlope = const SlopeAspect(
        slopeDeg: 18.0,
        upslopeBearingDeg: 270.0, // uphill is West
        aspectDeg: 90.0, // faces East toward morning sun
        elevationM: 180.0,
      );
      // 10:00 AM ADT = 13:00 UTC on June 15 (sun high in the ESE).
      final sample = ThermalModel.evaluateCell(
        slope: eastSlope,
        tpi: 2.0,
        lat: lat,
        lon: lon,
        utcTime: DateTime.utc(2026, 6, 15, 13, 0),
        weather: ThermalWeatherSlice(
          timeUtc: DateTime.utc(2026, 6, 15, 13, 0),
          windSpeedKmh: 3.0,
          windFromDeg: 180.0,
          cloudCoverPercent: 10.0,
        ),
      );

      expect(sample.kind, ThermalKind.rising);
      expect(sample.thermalBearingDeg, closeTo(270.0, 0.1)); // upslope West
      expect(sample.thermalSpeedMs, greaterThan(0.5));
      expect(sample.windDominates, isFalse);
      expect(sample.pooling, equals(0.0));
    });

    test('valley at dawn / before sunrise is falling downslope with pooling', () {
      final valleySlope = const SlopeAspect(
        slopeDeg: 5.0,
        upslopeBearingDeg: 0.0,
        aspectDeg: 180.0,
        elevationM: 40.0,
      );
      // 5:00 AM AST = 09:00 UTC on Dec 15 (well before sunrise).
      final sample = ThermalModel.evaluateCell(
        slope: valleySlope,
        tpi: -10.0, // hollow / valley floor
        lat: lat,
        lon: lon,
        utcTime: DateTime.utc(2026, 12, 15, 9, 0),
        weather: ThermalWeatherSlice(
          timeUtc: DateTime.utc(2026, 12, 15, 9, 0),
          windSpeedKmh: 2.0,
          windFromDeg: 315.0,
          cloudCoverPercent: 5.0,
        ),
      );

      expect(sample.kind, ThermalKind.falling);
      expect(sample.thermalBearingDeg, closeTo(180.0, 0.1)); // downhill South
      expect(sample.thermalSpeedMs, greaterThan(0.2));
      expect(sample.windDominates, isFalse);
      expect(sample.pooling, greaterThan(0.3));
    });

    test('strong ground wind (> 10 km/h) dominates over thermals', () {
      final southSlope = const SlopeAspect(
        slopeDeg: 15.0,
        upslopeBearingDeg: 0.0,
        aspectDeg: 180.0,
        elevationM: 150.0,
      );
      final sample = ThermalModel.evaluateCell(
        slope: southSlope,
        tpi: 5.0,
        lat: lat,
        lon: lon,
        utcTime: DateTime.utc(2026, 6, 15, 16, 0),
        weather: ThermalWeatherSlice(
          timeUtc: DateTime.utc(2026, 6, 15, 16, 0),
          windSpeedKmh: 22.0, // strong WNW wind
          windFromDeg: 290.0,
          cloudCoverPercent: 20.0,
        ),
      );

      expect(sample.windDominates, isTrue);
      // Blended scent bearing should be close to windTowards (110°), not pure upslope (0°).
      final diff = ((sample.blendedBearingDeg - 110.0 + 540.0) % 360.0) - 180.0;
      expect(diff.abs(), lessThan(25.0));
    });

    test('flat ground produces negligible thermal speed', () {
      final flat = const SlopeAspect(
        slopeDeg: 0.4,
        upslopeBearingDeg: 90.0,
        aspectDeg: 270.0,
        elevationM: 50.0,
      );
      final sample = ThermalModel.evaluateCell(
        slope: flat,
        tpi: 0.0,
        lat: lat,
        lon: lon,
        utcTime: DateTime.utc(2026, 6, 15, 16, 0),
        weather: ThermalWeatherSlice(
          timeUtc: DateTime.utc(2026, 6, 15, 16, 0),
          windSpeedKmh: 4.0,
          windFromDeg: 180.0,
          cloudCoverPercent: 0.0,
        ),
      );

      expect(sample.slope.isNearlyFlat, isTrue);
      expect(sample.thermalSpeedMs, closeTo(0.0, 0.001));
    });

    test('transition solar heat between 0.14 and 0.28 classifies as switching', () {
      final slope = const SlopeAspect(
        slopeDeg: 14.0,
        upslopeBearingDeg: 0.0,
        aspectDeg: 180.0,
        elevationM: 120.0,
      );
      // Sun altitude ~12° directly facing the slope -> sin(12°)*cos(14°) + cos(12°)*sin(14°) ≈ 0.44;
      // with 70% cloud -> 0.44 * (1 - 0.72*0.7) ≈ 0.22 -> switching.
      final sample = ThermalModel.evaluateCell(
        slope: slope,
        tpi: 0.0,
        lat: lat,
        lon: lon,
        utcTime: DateTime.utc(2026, 10, 15, 13, 0),
        weather: ThermalWeatherSlice(
          timeUtc: DateTime.utc(2026, 10, 15, 13, 0),
          windSpeedKmh: 3.0,
          windFromDeg: 90.0,
          cloudCoverPercent: 70.0,
        ),
        sunAltitudeDegOverride: 12.0,
        sunAzimuthDegOverride: 180.0,
      );

      expect(sample.kind, ThermalKind.switching);
    });
  });

  group('Time slider, shortcuts & switch times', () {
    const lat = 45.1;
    const lon = -64.3;

    test('computeTimeShortcuts returns Now plus First light, Midday, Last light within 0..24h', () {
      final now = DateTime.utc(2026, 10, 15, 9, 0); // 6:00 AM ADT
      final shortcuts = ThermalModel.computeTimeShortcuts(
        nowUtc: now,
        lat: lat,
        lon: lon,
      );

      final ids = shortcuts.map((s) => s.id).toList();
      expect(ids, containsAll(['now', 'first_light', 'midday', 'last_light']));
      for (final s in shortcuts) {
        expect(s.offsetHours, inInclusiveRange(0.0, 24.0));
      }
      final midday = shortcuts.firstWhere((s) => s.id == 'midday');
      final lastLight = shortcuts.firstWhere((s) => s.id == 'last_light');
      expect(midday.offsetHours, lessThan(lastLight.offsetHours));
    });

    test('estimateSwitchTimes finds morning rising and afternoon falling times', () {
      final southSlope = const SlopeAspect(
        slopeDeg: 16.0,
        upslopeBearingDeg: 0.0,
        aspectDeg: 180.0,
        elevationM: 200.0,
      );
      final sw = ThermalModel.estimateSwitchTimes(
        slope: southSlope,
        lat: lat,
        lon: lon,
        baseUtc: DateTime.utc(2026, 10, 15, 15, 0),
        utcOffsetSeconds: -3 * 3600,
      );
      expect(sw.risingFromLocal, isNotNull);
      expect(sw.fallingFromLocal, isNotNull);
      expect(sw.risingFromLocal!.hour, inInclusiveRange(7, 11));
      expect(sw.fallingFromLocal!.hour, inInclusiveRange(15, 19));
      expect(sw.risingFromLocal!.isBefore(sw.fallingFromLocal!), isTrue);
    });

    test('zoomOpacity fades cleanly between 11.2 and 12.0', () {
      expect(ThermalModel.zoomOpacity(13.0), 1.0);
      expect(ThermalModel.zoomOpacity(12.0), 1.0);
      expect(ThermalModel.zoomOpacity(11.6), closeTo(0.5, 0.01));
      expect(ThermalModel.zoomOpacity(11.2), 0.0);
      expect(ThermalModel.zoomOpacity(9.0), 0.0);
    });
  });

  group('ThermalFieldBuilder, Mercator & Scent Cone integration', () {
    test('Mercator <-> screen projection round-trips with bearing rotation', () {
      const cam = ThermalCamera(
        centerLat: 45.1,
        centerLon: -64.3,
        zoom: 14.0,
        bearingDeg: 37.0,
      );
      final mx0 = lonToMercatorX(-64.29);
      final my0 = latToMercatorY(45.105);
      final (sx, sy) = cam.mercatorToScreen(mx0, my0, 390, 844);
      final (mx1, my1) = cam.screenToMercator(sx, sy, 390, 844);
      expect(mx1, closeTo(mx0, 1e-9));
      expect(my1, closeTo(my0, 1e-9));
    });

    test('Terrarium RGBA decoder computes exact metre elevations', () {
      // R=128, G=100, B=128 -> 128*256 + 100 + 0.5 - 32768 = 100.5 m
      final rgba = Uint8List.fromList([128, 100, 128, 255]);
      final elev = TerrariumDemService.decodeTerrariumRgba(rgba);
      expect(elev.length, 1);
      expect(elev[0], closeTo(100.5, 0.01));
    });

    test('ThermalFieldBuilder builds rising flow on a synthetic hill and blends scent cones', () async {
      // Conical hill centred at (45.1, -64.3) peaking at 300 m.
      final hill = _SyntheticElevationSource((lat, lon) {
        final dLatM = (lat - 45.1) * 111320.0;
        final dLonM = (lon - (-64.3)) * 111320.0 * math.cos(45.1 * math.pi / 180.0);
        final r = math.sqrt(dLatM * dLatM + dLonM * dLonM);
        return math.max(0.0, 300.0 - r * 0.25);
      });

      final field = await ThermalFieldBuilder.build(
        camera: const ThermalCamera(
          centerLat: 45.1,
          centerLon: -64.3,
          zoom: 14.0,
        ),
        viewportWidth: 390,
        viewportHeight: 844,
        utcTime: DateTime.utc(2026, 6, 15, 16, 0), // midday sun
        elevationSource: hill,
        fallbackWindSpeedMph: 2.0,
        fallbackWindFromDeg: 270.0,
        targetCols: 20,
      );

      expect(field.hasTerrain, isTrue);
      expect(field.centerSample, isNotNull);

      // Stand on the south flank of the hill should have a valid blended bearing.
      final blended = field.blendedScentBearingAt(45.095, -64.3);
      expect(blended, isNotNull);

      // Verify StandWindService.scentConesGeoJson accepts scentBearingOverride cleanly.
      final stand = Poi(
        id: 'stand-1',
        name: 'South Ridge',
        typeId: 'stand',
        latitude: 45.095,
        longitude: -64.3,
        timestamp: DateTime.utc(2026, 1, 1),
      );
      final rating = StandWindService.rateStand(
        stand: stand,
        windDirectionDeg: 270.0,
        windSpeedMph: 2.0,
      );
      final geoJsonDefault = StandWindService.scentConesGeoJson([rating]);
      final geoJsonThermal = StandWindService.scentConesGeoJson(
        [rating],
        scentBearingOverride: field.blendedScentBearingAt,
      );
      expect(geoJsonThermal, isNot(equals(geoJsonDefault)));
    });
  });
}
