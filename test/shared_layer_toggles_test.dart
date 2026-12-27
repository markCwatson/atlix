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
import 'package:atlix/services/camping/camping_storage_service.dart';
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

// Trails and Campsites appear both in their activity sheets (Hikes, Camping)
// and in Layers. Each pair must drive one shared piece of map state.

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
      BlocProvider(
        create: (_) => SubscriptionCubit(_subs)..load(),
      ),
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

Future<void> _openToolsEntry(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const Key('map-tools-button')));
  await _settle(tester);
  await tester.tap(find.text(label).hitTestable());
  await _settle(tester);
}

Future<void> _openLayers(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('map-controls-button')));
  await _settle(tester);
  await tester.tap(find.byKey(const Key('right-tool-layers')));
  await _settle(tester);
}

Future<void> _tapOption(WidgetTester tester, Key key) async {
  final option = find.byKey(key);
  await tester.ensureVisible(option);
  await tester.tap(option);
  await _settle(tester);
}

/// Whether the sheet option with [key] shows the active "ON" pill.
bool _optionOn(WidgetTester tester, Key key) => find
    .descendant(
      of: find.byKey(key),
      matching: find.byKey(const ValueKey('sheet-option-on')),
    )
    .evaluate()
    .isNotEmpty;

const _hikeTrails = Key('hike-option-trails');
const _layersTrails = Key('layers-option-trails');
const _campingLayer = Key('camping-option-layer');
const _layersCampsites = Key('layers-option-campsites');

