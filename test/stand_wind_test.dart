import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/models/location_weather.dart';
import 'package:atlix/models/poi.dart';
import 'package:atlix/services/stand_wind_service.dart';
import 'package:atlix/widgets/stands/best_stands_sheet.dart';
import 'package:atlix/widgets/stands/good_wind_picker.dart';

Poi _stand(
  String id,
  String name, {
  String typeId = 'tree_stand',
  List<String> goodWinds = const [],
}) => Poi(
  id: id,
  typeId: typeId,
  name: name,
  latitude: 44.65,
  longitude: -63.57,
  timestamp: DateTime(2026, 11, 15, 6),
  goodWinds: goodWinds,
);

LocationWeather _sampleWeather() {
  final hourly = <HourlyWeather>[
    for (var hr = 0; hr < 48; hr++)
      HourlyWeather(
        time: DateTime(2026, 11, 15).add(Duration(hours: hr)),
        dateKey: hr < 24 ? '2026-11-15' : '2026-11-16',
        temperatureF: 40,
        weatherCode: 1,
        isDay: (hr % 24) >= 7 && (hr % 24) <= 17,
        precipitationIn: 0,
        rainIn: 0,
        snowfallIn: 0,
        windSpeedMph: 8,
        // First 6 hours NW (315), then SE (135)
        windDirectionDeg: hr < 12 ? 315 : 135,
        pressureInHg: 30.15,
      ),
  ];
  return LocationWeather(
    latitude: 44.65,
    longitude: -63.57,
    utcOffsetSeconds: -14400,
    pressureTrend: PressureTrend.rising,
    current: CurrentWeather(
      time: DateTime(2026, 11, 15, 6),
      temperatureF: 40,
      feelsLikeF: 36,
      weatherCode: 1,
      isDay: false,
      precipitationIn: 0,
      pressureInHg: 30.15,
      windSpeedMph: 8,
      windDirectionDeg: 315,
    ),
    hourly: hourly,
    daily: const [
      DailyWeather(
        dateKey: '2026-11-15',
        highF: 44,
        lowF: 32,
        weatherCode: 1,
        precipitationIn: 0,
      ),
      DailyWeather(
        dateKey: '2026-11-16',
        highF: 42,
        lowF: 30,
        weatherCode: 1,
        precipitationIn: 0,
      ),
    ],
  );
}

