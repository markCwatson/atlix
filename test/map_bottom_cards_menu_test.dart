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
import 'package:atlix/widgets/map_expandable_menu.dart';
import 'package:atlix/widgets/gpx/active_route_card.dart';
import 'package:atlix/widgets/map_menu_layers.dart';
import 'package:atlix/widgets/thermals/thermal_panel.dart';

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
    child: const MaterialApp(home: MapScreen()),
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

/// The topmost hit at the centre of [finder] is [finder] or one of its
/// descendants.
void _expectTappable(WidgetTester tester, Finder finder) {
  expect(finder, findsOneWidget);
  expect(finder.hitTestable(), findsOneWidget);
  final rect = tester.getRect(finder);
  final screen = Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;
  expect(screen.contains(rect.center), isTrue, reason: '$rect outside $screen');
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

/// Full-width shot cards sit over the collapsed menu buttons, as before this
/// change. Call the menu's own toggle to check how an open menu behaves.
Future<void> _toggleMenu(WidgetTester tester, String menu) async {
  final finder = find.byWidgetPredicate(
    (w) => w is MapExpandableMenu && w.toggleKey == Key(menu),
  );
  tester.widget<MapExpandableMenu>(finder).onToggle();
  await _settle(tester);
}

void _set(Cubit<dynamic> cubit, dynamic state) {
  // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
  (cubit as dynamic).emit(state);
}

void main() {
  setUp(() async {
    await _proHive();
  });

  group('bottom cards and map menus', () {
    for (final menu in ['map-tools-button', 'map-controls-button']) {
      testWidgets('thermals panel hides behind $menu and keeps its time', (
        tester,
      ) async {
        await tester.runAsync(() async {
          final box = await Hive.openBox<dynamic>('settings');
          await box.put('thermals_display_mode', ThermalDisplayMode.arrows.name);
        });
        await _pumpMap(tester);
        final card = find.byKey(const Key('thermal-control-panel'));
        _expectCard(tester, card, hidden: false);

        final slider = find.byKey(const Key('thermal-time-slider'));
        tester.widget<Slider>(slider).onChanged!(3);
        await _settle(tester);
        final before = tester.widget<ThermalControlPanel>(
          find.byType(ThermalControlPanel),
        );
        final element = tester.element(card);

        await _open(tester, menu);
        _expectCard(tester, card, hidden: true);
        expect(card.hitTestable(), findsNothing);
        final menuFinder = menu == 'map-tools-button'
            ? find.byKey(const Key('map-tools-button'))
            : find.byKey(const Key('map-controls-button'));
        _expectTappable(tester, menuFinder);
        if (menu == 'map-controls-button') {
          _expectTappable(tester, find.byKey(const Key('map-menu-item-my-location')));
          final shooter = find.byKey(const Key('map-menu-item-shooter'));
          if (shooter.evaluate().isNotEmpty) _expectTappable(tester, shooter);
        }

        await _closeWithButton(tester, menu);
        _expectCard(tester, card, hidden: false);
        expect(identical(tester.element(card), element), isTrue);
        final after = tester.widget<ThermalControlPanel>(
          find.byType(ThermalControlPanel),
        );
        expect(after.forecastOffsetHours, before.forecastOffsetHours);
        expect(after.mode, before.mode);
        expect(after.collapsed, before.collapsed);
        expect(after.forecastOffsetHours, 3);

        await _disposeMap(tester);
      });
    }

    testWidgets('collapsed thermals panel stays collapsed', (tester) async {
      await tester.runAsync(() async {
        final box = await Hive.openBox<dynamic>('settings');
        await box.put('thermals_display_mode', ThermalDisplayMode.arrows.name);
      });
      await _pumpMap(tester);
      await tester.tap(find.byKey(const Key('thermal-panel-collapse')));
      await _settle(tester);
      expect(
        tester.widget<ThermalControlPanel>(find.byType(ThermalControlPanel)).collapsed,
        isTrue,
      );
      final card = find.byKey(const Key('thermal-control-panel'));
      await _open(tester, 'map-controls-button');
      _expectCard(tester, card, hidden: true);
      // Tapping where the hidden card is dismisses the menu instead of
      // pressing the card.
      // Tap well away from the menu, which is drawn on top.
      await tester.tapAt(const Offset(195, 300));
      await _settle(tester);
      expect(find.byKey(const Key('map-menu-dismiss-barrier')), findsNothing);
      _expectCard(tester, card, hidden: false);
      expect(
        tester.widget<ThermalControlPanel>(find.byType(ThermalControlPanel)).collapsed,
        isTrue,
      );
      await _disposeMap(tester);
    });

    testWidgets('saved hike card hides and returns on a small phone', (
      tester,
    ) async {
      await _pumpMap(tester);
      tester.view.physicalSize = const Size(375 * 2, 667 * 2);
      tester.view.devicePixelRatio = 2;
      _mapContext(tester).read<ShownHikeCubit>().show(_hike);
      await _settle(tester);
      final card = find.byKey(const ValueKey('shown-hike-card'));
      _expectCard(tester, card, hidden: false);
      final before = tester.getRect(card);

      for (final menu in ['map-tools-button', 'map-controls-button']) {
        await _open(tester, menu);
        _expectCard(tester, card, hidden: true);
        _expectTappable(tester, find.byKey(Key(menu)));
        await _closeWithButton(tester, menu);
        _expectCard(tester, card, hidden: false);
        expect(tester.getRect(card), before);
        expect(
          find.descendant(of: card, matching: find.text('Ridge Loop')),
          findsOneWidget,
        );
      }
      await _disposeMap(tester);
    });

    testWidgets('shot solution card hides and returns', (tester) async {
      await _pumpMap(tester);
      // The test font is wider than the real one.
      tester.view.physicalSize = const Size(600 * 3, 844 * 3);
      _set(_mapContext(tester).read<SolutionCubit>(), const SolutionReady(_solution));
      await _settle(tester);
      final card = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_DismissibleSolutionCard',
      );
      _expectCard(tester, card, hidden: false);
      final element = tester.element(card);

      await _toggleMenu(tester, 'map-controls-button');
      _expectCard(tester, card, hidden: true);
      _expectTappable(tester, find.byKey(const Key('map-menu-item-my-location')));
      await _closeWithButton(tester, 'map-controls-button');
      _expectCard(tester, card, hidden: false);
      expect(identical(tester.element(card), element), isTrue);
      expect((tester.widget(card) as dynamic).solution, _solution);
      await _disposeMap(tester);
    });

    testWidgets('shotgun and GPX route cards hide and return', (tester) async {
      await _pumpMap(tester);
      tester.view.physicalSize = const Size(600 * 3, 844 * 3);
      final context = _mapContext(tester);
      _set(
        context.read<ShotgunPatternCubit>(),
        PatternReady(_pattern, setup: ShotgunSetup.default12gaMod()),
      );
      final route = GpxParser.parse(_gpx);
      _set(
        context.read<GpxRouteCubit>(),
        GpxRouteState(routes: [route], activeRouteId: route.id, visible: true),
      );
      await _settle(tester);

      final pattern = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_DismissiblePatternCard',
      );
      final actualRouteCard = find.byType(ActiveRouteCard);
      _expectCard(tester, pattern, hidden: false);
      _expectCard(tester, actualRouteCard, hidden: false);

      await _toggleMenu(tester, 'map-tools-button');
      _expectCard(tester, pattern, hidden: true);
      _expectCard(tester, actualRouteCard, hidden: true);
      await _closeWithButton(tester, 'map-tools-button');
      _expectCard(tester, pattern, hidden: false);
      _expectCard(tester, actualRouteCard, hidden: false);
      await _disposeMap(tester);
    });
  });

  testWidgets('open menu and barrier are above other cards; local state is kept', (
    tester,
  ) async {
    var open = false;
    var cardTaps = 0;
    late StateSetter update;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            update = setState;
            return MapMenuLayerStack(
              menuOpen: open,
              children: [
                Positioned.fill(
                  child: open
                      ? MapMenuForeground(
                          child: GestureDetector(
                            key: const Key('barrier'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () => setState(() => open = false),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                Positioned(
                  left: 0,
                  bottom: 0,
                  child: MapMenuForeground(
                    child: GestureDetector(
                      key: const Key('menu'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => open = !open),
                      child: const SizedBox(width: 120, height: 120),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: MapMenuCard(
                    child: _CounterCard(onTap: () => cardTaps++),
                  ),
                ),
                // A tall top panel that is not a bottom card.
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: 600,
                  child: IgnorePointer(
                    child: Container(key: const Key('top-panel')),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );

    await tester.tapAt(const Offset(300, 550));
    await tester.pumpAndSettle();
    expect(cardTaps, 1);
    expect(find.text('count 1'), findsOneWidget);

    await tester.tapAt(const Offset(10, 590));
    // The card is above the closed menu, so this tap went to the card.
    expect(cardTaps, 2);
    update(() => open = true);
    await tester.pumpAndSettle();

    _expectTappable(tester, find.byKey(const Key('menu')));
    expect(find.byType(_CounterCard).hitTestable(), findsNothing);
    await tester.tapAt(const Offset(300, 550));
    await tester.pumpAndSettle();
    expect(open, isFalse);
    expect(cardTaps, 2);
    expect(find.text('count 2'), findsOneWidget);
    _expectCard(tester, find.byType(_CounterCard), hidden: false);
  });
}

class _CounterCard extends StatefulWidget {
  const _CounterCard({required this.onTap});
  final VoidCallback onTap;

  @override
  State<_CounterCard> createState() => _CounterCardState();
}

class _CounterCardState extends State<_CounterCard> {
  int count = 0;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        widget.onTap();
        setState(() => count++);
      },
      child: SizedBox(
        height: 120,
        width: double.infinity,
        child: Text('count $count'),
      ),
    );
  }
}
