import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/models/gpx_route.dart';
import 'package:atlix/models/hunting_spot.dart';
import 'package:atlix/models/poi.dart';
import 'package:atlix/services/stand_wind_service.dart';
import 'package:atlix/services/sun_moon_calc.dart';
import 'package:atlix/services/units_service.dart';
import 'package:atlix/widgets/stands/hunting_spot_map_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('HuntingSpotMapCard renders summary, toggles all & individual layers, and expands assets', (
    tester,
  ) async {
    final stand = Poi(
      id: 'stand_1',
      typeId: 'tree_stand',
      name: 'North Oak Stand',
      latitude: 44.651,
      longitude: -63.569,
      timestamp: DateTime.utc(2026, 10, 1),
      goodWinds: const ['NW', 'W'],
    );
    final parking = Poi(
      id: 'park_1',
      typeId: 'parking',
      name: 'Gate Pullout',
      latitude: 44.650,
      longitude: -63.570,
      timestamp: DateTime.utc(2026, 10, 1),
    );
    final cam = Poi(
      id: 'cam_1',
      typeId: 'trail_cam',
      name: 'Ridge Cam',
      latitude: 44.652,
      longitude: -63.568,
      timestamp: DateTime.utc(2026, 10, 1),
    );
    final walkIn = GpxRoute(
      id: 'route_1',
      name: 'North Creek Walk-In',
      segments: const [
        [
          GpxPoint(lat: 44.650, lon: -63.570),
          GpxPoint(lat: 44.651, lon: -63.569),
        ],
      ],
      importedAt: DateTime.utc(2026, 10, 1),
      targetPoiId: 'stand_1',
      isWalkIn: true,
    );
    var spot = HuntingSpot(
      id: 'spot_stand_1',
      standPoiId: 'stand_1',
      parkingPoiId: 'park_1',
      walkInRouteId: 'route_1',
      linkedPoiIds: const ['cam_1'],
      measurements: [
        SpotMeasurement(
          id: 'm1',
          label: 'To food plot',
          points: const [
            SpotPoint(lat: 44.651, lon: -63.569),
            SpotPoint(lat: 44.652, lon: -63.568),
          ],
          totalMeters: 140,
          createdAt: DateTime.utc(2026, 10, 2),
        ),
      ],
      ballisticSolutions: [
        SpotBallisticSolution(
          id: 'b1',
          label: 'Ridge crossing',
          rifleName: '.308 Win',
          rangeYards: 225,
          shotAngleDeg: 0,
          dropInches: -4.2,
          dropMoa: 1.8,
          dropClicks: 7,
          windDriftInches: 2.0,
          windDriftMoa: 0.9,
          windDriftClicks: 4,
          createdAt: DateTime.utc(2026, 10, 2),
        ),
      ],
      createdAt: DateTime.utc(2026, 10, 1),
      updatedAt: DateTime.utc(2026, 10, 2),
    );

    final rating = StandWindService.rateStand(
      stand: stand,
      windDirectionDeg: 270,
      windSpeedMph: 10,
    );
    final sunTimes = SunMoonCalc.sunTimes(
      DateTime(2026, 10, 15),
      stand.latitude,
      stand.longitude,
    );

    var shared = 0;
    var closed = 0;
    await tester.pumpWidget(
      BlocProvider(
        create: (_) => UnitsCubit(UnitsService()),
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: StatefulBuilder(
                builder: (context, setState) => HuntingSpotMapCard(
                  spot: spot,
                  stand: stand,
                  parkingPoi: parking,
                  walkInRoute: walkIn,
                  linkedPois: [cam],
                  windRating: rating,
                  sunTimes: sunTimes,
                  onVisibilityChanged: (v) =>
                      setState(() => spot = spot.copyWith(visibility: v)),
                  onFocusSpot: () {},
                  onEditGoodWinds: () {},
                  onManageLinkedPois: () {},
                  onShareSpot: () => shared++,
                  onClose: () => closed++,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('North Oak Stand'), findsOneWidget);
    expect(find.text('Good Wind'), findsOneWidget);
    expect(find.byKey(const ValueKey('spot-card-sun-times')), findsOneWidget);
    expect(find.text('Hide All'), findsOneWidget);

    // Hide all turns everything off
    await tester.tap(find.byKey(const ValueKey('spot-card-toggle-all')));
    await tester.pump();
    expect(spot.visibility, HuntingSpotVisibility.allOff);
    expect(find.text('Show All'), findsOneWidget);

    // Show all turns everything back on
    await tester.tap(find.byKey(const ValueKey('spot-card-toggle-all')));
    await tester.pump();
    expect(spot.visibility, HuntingSpotVisibility.allOn);

    // Toggle individual measurements layer off
    await tester.tap(find.byKey(const ValueKey('spot-toggle-measurements')));
    await tester.pump();
    expect(spot.visibility.showMeasurements, isFalse);

    // Expand assets drawer
    await tester.tap(find.byKey(const ValueKey('spot-card-expand')));
    await tester.pump();
    expect(find.textContaining('North Creek Walk-In'), findsOneWidget);
    expect(find.textContaining('Gate Pullout'), findsOneWidget);
    expect(find.textContaining('Ridge Cam'), findsOneWidget);
    expect(find.textContaining('To food plot'), findsOneWidget);
    expect(find.textContaining('Ridge crossing'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('spot-card-share')));
    await tester.tap(find.byKey(const ValueKey('spot-card-close')));
    expect(shared, 1);
    expect(closed, 1);
  });

  testWidgets('sunrise and sunset use the stand location UTC offset', (
    tester,
  ) async {
    final stand = Poi(
      id: 'stand_tz',
      typeId: 'tree_stand',
      name: 'West Ridge',
      latitude: 44.651,
      longitude: -63.569,
      timestamp: DateTime.utc(2026, 10, 1),
    );
    final spot = HuntingSpot(
      id: 'spot_tz',
      standPoiId: 'stand_tz',
      createdAt: DateTime.utc(2026, 10, 1),
      updatedAt: DateTime.utc(2026, 10, 1),
    );
    final sunTimes = SunTimes(
      solarNoon: DateTime.utc(2026, 10, 15, 15, 45),
      sunrise: DateTime.utc(2026, 10, 15, 10, 30),
      sunset: DateTime.utc(2026, 10, 15, 21, 5),
    );

    Future<void> pumpWithOffset(int offset) => tester.pumpWidget(
      BlocProvider(
        create: (_) => UnitsCubit(UnitsService()),
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: HuntingSpotMapCard(
              spot: spot,
              stand: stand,
              sunTimes: sunTimes,
              utcOffsetSeconds: offset,
              onVisibilityChanged: (_) {},
              onFocusSpot: () {},
              onEditGoodWinds: () {},
              onManageLinkedPois: () {},
              onShareSpot: () {},
              onClose: () {},
            ),
          ),
        ),
      ),
    );

    String sunText() => tester
        .widget<Text>(find.byKey(const ValueKey('spot-card-sun-times')))
        .data!;

    await pumpWithOffset(-3 * 3600);
    expect(sunText(), contains('7:30 AM'));
    expect(sunText(), contains('6:05 PM'));

    await pumpWithOffset(-7 * 3600);
    expect(sunText(), contains('3:30 AM'));
    expect(sunText(), contains('2:05 PM'));
  });
}
