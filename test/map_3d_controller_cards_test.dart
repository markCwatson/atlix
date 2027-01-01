import 'package:atlix/models/camping_trip.dart';
import 'package:atlix/widgets/camping/camping_trip_status.dart';
import 'package:atlix/widgets/camping/shown_camping_trip_card.dart';
import 'package:atlix/widgets/map_hud_layout.dart';
import 'package:atlix/widgets/toolbar_sheets.dart';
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

final _campingTrip = CampingTrip(
  id: 'camp-test',
  name: 'Ridge Camp',
  createdAt: DateTime(2026, 12, 12),
  updatedAt: DateTime(2026, 12, 12),
);

const _controller = Key('terrain-exaggeration-control');
Rect? _originalController;

Future<void> _toggle3D(WidgetTester tester) async {
  // Use the same 3D Terrain callback as the Map Controls menu.
  final button = find.byWidgetPredicate(
    (w) => w is FloatingActionButton && w.heroTag == 'terrain_3d',
    skipOffstage: false,
  );
  if (button.hitTestable().evaluate().isNotEmpty) {
    await tester.tap(button.hitTestable());
  } else {
    await tester.tap(find.byKey(const Key('map-controls-button')));
    await _settle(tester);
    await tester.ensureVisible(find.text('3D Terrain').last);
    await tester.pump();
    if (find.text('3D Terrain').hitTestable().evaluate().isNotEmpty) {
      await tester.tap(find.text('3D Terrain').hitTestable());
    } else {
      tester.widget<FloatingActionButton>(button).onPressed!();
    }
  }
  await _settle(tester);
  if (find.byKey(const Key('map-menu-dismiss-barrier')).evaluate().isNotEmpty) {
    await tester.tap(find.byKey(const Key('map-controls-button')));
    await _settle(tester);
  }
}

Future<void> _enableLayer(WidgetTester tester, String layer) async {
  await tester.tap(find.byKey(const Key('map-controls-button')));
  await _settle(tester);
  final layers = find.byWidgetPredicate(
    (w) => w is FloatingActionButton && w.heroTag == 'layers_menu',
    skipOffstage: false,
  );
  expect(layers, findsOneWidget);
  tester.widget<FloatingActionButton>(layers).onPressed!();
  await _settle(tester);
  final sheet = tester.widget<LayersMenuSheet>(find.byType(LayersMenuSheet));
  if (layer == 'wayback') {
    sheet.onWaybackImagery!();
  } else if (layer == 'radar') {
    sheet.onRadar!();
  } else if (layer == 'thermals') {
    sheet.onThermals!();
  }
  await _settle(tester);
  if (find.byKey(const Key('map-menu-dismiss-barrier')).evaluate().isNotEmpty) {
    await tester.tap(find.byKey(const Key('map-controls-button')));
    await _settle(tester);
  }
}

Finder _card(String kind) {
  switch (kind) {
    case 'shot':
      return find.descendant(
        of: find.ancestor(
          of: find.byType(SolutionCard),
          matching: find.byType(MapFloatingCardScroll),
        ),
        matching: find.byType(SolutionCard),
      );
    case 'shotgun':
      return find.byType(PatternCard);
    case 'hike':
      return find.byKey(const ValueKey('shown-hike-card'));
    case 'route':
      return find.byType(ActiveRouteCard);
    case 'radar':
      return find.byKey(const Key('radar-control-bar'));
    case 'wayback':
      return find.byKey(const Key('wayback-control-bar'));
    default:
      return find.byKey(const Key('thermal-control-panel'));
  }
}

Rect _cardRect(WidgetTester tester, String kind) {
  final card = _card(kind);
  expect(card, findsOneWidget);
  if (kind == 'shot' || kind == 'shotgun') {
    return tester.getRect(
      find.ancestor(of: card, matching: find.byType(MapFloatingCardScroll)),
    );
  }
  return tester.getRect(card);
}

Positioned _slot(WidgetTester tester, Finder card) {
  final f = find.ancestor(of: card, matching: find.byType(Positioned));
  for (final e in f.evaluate()) {
    final p = e.widget as Positioned;
    if (p.bottom != null && p.left != null && p.right != null) return p;
  }
  throw StateError('No bottom slot for $card');
}

void _setScreen(WidgetTester tester, Size size, double top, double bottom) {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = size * 2;
  final inset = FakeViewPadding(top: top * 2, bottom: bottom * 2);
  tester.view.padding = inset;
  tester.view.viewPadding = inset;
}

