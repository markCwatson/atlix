import 'package:atlix/widgets/solution_card.dart';
import 'package:atlix/widgets/pattern_card.dart';
import 'package:atlix/widgets/map_floating_bottom_card.dart';
import 'package:atlix/widgets/stands/map_good_wind_overlay.dart';
import 'dart:async';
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
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:hive/hive.dart';

import 'package:atlix/models/hike_track.dart';
import 'package:atlix/services/gpx/gpx_parser.dart';
import 'package:atlix/models/pattern_result.dart';
import 'package:atlix/models/shot_solution.dart';
import 'package:atlix/models/shotgun_setup.dart';
import 'package:atlix/models/weather_data.dart';
import 'package:atlix/services/thermals/thermal_model.dart';
import 'package:atlix/widgets/gpx/active_route_card.dart';
import 'package:atlix/widgets/map_menu_layers.dart';

// Bottom cards get out of the way of open menus on the real map.
const _solution = ShotSolution(
  rangeYards: 450,
  shotAngleDeg: 5.7,
  dropInches: -40,
  dropMoa: -8.5,
  dropClicks: -34,
  windDriftInches: 6,
  windDriftMoa: 1.3,
  windDriftClicks: 5,
  velocityAtTargetFps: 1900,
  energyAtTargetFtLbs: 1300,
  timeOfFlightSec: 0.62,
  densityAltitudeFt: 4200,
  weatherSource: WeatherSource.estimated,
  headwindMph: 1,
  crosswindMph: 5,
);

const _pattern = PatternResult(
  distanceYards: 32,
  spreadDiameterInches: 30,
  r50Inches: 9,
  r75Inches: 13,
  pelletsIn10Circle: 70,
  pelletsIn20Circle: 160,
  poiOffsetXInches: 0,
  poiOffsetYInches: 0,
  isCalibrated: false,
  totalPellets: 281,
);

const _gpx = '''<gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1">
<trk><name>Ridge Loop</name><trkseg>
<trkpt lat="45.0" lon="-63.0"><ele>10</ele></trkpt>
<trkpt lat="45.01" lon="-63.0"><ele>30</ele></trkpt>
</trkseg></trk></gpx>''';

late Directory _hiveDir;
bool _banner = false;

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

/// Store that is simply unavailable, so SubscriptionService.init() loads the
/// cached entitlement and returns without touching Google Play billing (whose
/// platform channel never answers inside a widget test).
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

Widget _mapApp() {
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
    child: MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: MapScreen(
        debugBannerSlot: _banner ? const SizedBox(height: 50) : null,
      ),
    ),
  );
}

Future<void> _pumpMap(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  _mockChannels(tester);
  // Same as main(): load the cached entitlement before the cubit reads it.
  _subs = SubscriptionService(iap: _UnavailableStore());
  await _subs.init();
  await tester.pumpWidget(_mapApp());
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _disposeMap(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 30));
  while (tester.takeException() != null) {}
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _proHive() async {
  _hiveDir = Directory.systemTemp.createTempSync('atlix_b60_menu');
  Hive.init(_hiveDir.path);
  final box = await Hive.openBox<dynamic>(
    SubscriptionService.subscriptionBoxName,
  );
  await box.put(SubscriptionService.proActiveKey, true);
}

final _hike = HikeTrack(
  id: 'h1',
  name: 'Ridge Loop',
  points: [
    HikePoint(
      lat: 45.0,
      lon: -63.0,
      altitudeMeters: 10,
      timestamp: DateTime(2026, 12, 12, 9),
    ),
    HikePoint(
      lat: 45.01,
      lon: -63.01,
      altitudeMeters: 40,
      timestamp: DateTime(2026, 12, 12, 10),
    ),
  ],
  startTime: DateTime(2026, 12, 12, 9),
  endTime: DateTime(2026, 12, 12, 10),
  totalDistanceMeters: 5000,
  activeDurationSeconds: 3600,
  elevationGainMeters: 30,
  elevationLossMeters: 0,
);

BuildContext _mapContext(WidgetTester tester) =>
    tester.element(find.byType(MapMenuLayerStack));

Finder _cardWrapper(Finder card) =>
    find.ancestor(of: card, matching: find.byType(MapMenuCard)).first;

void _expectCard(WidgetTester tester, Finder card, {required bool hidden}) {
  expect(card, findsOneWidget);
  final wrapper = _cardWrapper(card);
  final opacity = tester.widget<AnimatedOpacity>(
    find.descendant(of: wrapper, matching: find.byType(AnimatedOpacity)).first,
  );
  expect(opacity.opacity, hidden ? 0 : 1);
  final fade = tester.widget<FadeTransition>(
    find.descendant(of: wrapper, matching: find.byType(FadeTransition)).first,
  );
  expect(fade.opacity.value, hidden ? 0 : 1);
}

Future<void> _open(WidgetTester tester, String menu) async {
  await tester.tap(find.byKey(Key(menu)));
  await _settle(tester);
}