void main() {
  group('Trails in Hikes and Trails in Layers share one state', () {
    setUp(() async {
      _hiveDir = Directory.systemTemp.createTempSync('atlix_shared_trails');
      Hive.init(_hiveDir.path);
      final box = await Hive.openBox<dynamic>(
        SubscriptionService.subscriptionBoxName,
      );
      await box.put(SubscriptionService.proActiveKey, true);
    });

    testWidgets(
      'turning Trails on in Hikes shows Trails on in Layers, and turning it '
      'off in Layers turns it off in Hikes',
      (tester) async {
        await _pumpMap(tester);

        await _openToolsEntry(tester, 'Hikes');
        expect(find.byKey(_hikeTrails), findsOneWidget);
        expect(_optionOn(tester, _hikeTrails), isFalse);
        await _tapOption(tester, _hikeTrails);

        await _openLayers(tester);
        expect(find.byKey(_layersTrails), findsOneWidget);
        expect(
          _optionOn(tester, _layersTrails),
          isTrue,
          reason: 'Layers must reflect Trails turned on from Hikes',
        );
        // Turn it off from Layers.
        await _tapOption(tester, _layersTrails);

        await _openToolsEntry(tester, 'Hikes');
        expect(
          find.byKey(_hikeTrails),
          findsOneWidget,
          reason: 'state must persist across closing and reopening the sheet',
        );
        expect(
          _optionOn(tester, _hikeTrails),
          isFalse,
          reason: 'Hikes must reflect Trails turned off from Layers',
        );
        await _disposeMap(tester);
      },
    );

    testWidgets(
      'turning Trails on in Layers shows Trails on in Hikes, and turning it '
      'off in Hikes turns it off in Layers',
      (tester) async {
        await _pumpMap(tester);

        await _openLayers(tester);
        expect(_optionOn(tester, _layersTrails), isFalse);
        await _tapOption(tester, _layersTrails);

        await _openToolsEntry(tester, 'Hikes');
        expect(
          _optionOn(tester, _hikeTrails),
          isTrue,
          reason: 'Hikes must reflect Trails turned on from Layers',
        );
        await _tapOption(tester, _hikeTrails);

        await _openLayers(tester);
        expect(
          _optionOn(tester, _layersTrails),
          isFalse,
          reason: 'Layers must reflect Trails turned off from Hikes',
        );
        await _disposeMap(tester);
      },
    );
  });

  group('Campsites in Camping and Campsites in Layers share one state', () {
    setUp(() async {
      _hiveDir = Directory.systemTemp.createTempSync('atlix_shared_camps');
      Hive.init(_hiveDir.path);
      final box = await Hive.openBox<dynamic>(
        SubscriptionService.subscriptionBoxName,
      );
      await box.put(SubscriptionService.proActiveKey, true);
      // The Camping sheet reads the saved offline areas from Hive before it
      // opens. Hive file IO never completes inside the fake-async test zone,
      // so open those boxes here (real async) and the read finishes on a
      // microtask instead.
      await CampingStorageService.instance.listOfflineAreas();
    });

    testWidgets(
      'turning Campsites on in Camping shows Campsites on in Layers, and '
      'turning it off in Layers turns it off in Camping',
      (tester) async {
        await _pumpMap(tester);

        await _openToolsEntry(tester, 'Camping');
        expect(find.byKey(_campingLayer), findsOneWidget);
        expect(_optionOn(tester, _campingLayer), isFalse);
        await _tapOption(tester, _campingLayer);

        await _openLayers(tester);
        expect(find.byKey(_layersCampsites), findsOneWidget);
        expect(
          _optionOn(tester, _layersCampsites),
          isTrue,
          reason: 'Layers must reflect Campsites turned on from Camping',
        );
        await _tapOption(tester, _layersCampsites);

        await _openToolsEntry(tester, 'Camping');
        expect(find.byKey(_campingLayer), findsOneWidget);
        expect(
          _optionOn(tester, _campingLayer),
          isFalse,
          reason: 'Camping must reflect Campsites turned off from Layers',
        );
        await _disposeMap(tester);
      },
    );

    testWidgets(
      'turning Campsites on in Layers shows Campsites on in Camping, and '
      'turning it off in Camping turns it off in Layers',
      (tester) async {
        await _pumpMap(tester);

        await _openLayers(tester);
        expect(_optionOn(tester, _layersCampsites), isFalse);
        await _tapOption(tester, _layersCampsites);

        await _openToolsEntry(tester, 'Camping');
        expect(
          _optionOn(tester, _campingLayer),
          isTrue,
          reason: 'Camping must reflect Campsites turned on from Layers',
        );
        await _tapOption(tester, _campingLayer);

        await _openLayers(tester);
        expect(
          _optionOn(tester, _layersCampsites),
          isFalse,
          reason: 'Layers must reflect Campsites turned off from Camping',
        );
        await _disposeMap(tester);
      },
    );
  });

  group('3D terrain exaggeration default', () {
    setUp(() {
      _hiveDir = Directory.systemTemp.createTempSync('atlix_3d_default');
      Hive.init(_hiveDir.path);
    });

    testWidgets('opening 3D view shows the exaggeration slider at 3.0x', (
      tester,
    ) async {
      await _pumpMap(tester);
      expect(find.text('3.0×'), findsNothing);

      await tester.tap(find.byKey(const Key('map-controls-button')));
      await _settle(tester);
      await tester.tap(find.text('3D Terrain').hitTestable());
      await _settle(tester);
      // The menu collapses after the tap, which reveals the slider.
      if (find.text('3D Terrain').hitTestable().evaluate().isNotEmpty) {
        await tester.tap(find.byKey(const Key('map-controls-button')));
        await _settle(tester);
      }

      expect(find.text('3.0×'), findsOneWidget);
      expect(find.text('1.5×'), findsNothing);
      final slider = tester.widget<Slider>(find.byType(Slider));
      expect(slider.value, 3.0);
      await _disposeMap(tester);
    });

    testWidgets('double-tapping 3D quickly leaves a consistent end state', (
      tester,
    ) async {
      await _pumpMap(tester);
      await tester.tap(find.byKey(const Key('map-controls-button')));
      await _settle(tester);

      // Two taps with no frame in between.
      final terrain = find.text('3D Terrain').hitTestable();
      expect(terrain, findsOneWidget);
      await tester.tap(terrain);
      final again = find.text('3D Terrain').hitTestable();
      if (again.evaluate().isNotEmpty) {
        await tester.tap(again);
      } else {
        // The menu collapsed after the first tap: tap the 3D button itself
        // if it is reachable, otherwise reopen the menu and tap again.
        final button = find.byWidgetPredicate(
          (w) => w is FloatingActionButton && w.heroTag == 'terrain_3d',
        );
        if (button.hitTestable().evaluate().isNotEmpty) {
          await tester.tap(button.hitTestable());
        } else {
          await tester.tap(find.byKey(const Key('map-controls-button')));
          await tester.pump();
          final label = find.text('3D Terrain').hitTestable();
          if (label.evaluate().isNotEmpty) await tester.tap(label);
        }
      }
      await _settle(tester);
      await tester.pump(const Duration(seconds: 2));
      if (find.text('3D Terrain').hitTestable().evaluate().isNotEmpty) {
        await tester.tap(find.byKey(const Key('map-controls-button')));
        await _settle(tester);
      }
      final sliderShown = find.byType(Slider).evaluate().isNotEmpty;

      // Reopen Map Controls and read the 3D button state.
      await tester.tap(find.byKey(const Key('map-controls-button')));
      await _settle(tester);
      final fab = tester.widget<FloatingActionButton>(
        find.byWidgetPredicate(
          (w) => w is FloatingActionButton && w.heroTag == 'terrain_3d',
        ),
      );
      final buttonOn = fab.backgroundColor == Colors.orangeAccent;
      await tester.tap(find.byKey(const Key('map-controls-button')));
      await _settle(tester);
      expect(
        find.byType(Slider).evaluate().isNotEmpty,
        buttonOn,
        reason: 'slider visibility must match the 3D button state',
      );
      expect(sliderShown, buttonOn);
      await _disposeMap(tester);
    });
  });
}
