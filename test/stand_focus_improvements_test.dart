import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/services/units_service.dart';
import 'package:atlix/models/gpx_route.dart';
import 'package:atlix/models/hunting_spot.dart';
import 'package:atlix/models/poi.dart';
import 'package:atlix/services/elevation_service.dart';
import 'package:atlix/services/gpx/route_math.dart';
import 'package:atlix/services/stand_wind_service.dart';
import 'package:atlix/services/stands/stand_focus_helper.dart';
import 'package:atlix/widgets/gpx/elevation_profile_chart.dart';
import 'package:atlix/widgets/stands/hunting_spot_map_card.dart';
import 'package:atlix/widgets/stands/stand_route_detail_sheet.dart';

class _FakeElevationService extends ElevationService {
  final List<double>? result;
  int calls = 0;

  _FakeElevationService(this.result);

  @override
  Future<List<double>?> getElevationsMetersOrNull(
    List<(double, double)> points, {
    int maxSamples = 80,
  }) async {
    calls++;
    return result;
  }
}

Poi _poi(String id, {String typeId = 'deer_sign', String? name}) => Poi(
  id: id,
  typeId: typeId,
  latitude: 44.65,
  longitude: -63.57,
  name: name ?? id,
  timestamp: DateTime(2027, 1, 1),
);

GpxRoute _route({bool withElevation = false}) => GpxRoute(
  id: 'route-1',
  name: 'Ridge Walk-In',
  importedAt: DateTime(2027, 1, 1),
  segments: [
    [
      GpxPoint(
        lat: 44.6500,
        lon: -63.5700,
        elevationMeters: withElevation ? 100.0 : null,
      ),
      GpxPoint(
        lat: 44.6520,
        lon: -63.5700,
        elevationMeters: withElevation ? 145.0 : null,
      ),
      GpxPoint(
        lat: 44.6540,
        lon: -63.5700,
        elevationMeters: withElevation ? 125.0 : null,
      ),
    ],
  ],
);

