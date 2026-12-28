import 'dart:io';

import 'package:atlix/ballistics/pattern_engine.dart';
import 'package:atlix/blocs/activity_profile_cubit.dart';
import 'package:atlix/blocs/gpx_route_cubit.dart';
import 'package:atlix/blocs/hike_track_cubit.dart';
import 'package:atlix/blocs/plant_cubit.dart';
import 'package:atlix/blocs/profile_cubit.dart';
import 'package:atlix/blocs/shooter_origin_cubit.dart';
import 'package:atlix/blocs/shotgun_pattern_cubit.dart';
import 'package:atlix/blocs/shown_hike_cubit.dart';
import 'package:atlix/blocs/solution_cubit.dart';
import 'package:atlix/blocs/subscription_cubit.dart';
import 'package:atlix/blocs/track_cubit.dart';
import 'package:atlix/blocs/trip_session_cubit.dart';
import 'package:atlix/blocs/units_cubit.dart';
import 'package:atlix/screens/map/map_screen.dart';
import 'package:atlix/services/activity_profile_service.dart';
import 'package:atlix/services/elevation_service.dart';
import 'package:atlix/services/gpx/gpx_route_service.dart';
import 'package:atlix/services/hike_track_service.dart';
import 'package:atlix/services/plant_classifier.dart';
import 'package:atlix/services/plant_reranker.dart';
import 'package:atlix/services/plant_service.dart';
import 'package:atlix/services/profile_service.dart';
import 'package:atlix/services/shotgun_service.dart';
import 'package:atlix/services/subscription_service.dart';
import 'package:atlix/services/track_detector.dart';
import 'package:atlix/services/track_service.dart';
import 'package:atlix/services/trip_service.dart';
import 'package:atlix/services/units_service.dart';
import 'package:atlix/services/weather_service.dart';
import 'package:atlix/widgets/map_brand_mark.dart';
import 'package:atlix/widgets/map_hud_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

// With the banner ad below the map, the Atlix Outdoors brand mark must sit
// on the same line as the Mapbox wordmark, and the Tools / Map Controls
// buttons must keep the same height above that line as without the banner.

late Directory _hiveDir;

void _mockChannels(WidgetTester tester) {
  final msgr = tester.binding.defaultBinaryMessenger;
  for (final c in [
    'flutter.baseflow.com/geolocator',
    'flutter.baseflow.com/geolocator_android',
    'plugins.flutter.io/google_mobile_ads',
    'flutter/platform_views',
    'com.llfbandit.app_links/events',
    'hemanthraj/flutter_compass',
    'plugins.flutter.io/path_provider',
  ]) {
    msgr.setMockMethodCallHandler(MethodChannel(c), (call) async {
      if (call.method == 'isLocationServiceEnabled') return false;
      if (call.method == 'checkPermission') return 0;
      if (call.method.startsWith('get')) return _hiveDir.path;
      return null;
    });
  }
}

class _UnavailableStore implements InAppPurchase {
  @override
  Future<bool> isAvailable() async => false;

  @override
  Stream<List<PurchaseDetails>> get purchaseStream =>
      const Stream<List<PurchaseDetails>>.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

late SubscriptionService _subs;

const _bannerKey = Key('test-banner-slot');

Widget _mapApp({Widget? bannerSlot}) {
  return MultiBlocProvider(
    providers: [
      BlocProvider(create: (_) => ProfileCubit(ProfileService())..load()),
      BlocProvider(
        create: (_) => ActivityProfileCubit(ActivityProfileService())..load(),
      ),
      BlocProvider(
        create: (_) => SolutionCubit(
          weatherService: WeatherService(),
          elevationService: ElevationService(),
        ),
      ),
      BlocProvider(create: (_) => UnitsCubit(UnitsService())..load()),
      BlocProvider(create: (_) => ShooterOriginCubit()),
      BlocProvider(create: (_) => SubscriptionCubit(_subs)..load()),
      BlocProvider(
        create: (_) =>
            TrackCubit(detector: TrackDetector(), service: TrackService()),
      ),
      BlocProvider(
        create: (_) => PlantCubit(
          classifier: PlantClassifier(),
          service: PlantService(),
          reranker: PlantReranker(),
        ),
      ),
      BlocProvider(
        create: (_) => HikeTrackCubit(
          service: HikeTrackService(),
          tripService: TripService(),
        ),
      ),
      BlocProvider(create: (_) => ShownHikeCubit()),
      BlocProvider(
        create: (_) => GpxRouteCubit(service: GpxRouteService())..load(),
      ),
      BlocProvider(
        create: (ctx) => TripSessionCubit(
          trips: TripService(),
          gpxRoutes: ctx.read<GpxRouteCubit>(),
        ),
      ),
      BlocProvider(
        create: (_) => ShotgunPatternCubit(
          engine: PatternEngine(),
          service: ShotgunService(),
        ),
      ),
    ],
    child: MaterialApp(home: MapScreen(debugBannerSlot: bannerSlot)),
  );
}

Future<void> _pumpMap(
  WidgetTester tester, {
  required Size screen,
  required EdgeInsets safe,
  Widget? bannerSlot,
}) async {
  tester.view.physicalSize = screen * 3;
  tester.view.devicePixelRatio = 3;
  final fp = FakeViewPadding(
    top: safe.top * 3,
    bottom: safe.bottom * 3,
    left: safe.left * 3,
    right: safe.right * 3,
  );
  tester.view.padding = fp;
  tester.view.viewPadding = fp;
  addTearDown(tester.view.reset);
  _mockChannels(tester);
  _subs = SubscriptionService(iap: _UnavailableStore());
  await _subs.init();
  await tester.pumpWidget(_mapApp(bannerSlot: bannerSlot));
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _disposeMap(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 30));
  while (tester.takeException() != null) {}
}