Future<void> _closeWithButton(WidgetTester tester, String menu) async {
  await tester.tap(find.byKey(Key(menu)));
  await _settle(tester);
  expect(find.byKey(const Key('map-menu-dismiss-barrier')), findsNothing);
}

void _set(Cubit<dynamic> cubit, dynamic state) {
  // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
  (cubit as dynamic).emit(state);
}

void main() {
  setUp(() async {
    await _proHive();
  });

  setUpAll(() async {
    // Use real font metrics so narrow phones can be tested at their real size.
    var dir = File(Platform.resolvedExecutable).parent;
    for (var i = 0; i < 6; i++) {
      final fonts = Directory('${dir.path}/artifacts/material_fonts');
      final alt = Directory('${dir.path}/bin/cache/artifacts/material_fonts');
      final found = fonts.existsSync()
          ? fonts
          : alt.existsSync()
          ? alt
          : null;
      if (found != null) {
        final loader = FontLoader('Roboto');
        for (final name in [
          'Roboto-Regular.ttf',
          'Roboto-Medium.ttf',
          'Roboto-Bold.ttf',
        ]) {
          final bytes = File('${found.path}/$name').readAsBytesSync();
          loader.addFont(Future.value(ByteData.sublistView(bytes)));
        }
        await loader.load();
        break;
      }
      dir = dir.parent;
    }
  });

  const screens = [
    (name: 'small phone', size: Size(320, 568), top: 20.0, bottom: 0.0),
    (name: 'medium phone', size: Size(390, 844), top: 47.0, bottom: 34.0),
    (name: 'large phone', size: Size(440, 956), top: 62.0, bottom: 34.0),
  ];

  Finder cardFor(String kind) {
    switch (kind) {
      case 'shot':
        return find.byType(SolutionCard);
      case 'shotgun':
        return find.byType(PatternCard);
      case 'hike':
        return find.byKey(const ValueKey('shown-hike-card'));
      case 'route':
        return find.byType(ActiveRouteCard);
      default:
        return find.byKey(const Key('thermal-control-panel'));
    }
  }

  void showCard(WidgetTester tester, String kind) {
    final context = _mapContext(tester);
    switch (kind) {
      case 'shot':
        _set(context.read<SolutionCubit>(), const SolutionReady(_solution));
      case 'shotgun':
        _set(
          context.read<ShotgunPatternCubit>(),
          PatternReady(_pattern, setup: ShotgunSetup.default12gaMod()),
        );
      case 'hike':
        context.read<ShownHikeCubit>().show(_hike);
      case 'route':
        final route = GpxParser.parse(_gpx);
        _set(
          context.read<GpxRouteCubit>(),
          GpxRouteState(
            routes: [route],
            activeRouteId: route.id,
            visible: true,
          ),
        );
    }
  }

  void setScreen(WidgetTester tester, Size size, double top, double bottom) {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = size * 2;
    final inset = FakeViewPadding(top: top * 2, bottom: bottom * 2);
    tester.view.padding = inset;
    tester.view.viewPadding = inset;
  }

  void expectClear(WidgetTester tester, Finder card, String kind) {
    expect(card, findsOneWidget);
    Rect rect = tester.getRect(card);
    if (kind == 'shot' || kind == 'shotgun') {
      rect = tester.getRect(
        find.ancestor(of: card, matching: find.byType(MapFloatingCardScroll)),
      );
    }
    final screen =
        Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;
    for (final menu in ['map-tools-button', 'map-controls-button']) {
      final button = find.byKey(Key(menu));
      final b = tester.getRect(button);
      expect(
        screen.contains(b.topLeft) &&
            screen.contains(b.bottomRight - const Offset(1, 1)),
        isTrue,
      );
      expect(
        rect.overlaps(b.inflate(2)),
        isFalse,
        reason: '$kind card $rect covers $menu $b',
      );
      final buttonObject = tester.renderObject(button);
      for (final point in [
        b.center,
        Offset(b.center.dx, b.top + 3),
        Offset(b.center.dx, b.bottom - 3),
      ]) {
        final result = tester.hitTestOnBinding(point);
        expect(
          result.path.any((e) => e.target == buttonObject),
          isTrue,
          reason: '$kind: $menu is not tappable at $point',
        );
      }
    }
    expect(
      rect.top,
      greaterThanOrEqualTo(
        tester.view.padding.top / tester.view.devicePixelRatio,
      ),
    );
  }

  for (final screen in screens) {
    for (final kind in ['shot', 'shotgun', 'hike', 'route', 'thermals']) {
      testWidgets(
        '$kind leaves both collapsed menus reachable on ${screen.name}',
        (tester) async {
          await tester.runAsync(() async {
            final box = await Hive.openBox<dynamic>('settings');
            await box.put(
              'thermals_display_mode',
              kind == 'thermals'
                  ? ThermalDisplayMode.arrows.name
                  : ThermalDisplayMode.off.name,
            );
          });
          await _pumpMap(tester);
          setScreen(tester, screen.size, screen.top, screen.bottom);
          showCard(tester, kind);
          await _settle(tester);
          final card = cardFor(kind);
          expect(tester.takeException(), isNull);
          expectClear(tester, card, kind);

          if (kind == 'shot' || kind == 'shotgun') {
            final visible = tester.getRect(
              find.ancestor(
                of: card,
                matching: find.byType(MapFloatingCardScroll),
              ),
            );
            expect(
              visible.bottom,
              closeTo(screen.size.height - (screen.bottom + 37 + 44 + 10), 0.5),
            );
          }

          for (final menu in ['map-tools-button', 'map-controls-button']) {
            await _open(tester, menu);
            _expectCard(tester, card, hidden: true);
            await _closeWithButton(tester, menu);
            _expectCard(tester, card, hidden: false);
            expectClear(tester, card, kind);
          }
          await _disposeMap(tester);
        },
      );
    }
  }

  testWidgets('banner ad does not add the safe area twice', (tester) async {
    await tester.runAsync(() async {
      final box = await Hive.openBox<dynamic>('settings');
      await box.put('thermals_display_mode', ThermalDisplayMode.off.name);
    });
    _banner = true;
    addTearDown(() => _banner = false);
    await _pumpMap(tester);
    setScreen(tester, const Size(390, 844), 47, 34);
    showCard(tester, 'shot');
    await _settle(tester);
    final card = find.byType(SolutionCard);
    expectClear(tester, card, 'shot');
    final button = tester.getRect(find.byKey(const Key('map-controls-button')));
    expect(button.top - tester.getRect(card).bottom, closeTo(10, 0.5));
    await _disposeMap(tester);
  });

  for (final kind in ['shot', 'shotgun']) {
    testWidgets('$kind card can be swiped down to dismiss', (tester) async {
      await tester.runAsync(() async {
        final box = await Hive.openBox<dynamic>('settings');
        await box.put('thermals_display_mode', ThermalDisplayMode.off.name);
      });
      await _pumpMap(tester);
      setScreen(tester, const Size(440, 956), 62, 34);
      showCard(tester, kind);
      await _settle(tester);
      final card = cardFor(kind);
      expect(card, findsOneWidget);
      final r = tester.getRect(card);
      await tester.flingFrom(
        Offset(r.center.dx, r.top + 12),
        const Offset(0, 160),
        1000,
      );
      await _settle(tester);
      expect(card, findsNothing);
      await _disposeMap(tester);
    });

    testWidgets('$kind card scrolls in landscape without covering menus', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final box = await Hive.openBox<dynamic>('settings');
        await box.put('thermals_display_mode', ThermalDisplayMode.off.name);
      });
      await _pumpMap(tester);
      setScreen(tester, const Size(844, 390), 0, 21);
      showCard(tester, kind);
      await _settle(tester);
      final card = cardFor(kind);
      expect(tester.takeException(), isNull);
      expectClear(tester, card, kind);
      final scroll = find.ancestor(
        of: card,
        matching: find.byType(MapFloatingCardScroll),
      );
      expect(tester.getSize(card).width, lessThanOrEqualTo(560));
      await tester.dragFrom(tester.getCenter(scroll), const Offset(0, -120));
      await _settle(tester);
      expect(card, findsOneWidget);
      final state = tester.state<ScrollableState>(
        find.descendant(of: scroll, matching: find.byType(Scrollable)).first,
      );
      expect(state.position.pixels, greaterThan(0));
      expectClear(tester, card, kind);
      await _disposeMap(tester);
    });

    testWidgets('$kind close button dismisses the card', (tester) async {
      await _pumpMap(tester);
      setScreen(tester, const Size(390, 844), 47, 34);
      showCard(tester, kind);
      await _settle(tester);
      final card = cardFor(kind);
      await tester.tap(
        find.descendant(of: card, matching: find.byIcon(Icons.close)).first,
      );
      await _settle(tester);
      expect(card, findsNothing);
      await _disposeMap(tester);
    });
  }

  for (final screen in screens) {
    testWidgets('good-wind bar stays above menu buttons on ${screen.name}', (
      tester,
    ) async {
      await _pumpMap(tester);
      setScreen(tester, screen.size, screen.top, screen.bottom);
      await _settle(tester);
      final left = tester.getRect(find.byKey(const Key('map-tools-button')));
      final right = tester.getRect(
        find.byKey(const Key('map-controls-button')),
      );
      final media = MediaQuery.of(_mapContext(tester));
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: media,
            child: Stack(
              fit: StackFit.expand,
              children: [
                MapGoodWindOverlay(
                  standName: 'Ridge',
                  selected: const [],
                  onChanged: (_) {},
                  onCancel: () {},
                  onDone: () {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      final bars = find.descendant(
        of: find.byType(MapGoodWindOverlay),
        matching: find.byType(MapMenuCard),
      );
      expect(bars, findsOneWidget);
      final rect = tester.getRect(bars);
      expect(rect.overlaps(left.inflate(2)), isFalse);
      expect(rect.bottom, lessThanOrEqualTo(left.top - 2));
      expect(rect.bottom, lessThanOrEqualTo(right.top - 2));
      await _disposeMap(tester);
    });
  }
}