void main() {
  group('Poi goodWinds serialization', () {
    test('round-trips goodWinds and stays backwards compatible when absent', () {
      final withWinds = _stand('1', 'Oak Ridge', goodWinds: ['NW', 'W']);
      final json = withWinds.toJson();
      expect(json['goodWinds'], ['NW', 'W']);
      final parsed = Poi.fromJson(json);
      expect(parsed.goodWinds, ['NW', 'W']);

      final legacyJson = Map<String, dynamic>.from(json)..remove('goodWinds');
      final legacy = Poi.fromJson(legacyJson);
      expect(legacy.goodWinds, isEmpty);
    });
  });

  group('StandWindService', () {
    test('identifies stand and blind waypoint types', () {
      expect(StandWindService.isStandType('tree_stand'), isTrue);
      expect(StandWindService.isStandType('stand'), isTrue);
      expect(StandWindService.isStandType('blind'), isTrue);
      expect(StandWindService.isStandType('prepped_tree'), isTrue);
      expect(StandWindService.isStandType('coyote_stand'), isTrue);
      expect(StandWindService.isStandType('camp'), isFalse);
      expect(StandWindService.isStandType('location'), isFalse);
    });

    test('cone spread narrows and reach lengthens with stronger wind', () {
      expect(
        StandWindService.coneHalfSpreadDeg(1),
        greaterThan(StandWindService.coneHalfSpreadDeg(18)),
      );
      expect(
        StandWindService.coneReachMeters(18),
        greaterThan(StandWindService.coneReachMeters(1)),
      );
    });

    test('rates good, marginal, calm-swirl, bad, and unconfigured stands', () {
      final oak = _stand('1', 'Oak Ridge', goodWinds: ['NW', 'W']);
      final unset = _stand('2', 'Creek Blind', typeId: 'blind');

      final good = StandWindService.rateStand(
        stand: oak,
        windDirectionDeg: 315,
        windSpeedMph: 8,
      );
      expect(good.status, StandWindStatus.good);
      expect(good.downwindDeg, 135);

      final calm = StandWindService.rateStand(
        stand: oak,
        windDirectionDeg: 315,
        windSpeedMph: 1,
      );
      expect(calm.status, StandWindStatus.marginal);

      final cross = StandWindService.rateStand(
        stand: oak,
        windDirectionDeg: 0, // N is 45 deg from NW
        windSpeedMph: 8,
      );
      expect(cross.status, StandWindStatus.marginal);

      final bad = StandWindService.rateStand(
        stand: oak,
        windDirectionDeg: 135, // SE opposite NW
        windSpeedMph: 8,
      );
      expect(bad.status, StandWindStatus.bad);

      final unconfigured = StandWindService.rateStand(
        stand: unset,
        windDirectionDeg: 315,
        windSpeedMph: 8,
      );
      expect(unconfigured.status, StandWindStatus.unconfigured);
    });

    test('ranks stands best-first and computes lookahead good hours', () {
      final good = _stand('1', 'Oak Ridge', goodWinds: ['NW']);
      final bad = _stand('2', 'South Blind', typeId: 'blind', goodWinds: ['SE']);
      final unset = _stand('3', 'New Stand');
      final camp = _stand('4', 'Base Camp', typeId: 'camp');

      final ranked = StandWindService.rankStands(
        allPois: [bad, camp, unset, good],
        windDirectionDeg: 315,
        windSpeedMph: 8,
        weather: _sampleWeather(),
        atTime: DateTime(2026, 11, 15, 6),
        lookaheadHours: 12,
      );
      expect(ranked.length, 3); // camp excluded
      expect(ranked[0].stand.id, '1');
      expect(ranked[0].currentRating.status, StandWindStatus.good);
      expect(ranked[0].goodHoursInWindow, 6);
      expect(ranked[1].stand.id, '3');
      expect(ranked[2].stand.id, '2');
      expect(ranked[0].huntForecast, isNotNull);
    });

    test('generates valid GeoJSON scent cone gradient polygons pointing downwind', () {
      final oak = _stand('1', 'Oak Ridge', goodWinds: ['N']);
      // Wind FROM North (0 deg) blows South (180 deg) -> cone latitude < stand lat.
      final rating = StandWindService.rateStand(
        stand: oak,
        windDirectionDeg: 0,
        windSpeedMph: 10,
      );
      final fc = jsonDecode(StandWindService.scentConesGeoJson([rating]))
          as Map<String, dynamic>;
      final features = fc['features'] as List;
      expect(features.length, StandWindService.scentConeBands.length);

      // Outermost band carries the outline flag; inner bands do not.
      final outer = features.first as Map<String, dynamic>;
      final core = features.last as Map<String, dynamic>;
      expect(outer['properties']['status'], 'good');
      expect(outer['properties']['outline'], isTrue);
      expect(outer['properties']['band'], 0);
      expect(core['properties']['outline'], isFalse);
      expect(core['properties']['band'], StandWindService.scentConeBands.length - 1);

      final outerRing = (outer['geometry']['coordinates'] as List).first as List;
      final coreRing = (core['geometry']['coordinates'] as List).first as List;
      // Origin and closing point match stand coordinates.
      expect(outerRing.first[0], closeTo(oak.longitude, 1e-6));
      expect(outerRing.first[1], closeTo(oak.latitude, 1e-6));
      expect(outerRing.last[0], closeTo(oak.longitude, 1e-6));
      // Midpoint of arc is south of stand.
      final outerMid = outerRing[outerRing.length ~/ 2] as List;
      final coreMid = coreRing[coreRing.length ~/ 2] as List;
      expect((outerMid[1] as num).toDouble(), lessThan(oak.latitude));
      // Core band is strictly narrower in longitude and shorter in reach than outer.
      double lonSpan(List ring) {
        final lons = [for (final p in ring) (p[0] as num).toDouble()];
        return lons.reduce((a, b) => a > b ? a : b) -
            lons.reduce((a, b) => a < b ? a : b);
      }
      expect(lonSpan(coreRing), lessThan(lonSpan(outerRing) * 0.2));
      expect((coreMid[1] as num).toDouble(), greaterThan((outerMid[1] as num).toDouble()));

      // Cumulative opacity at core is much denser than the dispersed outer edge.
      double remain = 1.0;
      for (final f in features) {
        remain *= 1.0 - ((f as Map<String, dynamic>)['properties']['opacity'] as num).toDouble();
      }
      final coreAlpha = 1.0 - remain;
      final outerAlpha = (outer['properties']['opacity'] as num).toDouble();
      expect(outerAlpha, lessThan(0.12));
      expect(coreAlpha, greaterThan(0.45));
    });

    test('scent cone gradient is strictly darker at the downwind core for every status', () {
      double luminance(String hex) {
        final r = int.parse(hex.substring(1, 3), radix: 16) / 255.0;
        final g = int.parse(hex.substring(3, 5), radix: 16) / 255.0;
        final b = int.parse(hex.substring(5, 7), radix: 16) / 255.0;
        return 0.2126 * r + 0.7152 * g + 0.0722 * b;
      }

      for (final status in StandWindStatus.values) {
        final edgeHex = StandWindService.scentConeBandColor(status, 0.0);
        final midHex = StandWindService.scentConeBandColor(status, 0.5);
        final coreHex = StandWindService.scentConeBandColor(status, 1.0);
        expect(edgeHex, matches(RegExp(r'^#[0-9A-F]{6}$')));
        expect(coreHex, matches(RegExp(r'^#[0-9A-F]{6}$')));
        expect(luminance(coreHex), lessThan(luminance(midHex)), reason: status.name);
        expect(luminance(midHex), lessThan(luminance(edgeHex)), reason: status.name);
      }
    });
  });

  group('Stand UI widgets', () {
    Future<List<String>> pumpPicker(
      WidgetTester tester, {
      List<String> initial = const [],
      double? wind,
    }) async {
      final current = [...initial];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.grey[900],
            body: StatefulBuilder(
              builder: (ctx, setState) => SingleChildScrollView(
                child: GoodWindPicker(
                  selected: current,
                  currentWindDirectionDeg: wind,
                  onChanged: (next) => setState(() {
                    current
                      ..clear()
                      ..addAll(next);
                  }),
                ),
              ),
            ),
          ),
        ),
      );
      return current;
    }

    testWidgets('GoodWindPicker toggles directions and clears', (tester) async {
      final current = await pumpPicker(tester, initial: ['NW']);
      await tester.tap(find.byKey(const ValueKey('good-wind-W')));
      await tester.pumpAndSettle();
      expect(current, ['W', 'NW']);

      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();
      expect(current, isEmpty);
    });

    testWidgets('GoodWindPicker loads saved winds as selected slices', (
      tester,
    ) async {
      await pumpPicker(tester, initial: ['nw', 'W', 'N'], wind: 270);
      final handle = tester.ensureSemantics();
      for (final dir in ['N', 'W', 'NW']) {
        expect(
          tester.getSemantics(find.byKey(ValueKey('good-wind-$dir'))),
          matchesSemantics(
            isButton: true,
            hasSelectedState: true,
            isSelected: true,
            hasTapAction: true,
          ),
          reason: dir,
        );
      }
      for (final dir in ['NE', 'E', 'SE', 'S', 'SW']) {
        expect(
          tester.getSemantics(find.byKey(ValueKey('good-wind-$dir'))),
          matchesSemantics(
            isButton: true,
            hasSelectedState: true,
            isSelected: false,
            hasTapAction: true,
          ),
          reason: dir,
        );
      }
      expect(
        find.text('Good winds: N, W, NW · Current wind W'),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('GoodWindPicker supports multi-select and deselect', (
      tester,
    ) async {
      final current = await pumpPicker(tester);
      for (final dir in ['S', 'SE', 'E']) {
        await tester.tap(find.byKey(ValueKey('good-wind-$dir')));
        await tester.pumpAndSettle();
      }
      expect(current, ['E', 'SE', 'S']);
      await tester.tap(find.byKey(const ValueKey('good-wind-SE')));
      await tester.pumpAndSettle();
      expect(current, ['E', 'S']);
      expect(find.text('Good winds: E, S'), findsOneWidget);
    });

    testWidgets('GoodWindPicker wedge taps toggle the slice under the finger', (
      tester,
    ) async {
      final current = await pumpPicker(tester);
      final rose = tester.getRect(find.byType(CustomPaint).last);
      final c = rose.center;
      final r = rose.width / 2 * 0.85;
      // Tap the outer part of the east wedge, away from its label target.
      await tester.tapAt(Offset(c.dx + r, c.dy));
      await tester.pumpAndSettle();
      expect(current, ['E']);
      // Tap the outer part of the south-west wedge.
      await tester.tapAt(Offset(c.dx - r * 0.7071, c.dy + r * 0.7071));
      await tester.pumpAndSettle();
      expect(current, ['E', 'SW']);
      // The centre hub does nothing.
      await tester.tapAt(c);
      await tester.pumpAndSettle();
      expect(current, ['E', 'SW']);
    });

    testWidgets('GoodWindPicker slice targets are at least 44 pt', (
      tester,
    ) async {
      await pumpPicker(tester);
      for (final dir in StandWindService.compassDirections) {
        final size = tester.getSize(find.byKey(ValueKey('good-wind-$dir')));
        expect(size.width, greaterThanOrEqualTo(44), reason: dir);
        expect(size.height, greaterThanOrEqualTo(44), reason: dir);
      }
    });

    testWidgets('BestStandsSheet ranks stands and Pro-gates forecast slots', (
      tester,
    ) async {
      var upgraded = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BestStandsSheet(
              allPois: [
                _stand('1', 'Oak Ridge', goodWinds: ['NW']),
                _stand('2', 'South Blind', typeId: 'blind', goodWinds: ['SE']),
              ],
              windDirectionDeg: 315,
              windSpeedMph: 8,
              weather: _sampleWeather(),
              isPro: false,
              onUpgrade: () => upgraded = true,
              onSelectStand: (_) {},
              now: DateTime(2026, 11, 15, 6),
            ),
          ),
        ),
      );
      expect(find.text('Best Stands Now'), findsOneWidget);
      expect(find.text('Oak Ridge'), findsOneWidget);
      expect(find.text('South Blind'), findsOneWidget);
      expect(find.text('1 of 2 stands good for current wind'), findsOneWidget);

      // Tapping a future forecast slot as a free user triggers onUpgrade.
      await tester.tap(find.byKey(const ValueKey('best-stands-slot-tomorrowAm')));
      await tester.pumpAndSettle();
      expect(upgraded, isTrue);
    });
  });

  group('goodWindTicksGeoJson', () {
    List<Map<String, dynamic>> features(String json) => [
      for (final f in (jsonDecode(json)['features'] as List))
        Map<String, dynamic>.from(f as Map),
    ];

    test('emits one tick per picked good wind, on that wind bearing', () {
      final json = StandWindService.goodWindTicksGeoJson([
        _stand('1', 'Oak Ridge', goodWinds: ['NW', 'W', 'N']),
      ]);
      final fs = features(json);
      expect(fs, hasLength(3));
      final byDir = {for (final f in fs) f['properties']['dir'] as String: f};
      expect(byDir.keys.toSet(), {'N', 'NW', 'W'});
      expect(byDir['N']!['properties']['bearing'], 0);
      expect(byDir['NW']!['properties']['bearing'], 315);
      expect(byDir['W']!['properties']['bearing'], 270);
      for (final f in fs) {
        expect(f['properties']['id'], '1');
        expect(f['geometry']['coordinates'], [-63.57, 44.65]);
      }
    });

    test('marks only the tick matching the current wind sector', () {
      final stands = [
        _stand('1', 'Oak Ridge', goodWinds: ['NW', 'W', 'N']),
      ];
      // 280 degrees is a west wind (sector 247.5 to 292.5).
      final fs = features(
        StandWindService.goodWindTicksGeoJson(stands, windDirectionDeg: 280),
      );
      final current = [
        for (final f in fs)
          if (f['properties']['current'] == true) f['properties']['dir'],
      ];
      expect(current, ['W']);

      // A south wind matches none of this stand's good winds.
      final south = features(
        StandWindService.goodWindTicksGeoJson(stands, windDirectionDeg: 180),
      );
      expect(south.every((f) => f['properties']['current'] == false), isTrue);
    });

    test('marks no tick current when the wind is unknown', () {
      final fs = features(
        StandWindService.goodWindTicksGeoJson([
          _stand('1', 'Oak Ridge', goodWinds: ['N']),
        ]),
      );
      expect(fs.single['properties']['current'], isFalse);
    });

    test('skips stands without good winds and non-stand waypoints', () {
      final fs = features(
        StandWindService.goodWindTicksGeoJson([
          _stand('1', 'New Blind', typeId: 'blind'),
          _stand('2', 'Truck', typeId: 'parking', goodWinds: ['N']),
          _stand(
            '3',
            'Coyote',
            typeId: 'coyote_stand',
            goodWinds: ['ne', 'NE'],
          ),
        ], windDirectionDeg: 45),
      );
      expect(fs, hasLength(1));
      expect(fs.single['properties']['id'], '3');
      expect(fs.single['properties']['dir'], 'NE');
      expect(fs.single['properties']['current'], isTrue);
    });

    test('reflects edited good winds', () {
      final before = _stand('1', 'Oak Ridge', goodWinds: ['N']);
      final after = before.copyWith(goodWinds: ['S', 'SE']);
      expect(
        features(
          StandWindService.goodWindTicksGeoJson([before]),
        ).map((f) => f['properties']['dir']),
        ['N'],
      );
      expect(
        features(
          StandWindService.goodWindTicksGeoJson([after]),
        ).map((f) => f['properties']['dir']),
        ['SE', 'S'],
      );
    });
  });
}