Widget _wrap(Widget child) => BlocProvider<UnitsCubit>(
  create: (_) => UnitsCubit(UnitsService(), countryCode: 'US'),
  child: MaterialApp(
    theme: ThemeData.dark().copyWith(
      textTheme: ThemeData.dark().textTheme.apply(fontFamily: 'Roboto'),
    ),
    home: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  setUpAll(() async {
    var dir = File(Platform.resolvedExecutable).parent;
    for (var i = 0; i < 6; i++) {
      final fonts = Directory('${dir.path}/bin/cache/artifacts/material_fonts');
      if (fonts.existsSync()) {
        final loader = FontLoader('Roboto');
        for (final name in ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']) {
          loader.addFont(
            Future.value(
              ByteData.sublistView(
                File('${fonts.path}/$name').readAsBytesSync(),
              ),
            ),
          );
        }
        await loader.load();
        return;
      }
      dir = dir.parent;
    }
  });

  final now = DateTime(2027, 1, 1);
  final stand = _poi('stand-1', typeId: 'tree_stand', name: 'North Ridge Stand');
  final parking = _poi('park-1', typeId: 'parking', name: 'Gate Parking');
  final linked = _poi('cam-1', typeId: 'trail_camera', name: 'Oak Trail Cam');
  final unrelated = _poi('other-1', typeId: 'camp', name: 'Far Camp');

  HuntingSpot makeSpot({HuntingSpotVisibility vis = HuntingSpotVisibility.allOn}) =>
      HuntingSpot(
        id: 'spot-1',
        standPoiId: stand.id,
        parkingPoiId: parking.id,
        walkInRouteId: 'route-1',
        linkedPoiIds: [linked.id],
        visibility: vis,
        createdAt: now,
        updatedAt: now,
      );

  group('Item 8: Stand focus POI filtering and clean icon emphasis (no rings)', () {
    test('hides non-associated POIs and shows stand + visible assets', () {
      final spot = makeSpot();
      expect(isPoiVisibleForHuntingSpot(stand, spot), isTrue);
      expect(isPoiVisibleForHuntingSpot(parking, spot), isTrue);
      expect(isPoiVisibleForHuntingSpot(linked, spot), isTrue);
      expect(isPoiVisibleForHuntingSpot(unrelated, spot), isFalse);
    });

    test('respects showParking and showLinkedPois toggles', () {
      final spot = makeSpot(
        vis: HuntingSpotVisibility.allOn.copyWith(
          showParking: false,
          showLinkedPois: false,
        ),
      );
      expect(isPoiVisibleForHuntingSpot(stand, spot), isTrue);
      expect(isPoiVisibleForHuntingSpot(parking, spot), isFalse);
      expect(isPoiVisibleForHuntingSpot(linked, spot), isFalse);
    });

    test('emphasizes stand and associated assets via icon size, restores on exit', () {
      final spot = makeSpot();
      const base = 0.9;
      expect(poiIconSizeForHuntingSpot(stand, spot, base), closeTo(base * 1.25, 1e-6));
      expect(poiIconSizeForHuntingSpot(parking, spot, base), closeTo(base * 1.1, 1e-6));
      expect(poiIconSizeForHuntingSpot(linked, spot, base), closeTo(base * 1.1, 1e-6));
      expect(poiIconSizeForHuntingSpot(unrelated, spot, base), closeTo(base, 1e-6));
      expect(poiIconSizeForHuntingSpot(stand, null, base), closeTo(base, 1e-6));
    });
  });

  group('Item 4: StandRouteElevationLoader uses real data and never invents', () {
    test('uses embedded GPX elevation without network calls', () async {
      final fake = _FakeElevationService([10, 20, 30]);
      final loader = StandRouteElevationLoader(elevationService: fake);
      final profile = await loader.loadProfile(_route(withElevation: true));
      expect(fake.calls, 0);
      expect(profile.hasElevation, isTrue);
      expect(profile.elevationGainMeters, closeTo(45.0, 0.1));
      expect(profile.elevationLossMeters, closeTo(20.0, 0.1));
    });

    test('fetches real terrain elevations when missing and caches by route', () async {
      final fake = _FakeElevationService([200.0, 260.0, 235.0]);
      final loader = StandRouteElevationLoader(elevationService: fake);
      final r = _route(withElevation: false);
      final p1 = await loader.loadProfile(r);
      expect(fake.calls, 1);
      expect(p1.hasElevation, isTrue);
      expect(p1.elevationGainMeters, closeTo(60.0, 0.1));
      expect(p1.elevationLossMeters, closeTo(25.0, 0.1));

      final p2 = await loader.loadProfile(r);
      expect(fake.calls, 1); // served from cache
      expect(p2.elevationGainMeters, closeTo(60.0, 0.1));
    });

    test('returns hasElevation=false when offline instead of inventing data', () async {
      final fake = _FakeElevationService(null);
      final loader = StandRouteElevationLoader(elevationService: fake);
      final profile = await loader.loadProfile(_route(withElevation: false));
      expect(profile.hasElevation, isFalse);
      expect(profile.totalDistanceMeters, greaterThan(400));
    });
  });

  group('Items 2, 4, 7: HuntingSpotMapCard minimize, walk-in summary & thermals', () {
    testWidgets('minimizes to compact bar and expands back', (tester) async {
      bool? lastMinimized;
      await tester.pumpWidget(
        _wrap(
          HuntingSpotMapCard(
            spot: makeSpot(),
            stand: stand,
            windRating: StandWindRating(
              stand: stand,
              status: StandWindStatus.good,
              windDirectionDeg: 315,
              windSpeedMph: 8,
              reason: 'NW wind matches good winds',
            ),
            onVisibilityChanged: (_) {},
            onFocusSpot: () {},
            onEditGoodWinds: () {},
            onManageLinkedPois: () {},
            onShareSpot: () {},
            onClose: () {},
            onMinimizedChanged: (v) => lastMinimized = v,
          ),
        ),
      );

      expect(find.byKey(const ValueKey('hunting-spot-map-card')), findsOneWidget);
      expect(find.byKey(const ValueKey('spot-card-minimize')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('spot-card-minimize')));
      await tester.pumpAndSettle();

      expect(lastMinimized, isTrue);
      expect(find.byKey(const ValueKey('hunting-spot-map-card-minimized')), findsOneWidget);
      expect(find.text('North Ridge Stand'), findsOneWidget);
      expect(find.text(StandWindStatus.good.label), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('spot-card-expand-card')));
      await tester.pumpAndSettle();

      expect(lastMinimized, isFalse);
      expect(find.byKey(const ValueKey('hunting-spot-map-card')), findsOneWidget);
    });

    for (final screenWidth in [390.0, 320.0]) {
      testWidgets(
        'expanded header keeps the stand name readable at ${screenWidth.toInt()} pt',
        (tester) async {
          tester.view.physicalSize = Size(screenWidth, 844);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(
            _wrap(
              // Map overlay insets the card 12 pt on each side.
              SizedBox(
                width: screenWidth - 24,
                child: HuntingSpotMapCard(
                  spot: makeSpot(),
                  stand: stand,
                  windRating: StandWindRating(
                    stand: stand,
                    status: StandWindStatus.good,
                    windDirectionDeg: 315,
                    windSpeedMph: 8,
                    reason: 'NW wind matches good winds',
                  ),
                  onVisibilityChanged: (_) {},
                  onFocusSpot: () {},
                  onEditGoodWinds: () {},
                  onManageLinkedPois: () {},
                  onShareSpot: () {},
                  onClose: () {},
                ),
              ),
            ),
          );

          expect(tester.takeException(), isNull);
          final titleFinder = find.byKey(const ValueKey('spot-card-title'));
          expect(titleFinder, findsOneWidget);
          final paragraph = tester.renderObject<RenderParagraph>(titleFinder);
          expect(
            paragraph.didExceedMaxLines,
            isFalse,
            reason: 'stand name should not be truncated',
          );

          // The wind badge sits under the name, not beside it.
          final titleRect = tester.getRect(titleFinder);
          final badgeRect = tester.getRect(
            find.text(StandWindStatus.good.label),
          );
          expect(badgeRect.top, greaterThanOrEqualTo(titleRect.bottom));

          // All header actions stay on the card.
          for (final key in [
            'spot-card-focus',
            'spot-card-share',
            'spot-card-minimize',
            'spot-card-close',
          ]) {
            final r = tester.getRect(find.byKey(ValueKey(key)));
            expect(r.right, lessThanOrEqualTo(screenWidth));
            expect(r.left, greaterThanOrEqualTo(0));
          }
        },
      );
    }

    testWidgets('shows Thermals button next to Winds and toggles callback', (tester) async {
      var thermalsTapped = 0;
      await tester.pumpWidget(
        _wrap(
          HuntingSpotMapCard(
            spot: makeSpot(),
            stand: stand,
            thermalsEnabled: true,
            onToggleThermals: () => thermalsTapped++,
            onVisibilityChanged: (_) {},
            onFocusSpot: () {},
            onEditGoodWinds: () {},
            onManageLinkedPois: () {},
            onShareSpot: () {},
            onClose: () {},
          ),
        ),
      );

      final thermalsBtn = find.byKey(const ValueKey('spot-card-toggle-thermals'));
      expect(thermalsBtn, findsOneWidget);
      expect(find.byKey(const ValueKey('spot-card-edit-winds')), findsOneWidget);
      await tester.tap(thermalsBtn);
      expect(thermalsTapped, 1);
    });

    testWidgets('shows walk-in route elevation summary strip and opens detail callback', (tester) async {
      final route = _route(withElevation: true);
      final profile = RouteProfile.fromRoute(route);
      var detailsTapped = 0;
      await tester.pumpWidget(
        _wrap(
          HuntingSpotMapCard(
            spot: makeSpot(),
            stand: stand,
            walkInRoute: route,
            walkInProfile: profile,
            onShowWalkInDetails: () => detailsTapped++,
            onVisibilityChanged: (_) {},
            onFocusSpot: () {},
            onEditGoodWinds: () {},
            onManageLinkedPois: () {},
            onShareSpot: () {},
            onClose: () {},
          ),
        ),
      );

      final strip = find.byKey(const ValueKey('spot-card-walkin-summary'));
      expect(strip, findsOneWidget);
      expect(find.textContaining('Walk-in · '), findsOneWidget);
      expect(find.textContaining('+'), findsOneWidget);
      await tester.tap(strip);
      expect(detailsTapped, 1);
    });

    testWidgets('StandRouteDetailSheet shows elevation stats and chart when available', (tester) async {
      final route = _route(withElevation: true);
      final profile = RouteProfile.fromRoute(route);
      await tester.pumpWidget(
        _wrap(
          StandRouteDetailSheet(
            route: route,
            profile: profile,
          ),
        ),
      );

      expect(find.byKey(const ValueKey('stand-route-stat-distance')), findsOneWidget);
      expect(find.byKey(const ValueKey('stand-route-stat-gain')), findsOneWidget);
      expect(find.byKey(const ValueKey('stand-route-stat-loss')), findsOneWidget);
      expect(find.byKey(const ValueKey('stand-route-stat-range')), findsOneWidget);
      expect(find.byType(ElevationProfileChart), findsOneWidget);
    });

    testWidgets('StandRouteDetailSheet shows offline message when elevation unavailable', (tester) async {
      final route = _route(withElevation: false);
      await tester.pumpWidget(
        _wrap(
          StandRouteDetailSheet(
            route: route,
            profile: RouteProfile.fromRoute(route),
          ),
        ),
      );

      expect(find.byKey(const ValueKey('stand-route-stat-distance')), findsOneWidget);
      expect(find.byKey(const ValueKey('stand-route-no-elevation')), findsOneWidget);
      expect(find.byType(ElevationProfileChart), findsNothing);
    });
  });
}