double _base(String kind) => kind == 'route' ? 64 : 12;

void main() {
  // Each case gets fresh storage. Close boxes left by the previous case
  // outside the widget test's fake clock, where Hive writes can stall.
  setUp(() async {
    await Hive.close();
    await _proHive();
  });

  tearDown(() async {
    await Hive.close();
    if (_hiveDir.existsSync()) _hiveDir.deleteSync(recursive: true);
  });

  setUpAll(() async {
    var dir = File(Platform.resolvedExecutable).parent;
    for (var i = 0; i < 6; i++) {
      final fonts = Directory('${dir.path}/bin/cache/artifacts/material_fonts');
      if (fonts.existsSync()) {
        final loader = FontLoader('Roboto');
        for (final name in [
          'Roboto-Regular.ttf',
          'Roboto-Medium.ttf',
          'Roboto-Bold.ttf',
        ]) {
          loader.addFont(
            Future.value(
              ByteData.sublistView(
                File('${fonts.path}/$name').readAsBytesSync(),
              ),
            ),
          );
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

  for (final screen in screens) {
    for (final kind in [
      'thermals',
      'shot',
      'shotgun',
      'hike',
      'route',
      'radar',
      'wayback',
    ]) {
      testWidgets('$kind clears the 3D controller on ${screen.name}', (
        tester,
      ) async {
        try {
          await _pumpMap(tester);
          _setScreen(tester, screen.size, screen.top, screen.bottom);
          await _settle(tester);
          if (_card('thermals').evaluate().isNotEmpty) {
            await _enableLayer(tester, 'thermals');
          }
          await _toggle3D(tester);
          _originalController = tester.getRect(find.byKey(_controller));
          await _toggle3D(tester);
          await _settle(tester);
          final context = _mapContext(tester);
          switch (kind) {
            case 'shot':
              _set(
                context.read<SolutionCubit>(),
                const SolutionReady(_solution),
              );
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
            case 'thermals':
            case 'radar':
            case 'wayback':
              await _enableLayer(tester, kind);
          }
          await _settle(tester);

          final controller = find.byKey(_controller);
          expect(controller, findsNothing);
          final flat = _cardRect(tester, kind);
          final flatSlot = _slot(tester, _card(kind));
          expect(flatSlot.left, _base(kind));
          expect(flatSlot.right, _base(kind));

          await _toggle3D(tester);
          expect(controller, findsOneWidget);
          final c = tester.getRect(controller);
          final tilted = _cardRect(tester, kind);
          expect(
            c.overlaps(tilted),
            isFalse,
            reason: '$kind card $tilted overlaps 3D controller $c',
          );
          final tiltedSlot = _slot(tester, _card(kind));
          final slotRect = tester.getRect(find.byWidget(tiltedSlot));
          expect(tiltedSlot.left, _base(kind));
          expect(tiltedSlot.right, _base(kind));
          expect(tilted.left, greaterThanOrEqualTo(0));
          expect(tilted.height, greaterThan(0));

          final original = _originalController!;
          if (original.overlaps(slotRect)) {
            if (slotRect.top - 8 - original.height >= screen.top + 8) {
              // The card keeps its full width; the controller sits above it.
              expect(tilted.width, closeTo(flat.width, 0.5));
              expect(c.bottom, closeTo(slotRect.top - 8, 0.5));
              // Hit testing follows the controller to its new position.
              final hit = tester.hitTestOnBinding(c.center);
              final controllerObject = tester.renderObject(controller);
              expect(
                hit.path.any((e) => e.target == controllerObject),
                isTrue,
                reason: '3D controller is not tappable at its moved position',
              );
            } else {
              expect(slotRect.right, lessThanOrEqualTo(c.left - 8 + 0.01));
            }
          } else {
            expect(c, original);
          }

          // Both the controller and the card stay tappable.
          final slider = find.descendant(
            of: controller,
            matching: find.byType(Slider),
          );
          expect(slider.hitTestable(), findsOneWidget);
          expect(_card(kind).hitTestable(), findsOneWidget);

          for (final menu in ['map-tools-button', 'map-controls-button']) {
            final b = tester.getRect(find.byKey(Key(menu)));
            expect(tilted.overlaps(b), isFalse);
          }

          // The menu still hides the card and returns it to the 3D layout.
          await _open(tester, 'map-controls-button');
          _expectCard(tester, _card(kind), hidden: true);
          await _closeWithButton(tester, 'map-controls-button');
          _expectCard(tester, _card(kind), hidden: false);
          expect(c.overlaps(_cardRect(tester, kind)), isFalse);

          // The widest label (10.0x) must not widen the controller.
          tester.widget<Slider>(slider).onChanged!(10);
          await _settle(tester);
          expect(find.text('10.0×'), findsOneWidget);
          final widest = tester.getRect(controller);
          expect(widest.overlaps(_cardRect(tester, kind)), isFalse);

          await _toggle3D(tester);
          expect(controller, findsNothing);
          final restored = _cardRect(tester, kind);
          expect(_slot(tester, _card(kind)).right, _base(kind));
          expect(restored, flat);
          expect(tester.takeException(), isNull);
        } finally {
          await _disposeMap(tester);
        }
      });
    }

    testWidgets('other bottom cards clear the 3D control on ${screen.name}', (
      tester,
    ) async {
      _setScreen(tester, screen.size, screen.top, screen.bottom);
      addTearDown(tester.view.reset);
      final padding = EdgeInsets.only(top: screen.top, bottom: screen.bottom);
      final bottom = bottomCardAboveButtons(padding);

      Widget controller() => Positioned(
        right: 12,
        bottom: exaggerationSliderBottom(padding, 44),
        child: const MapMenuCard(
          isTerrainController: true,
          child: SizedBox(key: _controller, width: 56, height: 168),
        ),
      );

      for (final kind in ['camping', 'camping chip', 'good wind']) {
        late Widget child;
        switch (kind) {
          case 'camping':
            child = ShownCampingTripCard(
              bottom: bottom,
              name: 'Ridge Camp',
              summary: '2 nights',
              onBack: () {},
              onFit: () {},
              onClose: () {},
            );
          case 'camping chip':
            child = ActiveCampingTripChip(
              trip: _campingTrip,
              bottom: bottom,
              onOpen: () {},
              clock: () => DateTime(2026, 12, 12),
            );
          default:
            child = Positioned.fill(
              child: MapGoodWindOverlay(
                standName: 'Ridge',
                selected: const [],
                onChanged: (_) {},
                onCancel: () {},
                onDone: () {},
              ),
            );
        }

        Widget app(bool show3D, bool showCard) => MaterialApp(
          theme: ThemeData(fontFamily: 'Roboto'),
          home: MapMenuLayerStack(
            menuOpen: false,
            children: [
              const Positioned.fill(child: SizedBox.expand()),
              if (showCard) child,
              if (show3D) controller(),
            ],
          ),
        );

        final card = find.byWidgetPredicate(
          (w) => w is MapMenuCard && !w.isTerrainController,
        );
        await tester.pumpWidget(app(false, true));
        await tester.pump();
        final flat = tester.getRect(card);

        await tester.pumpWidget(app(true, false));
        await tester.pump();
        final alone = tester.getRect(find.byKey(_controller));
        expect(
          alone.bottom,
          closeTo(
            screen.size.height - exaggerationSliderBottom(padding, 44),
            0.5,
          ),
        );

        await tester.pumpWidget(app(true, true));
        await tester.pump();
        final c = tester.getRect(find.byKey(_controller));
        final tilted = tester.getRect(card);
        expect(
          c.overlaps(tilted),
          isFalse,
          reason: '$kind $tilted overlaps 3D controller $c',
        );
        expect(tilted, flat);

        // Removing the card returns the controller to its usual place.
        await tester.pumpWidget(app(true, false));
        await tester.pump();
        await tester.pump();
        expect(tester.getRect(find.byKey(_controller)), alone);

        await tester.pumpWidget(app(false, true));
        await tester.pump();
        expect(find.byKey(_controller), findsNothing);
        expect(tester.getRect(card), flat);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }

      // A card too tall to leave room above it is narrowed instead.
      await tester.pumpWidget(
        MaterialApp(
          home: MapMenuLayerStack(
            menuOpen: false,
            children: [
              Positioned(
                left: 12,
                right: 12,
                bottom: bottom,
                child: MapMenuCard(
                  child: SizedBox(
                    key: const Key('tall-card'),
                    height: screen.size.height - bottom - screen.top - 20,
                  ),
                ),
              ),
              controller(),
            ],
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      final tall = tester.getRect(find.byKey(const Key('tall-card')));
      final c = tester.getRect(find.byKey(_controller));
      expect(tall.overlaps(c), isFalse, reason: '$tall overlaps $c');
      expect(tall.right, lessThanOrEqualTo(c.left - 8));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  }
}