/// Bottom edge of the map area: the top of the banner slot when the banner
/// is shown, otherwise the bottom of the screen.
double _mapBottom(WidgetTester tester, {required bool banner}) => banner
    ? tester.getRect(find.byKey(_bannerKey)).top
    : tester.view.physicalSize.height / tester.view.devicePixelRatio;

/// Where the Mapbox wordmark's bottom edge sits above the map's bottom edge
/// on iOS: the view's own bottom safe-area inset (0 once the banner lifts
/// the map above the home indicator) plus the ornament margin.
double _mapboxLogoBottomAboveMapBottom({
  required bool banner,
  required double safeBottom,
}) =>
    (banner ? 0 : safeBottom) + kMapOrnamentMargin;

class _Case {
  const _Case(this.name, this.screen, this.safe, this.bannerHeight);
  final String name;
  final Size screen;
  final EdgeInsets safe;
  final double bannerHeight;
}

const _cases = [
  // iPhone 16e portrait: anchored adaptive banner.
  _Case(
    'portrait',
    Size(390, 844),
    EdgeInsets.only(top: 47, bottom: 34),
    66,
  ),
  // iPhone 16e landscape: slim fixed 320x50 banner, 21 pt home indicator.
  _Case(
    'landscape',
    Size(844, 390),
    EdgeInsets.only(bottom: 21, left: 47, right: 47),
    50,
  ),
];

void main() {
  setUp(() async {
    _hiveDir = Directory.systemTemp.createTempSync('atlix_banner_align');
    Hive.init(_hiveDir.path);
    await Hive.openBox<dynamic>(SubscriptionService.subscriptionBoxName);
  });

  test('mapAreaPadding drops only the bottom inset while the banner shows', () {
    const p = EdgeInsets.only(top: 47, bottom: 34, left: 3, right: 4);
    expect(mapAreaPadding(p, bannerVisible: false), p);
    expect(
      mapAreaPadding(p, bannerVisible: true),
      const EdgeInsets.only(top: 47, left: 3, right: 4),
    );
  });

  for (final c in _cases) {
    testWidgets(
      '${c.name}: without the banner the brand mark and buttons keep the '
      'safe-area layout',
      (tester) async {
        await _pumpMap(tester, screen: c.screen, safe: c.safe);
        final mapBottom = _mapBottom(tester, banner: false);
        final mark = tester.getRect(find.byKey(kMapBrandMarkKey));
        final logoBottom =
            mapBottom -
            _mapboxLogoBottomAboveMapBottom(
              banner: false,
              safeBottom: c.safe.bottom,
            );
        // Brand mark centred on the wordmark.
        expect(
          mark.center.dy,
          closeTo(logoBottom - kMapLogoHeight / 2, 0.01),
        );
        final expectedButtons =
            mapBottom - sideButtonsBottom(c.safe);
        for (final k in ['map-tools-button', 'map-controls-button']) {
          expect(
            tester.getRect(find.byKey(Key(k))).bottom,
            closeTo(expectedButtons, 0.01),
            reason: k,
          );
        }
        await _disposeMap(tester);
      },
    );

    testWidgets(
      '${c.name}: with the banner the brand mark lines up with the Mapbox '
      'wordmark and the buttons keep their spacing above it',
      (tester) async {
        await _pumpMap(
          tester,
          screen: c.screen,
          safe: c.safe,
          bannerSlot: SizedBox(
            key: _bannerKey,
            width: c.screen.width,
            height: c.bannerHeight,
          ),
        );
        expect(find.byKey(_bannerKey), findsOneWidget);
        final mapBottom = _mapBottom(tester, banner: true);
        // The banner's SafeArea keeps the slot above the bottom inset.
        expect(
          tester.getRect(find.byKey(_bannerKey)).bottom,
          closeTo(c.screen.height - c.safe.bottom, 0.01),
        );

        final mark = tester.getRect(find.byKey(kMapBrandMarkKey));
        final logoBottom =
            mapBottom -
            _mapboxLogoBottomAboveMapBottom(
              banner: true,
              safeBottom: c.safe.bottom,
            );
        expect(
          mark.center.dy,
          closeTo(logoBottom - kMapLogoHeight / 2, 0.01),
          reason: 'Atlix brand mark must be centred on the Mapbox wordmark',
        );
        expect(
          mark.bottom,
          closeTo(
            mapBottom - mapBrandMarkBottom(EdgeInsets.zero),
            0.01,
          ),
        );

        // Same gap between the buttons and the ornament strip as with no
        // banner and no bottom inset.
        final expectedButtons =
            mapBottom - sideButtonsBottom(EdgeInsets.zero);
        final tools = tester.getRect(find.byKey(const Key('map-tools-button')));
        final controls = tester.getRect(
          find.byKey(const Key('map-controls-button')),
        );
        expect(tools.bottom, closeTo(expectedButtons, 0.01));
        expect(controls.bottom, closeTo(expectedButtons, 0.01));
        expect(tools.bottom, closeTo(controls.bottom, 0.01));
        await _disposeMap(tester);
      },
    );
  }
}
