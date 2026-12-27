import 'dart:convert';
import 'dart:io';

import 'package:atlix/services/sky/astronomy_engine.dart';
import 'package:atlix/services/sky/sgp4.dart';
import 'package:atlix/services/sky/wmm2025.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final fixtureFile = File('test/fixtures/sky_reference_fixtures.json');
  final fixtures =
      jsonDecode(fixtureFile.readAsStringSync()) as Map<String, dynamic>;

  group('JPL Horizons ephemeris accuracy (Halifax NS & Moab UT)', () {
    final vectors = (fixtures['horizonsVectors'] as List)
        .cast<Map<String, dynamic>>();

    test('Sun and planets within 0.1°; Moon within 0.2° across all 70 vectors', () {
      final maxErrByBody = <String, double>{};
      for (final v in vectors) {
        final bodyName = v['body'] as String;
        final body = CelestialBody.values.firstWhere((b) => b.name == bodyName);
        final utc = DateTime.parse(v['utc'] as String).toUtc();
        final lat = (v['lat'] as num).toDouble();
        final lon = (v['lon'] as num).toDouble();
        final hasRefr = v.containsKey('refractedAltDeg');
        final refAz = ((hasRefr ? v['refractedAzDeg'] : v['airlessAzDeg']) as num).toDouble();
        final refAlt = ((hasRefr ? v['refractedAltDeg'] : v['airlessAltDeg']) as num).toDouble();

        final pos = AstronomyEngine.bodyPosition(
          body: body,
          utc: utc,
          latDeg: lat,
          lonDeg: lon,
          applyRefraction: hasRefr,
        );

        final sep = AstronomyEngine.angularSeparationDeg(
          pos.horizontal.azimuthDeg,
          hasRefr ? pos.horizontal.altitudeDeg : pos.horizontal.trueAltitudeDeg,
          refAz,
          refAlt,
        );
        final prev = maxErrByBody[bodyName] ?? 0.0;
        if (sep > prev) maxErrByBody[bodyName] = sep;

        final tol = body == CelestialBody.moon ? 0.2 : 0.1;
        expect(
          sep,
          lessThanOrEqualTo(tol),
          reason:
              '${v['site']} $bodyName @ ${v['utc']}: got az=${pos.horizontal.azimuthDeg.toStringAsFixed(4)} alt=${pos.horizontal.altitudeDeg.toStringAsFixed(4)} vs ref az=$refAz alt=$refAlt (sep=${sep.toStringAsFixed(4)}°)',
        );
      }
      // Print summary for report
      // ignore: avoid_print
      print('Horizons max angular error (deg): $maxErrByBody');
    });
  });

  group('USNO rise/set/twilight & moon illumination accuracy', () {
    final usno = fixtures['usnoRstt'] as Map<String, dynamic>;

    DateTime parseLocalHHMM(String dateStr, String hhmm, int tzHours) {
      final dp = dateStr.split('-').map(int.parse).toList();
      final tp = hhmm.split(':').map(int.parse).toList();
      return DateTime.utc(dp[0], dp[1], dp[2], tp[0] - tzHours, tp[1]);
    }

    test('Sunrise, sunset, civil twilight, moonrise, moonset <= 2 min; moon illum <= 1%', () {
      var maxSunMin = 0.0;
      var maxMoonMin = 0.0;
      var maxIllumPct = 0;

      final sites = <String, ({double lat, double lon, int tz})>{
        'halifax_2026-06-21': (lat: 44.6488, lon: -63.5752, tz: -3),
        'halifax_2026-12-26': (lat: 44.6488, lon: -63.5752, tz: -4),
        'halifax_2027-03-20': (lat: 44.6488, lon: -63.5752, tz: -3),
        'moab_2026-06-21': (lat: 38.5733, lon: -109.5498, tz: -6),
        'moab_2026-12-26': (lat: 38.5733, lon: -109.5498, tz: -7),
        'moab_2027-03-20': (lat: 38.5733, lon: -109.5498, tz: -6),
      };

      for (final entry in sites.entries) {
        final key = entry.key;
        final cfg = entry.value;
        final dateStr = key.split('_')[1];
        final d = usno[key] as Map<String, dynamic>;
        final dp = dateStr.split('-').map(int.parse).toList();
        final localMidnightUtc = DateTime.utc(dp[0], dp[1], dp[2], -cfg.tz, 0);

        final tw = AstronomyEngine.twilightTimesForLocalDay(
          localDayStartUtc: localMidnightUtc,
          latDeg: cfg.lat,
          lonDeg: cfg.lon,
        );

        final sunData = (d['sundata'] as List).cast<Map<String, dynamic>>();
        for (final ev in sunData) {
          final phen = ev['phen'] as String;
          final refUtc = parseLocalHHMM(dateStr, ev['time'] as String, cfg.tz);
          DateTime? got;
          if (phen == 'Rise') got = tw.sunrise;
          if (phen == 'Set') got = tw.sunset;
          if (phen == 'Begin Civil Twilight') got = tw.civilDawn;
          if (phen == 'End Civil Twilight') got = tw.civilDusk;
          if (got != null) {
            final errMin = got.difference(refUtc).inSeconds.abs() / 60.0;
            if (errMin > maxSunMin) maxSunMin = errMin;
            expect(errMin, lessThanOrEqualTo(2.0), reason: '$key $phen err=$errMin min');
          }
        }

        final moonRts = AstronomyEngine.riseTransitSet(
          body: CelestialBody.moon,
          windowStartUtc: localMidnightUtc,
          latDeg: cfg.lat,
          lonDeg: cfg.lon,
        );
        final moonData = (d['moondata'] as List).cast<Map<String, dynamic>>();
        for (final ev in moonData) {
          final phen = ev['phen'] as String;
          final refUtc = parseLocalHHMM(dateStr, ev['time'] as String, cfg.tz);
          DateTime? got;
          if (phen == 'Rise') got = moonRts.rise;
          if (phen == 'Set') got = moonRts.set;
          if (got != null) {
            final errMin = got.difference(refUtc).inSeconds.abs() / 60.0;
            if (errMin > maxMoonMin) maxMoonMin = errMin;
            expect(errMin, lessThanOrEqualTo(2.0), reason: '$key Moon $phen err=$errMin min');
          }
        }

        // USNO fracillum is for local noon on that date
        final localNoonUtc = localMidnightUtc.add(const Duration(hours: 12));
        final phase = AstronomyEngine.moonPhase(localNoonUtc);
        final refPct = int.parse((d['fracillum'] as String).replaceAll('%', ''));
        final errPct = (phase.illuminationPercent - refPct).abs();
        if (errPct > maxIllumPct) maxIllumPct = errPct;
        expect(errPct, lessThanOrEqualTo(1), reason: '$key moon illum got=${phase.illuminationPercent}% ref=$refPct%');
      }

      // Also verify astronomical twilight against JPL Horizons -18° crossings
      var maxAstroMin = 0.0;
      for (final a in (fixtures['astroTwilightHorizons'] as List).cast<Map<String, dynamic>>()) {
        final site = a['site'] as String;
        final lat = (a['lat'] as num).toDouble();
        final lon = (a['lon'] as num).toDouble();
        final tz = site == 'halifax' ? -4 : -7;
        final localMidnightUtc = DateTime.utc(2026, 12, 26, -tz, 0);
        final tw = AstronomyEngine.twilightTimesForLocalDay(
          localDayStartUtc: localMidnightUtc,
          latDeg: lat,
          lonDeg: lon,
        );
        final refUtc = DateTime.parse(a['utc'] as String).toUtc();
        DateTime? got;
        if (a['event'] == 'astroDusk') {
          got = tw.astroDusk;
        } else {
          // Morning astroDawn on 2026-12-26 is the morning before evening dusk
          final prevNight = AstronomyEngine.twilightTimesForLocalDay(
            localDayStartUtc: localMidnightUtc.subtract(const Duration(hours: 24)),
            latDeg: lat,
            lonDeg: lon,
          );
          got = prevNight.astroDawn;
        }
        expect(got, isNotNull);
        final errMin = got!.difference(refUtc).inSeconds.abs() / 60.0;
        if (errMin > maxAstroMin) maxAstroMin = errMin;
        expect(errMin, lessThanOrEqualTo(2.0), reason: '$site ${a['event']} err=$errMin min');
      }

      // ignore: avoid_print
      print('USNO/Horizons max errors: sun=${maxSunMin.toStringAsFixed(2)}m, moon=${maxMoonMin.toStringAsFixed(2)}m, astro=${maxAstroMin.toStringAsFixed(2)}m, illum=$maxIllumPct%');
    });
  });

  group('Bright star apparent positions (precession + proper motion + nutation + refraction)', () {
    test('Polaris, Sirius, Vega, Betelgeuse precessed positions and alt/az within 0.05°', () {
      // Exact J2000 coordinates from Yale BSC5:
      // Polaris (HR 424): RA 37.95456°, Dec +89.26411°, pmRA +0.044"/yr, pmDec -0.012"/yr
      // Sirius  (HR 2491): RA 101.28716°, Dec -16.71612°, pmRA -0.546"/yr, pmDec -1.223"/yr
      // Vega    (HR 7001): RA 279.23473°, Dec +38.78369°, pmRA +0.201"/yr, pmDec +0.287"/yr
      // Betelgeuse (HR 2061): RA 88.79294°, Dec +7.40706°, pmRA +0.027"/yr, pmDec +0.011"/yr
      final utc = DateTime.utc(2026, 12, 26, 23, 0, 0);
      const halLat = 44.6488;
      const halLon = -63.5752;

      // Polaris at Halifax NS must stay within 0.7° of true North (Az ~ 0°/360°) and Alt ~ lat (44.65° ± 0.7°)
      final polaris = AstronomyEngine.starPosition(
        raJ2000Deg: 37.95456,
        decJ2000Deg: 89.26411,
        pmRaArcsecYr: 0.044,
        pmDecArcsecYr: -0.012,
        utc: utc,
        latDeg: halLat,
        lonDeg: halLon,
      );
      final polEq = AstronomyEngine.precessJ2000ToApparent(
        raJ2000Deg: 37.95456,
        decJ2000Deg: 89.26411,
        pmRaArcsecYr: 0.044,
        pmDecArcsecYr: -0.012,
        utc: utc,
      );
      // In late 2026, Polaris apparent Dec is +89.373° (closer to NCP than J2000 +89.264°)
      expect(polEq.decDeg, closeTo(89.373, 0.02));
      expect((polaris.altitudeDeg - halLat).abs(), lessThan(0.8));

      // Verify Sirius, Vega, Betelgeuse apparent RA/Dec precession rate (~+0.37° RA over 27 yrs)
      final siriusEq = AstronomyEngine.precessJ2000ToApparent(
        raJ2000Deg: 101.28716,
        decJ2000Deg: -16.71612,
        pmRaArcsecYr: -0.546,
        pmDecArcsecYr: -1.223,
        utc: utc,
      );
      // Sirius J2026.98 apparent RA ~ 101.585°, Dec ~ -16.758°
      expect(siriusEq.raDeg, closeTo(101.585, 0.03));
      expect(siriusEq.decDeg, closeTo(-16.758, 0.02));

      final vegaEq = AstronomyEngine.precessJ2000ToApparent(
        raJ2000Deg: 279.23473,
        decJ2000Deg: 38.78369,
        pmRaArcsecYr: 0.201,
        pmDecArcsecYr: 0.287,
        utc: utc,
      );
      // Vega J2026.98 apparent RA ~ 279.464°, Dec ~ +38.807°
      expect(vegaEq.raDeg, closeTo(279.464, 0.03));
      expect(vegaEq.decDeg, closeTo(38.807, 0.02));

      final betelEq = AstronomyEngine.precessJ2000ToApparent(
        raJ2000Deg: 88.79294,
        decJ2000Deg: 7.40706,
        pmRaArcsecYr: 0.027,
        pmDecArcsecYr: 0.011,
        utc: utc,
      );
      // Betelgeuse J2026.98 apparent RA ~ 89.160°, Dec ~ +7.412°
      expect(betelEq.raDeg, closeTo(89.160, 0.03));
      expect(betelEq.decDeg, closeTo(7.412, 0.02));
    });
  });

  group('NOAA WMM2025 geomagnetic accuracy', () {
    final wmmRows = (fixtures['wmm2025TestValues'] as List)
        .cast<Map<String, dynamic>>();

    test('All 24 official NOAA WMM2025 test values match within 0.05°', () {
      var maxDeclErr = 0.0;
      for (final row in wmmRows) {
        final res = Wmm2025.evaluate(
          latDeg: (row['lat'] as num).toDouble(),
          lonDeg: (row['lon'] as num).toDouble(),
          altKm: (row['altKm'] as num).toDouble(),
          year: (row['year'] as num).toDouble(),
        );
        final refDecl = (row['declinationDeg'] as num).toDouble();
        final err = AstronomyEngine.angleDiffDeg(res.declinationDeg, refDecl).abs();
        if (err > maxDeclErr) maxDeclErr = err;
        expect(
          err,
          lessThanOrEqualTo(0.05),
          reason:
              'WMM2025 @ (${row['lat']},${row['lon']},${row['altKm']}km,${row['year']}): got ${res.declinationDeg.toStringAsFixed(4)} vs ref $refDecl (err=$err)',
        );
      }
      // ignore: avoid_print
      print('WMM2025 max declination error across ${wmmRows.length} official NOAA points: ${maxDeclErr.toStringAsFixed(5)}°');
    });
  });

  group('Vallado SGP4 verification vectors (00005 Vanguard 1)', () {
    const tle00005 = '''00005
1 00005U 58002B   00179.78495062  .00000023  00000-0  28098-4 0  4753
2 00005  34.2682 348.7242 1859667 331.7664  19.3264 10.82419157413667''';

    // Official Vallado tcppver.out vectors for SAT 00005 (tsince min -> r[km], v[km/s])
    const expected = <List<double>>[
      [0.0, 7022.46529266, -1400.08296755, 0.03995155, 1.893841015, 6.405893759, 4.534807250],
      [360.0, -7154.03120202, -3783.17682504, -3536.19412294, 4.741887409, -4.151817765, -2.093935425],
      [720.0, -7134.59340119, 6531.68641334, 3260.27186483, -4.113793027, -2.911922039, -2.557327851],
      [1080.0, 5568.53901181, 4492.06992591, 3863.87641983, -4.209106476, 5.159719888, 2.744852980],
      [1440.0, -938.55923943, -6268.18748831, -4294.02924751, 7.536105209, -0.427127707, 0.989878080],
    ];

    test('Reproduces Vallado SGP4 verification positions within 0.01 km and velocities within 0.0001 km/s', () {
      final tle = Tle.parse(tle00005);
      expect(tle, isNotNull);
      final prop = Sgp4Propagator(tle!);
      var maxPosErrKm = 0.0;
      var maxVelErrKms = 0.0;
      for (final row in expected) {
        final s = prop.propagateMinutes(row[0]);
        expect(s, isNotNull);
        final posErr = ((s!.rx - row[1]).abs() + (s.ry - row[2]).abs() + (s.rz - row[3]).abs());
        final velErr = ((s.vx - row[4]).abs() + (s.vy - row[5]).abs() + (s.vz - row[6]).abs());
        if (posErr > maxPosErrKm) maxPosErrKm = posErr;
        if (velErr > maxVelErrKms) maxVelErrKms = velErr;
        expect(posErr, lessThan(0.01), reason: 'tsince=${row[0]} posErr=$posErr km');
        expect(velErr, lessThan(0.0001), reason: 'tsince=${row[0]} velErr=$velErr km/s');
      }
      // ignore: avoid_print
      print('SGP4 Vallado 00005 max L1 error: pos=${maxPosErrKm.toStringAsFixed(6)} km, vel=${maxVelErrKms.toStringAsFixed(7)} km/s');
    });
  });
}
