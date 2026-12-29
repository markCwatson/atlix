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
import 'package:atlix/screens/saved_hike_tracks_screen.dart';
import 'package:atlix/services/activity_profile_service.dart';
import 'package:atlix/services/map_overlay_removal.dart';
import 'package:atlix/widgets/map_expandable_menu.dart';
import 'package:atlix/widgets/map_menu_behavior.dart';
import 'package:atlix/widgets/toolbar_sheets.dart';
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

// Map menu collapse behaviour and Remove all overlays on the real map.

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

bool _menuOpen(WidgetTester tester, String toggle) => tester
    .widget<MapExpandableMenu>(
      find.ancestor(
        of: find.byKey(Key(toggle), skipOffstage: false),
        matching: find.byType(MapExpandableMenu, skipOffstage: false),
      ),
    )
    .expanded;

Future<void> _openControlsEntry(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const Key('map-controls-button')));
  await _settle(tester);
  await tester.tap(find.text(label).hitTestable());
  await _settle(tester);
}

Future<void> _back(WidgetTester tester) async {
  tester.state<NavigatorState>(find.byType(Navigator).first).pop();
  await _settle(tester);
}

Future<void> _proHive() async {
  _hiveDir = Directory.systemTemp.createTempSync('atlix_b60_menu');
  Hive.init(_hiveDir.path);
  final box = await Hive.openBox<dynamic>(
    SubscriptionService.subscriptionBoxName,
  );
  await box.put(SubscriptionService.proActiveKey, true);
}

void main() {
  group('mapMenuCollapsesOnTap', () {
    test('map actions collapse, screens and sheets keep the menu open', () {
      for (final id in ['my-location', 'measure', 'terrain']) {
        expect(mapMenuCollapsesOnTap(id), isTrue, reason: id);
      }
      for (final id in [
        'ballistics',
        'firearms',
        'weather',
        'night-sky',
        'camping',
        'hikes',
        'field-manual',
        'identify',
        'settings',
        'offline-maps',
        'layers',
        'compass',
        'shooter',
      ]) {
        expect(mapMenuCollapsesOnTap(id), isFalse, reason: id);
      }
      expect(mapMenuCollapsesOnTap('unknown'), isTrue);
    });
  });

  group('removeAllMapOverlays', () {
    test('turns off only the overlays that are on', () async {
      final state = {'a': true, 'b': false, 'c': true};
      final calls = <String>[];
      final removed = await removeAllMapOverlays([
        for (final k in state.keys)
          MapOverlayToggle(
            isOn: () => state[k]!,
            toggle: () async {
              calls.add(k);
              state[k] = !state[k]!;
            },
          ),
      ]);
      expect(removed, 2);
      expect(calls, ['a', 'c']);
      expect(state.values.any((v) => v), isFalse);
    });

    test('a slow or failing removal does not hold up the others', () async {
      final slow = Completer<void>();
      final state = {'slow': true, 'fails': true, 'next': true};
      int? started;
      final done = removeAllMapOverlays([
        for (final k in state.keys)
          MapOverlayToggle(
            isOn: () => state[k]!,
            toggle: () async {
              state[k] = false;
              if (k == 'slow') await slow.future;
              if (k == 'fails') throw StateError('boom');
            },
          ),
      ], onStarted: (n) => started = n);
      expect(started, 3);
      expect(state.values.any((v) => v), isFalse);
      slow.complete();
      expect(await done, 3);
    });

    test('does nothing when none are on', () async {
      final removed = await removeAllMapOverlays([
        MapOverlayToggle(isOn: () => false, toggle: () async => fail('off')),
      ]);
      expect(removed, 0);
    });
  });

  group('MapScreen menus', () {
    setUp(_proHive);

    testWidgets('every entry on both menus has a collapse decision', (
      tester,
    ) async {
      await _pumpMap(tester);
      final ids = <String>{};
      for (final menu in tester.widgetList<MapExpandableMenu>(
        find.byType(MapExpandableMenu),
      )) {
        for (final e in menu.entries) {
          ids.add(e.id);
          expect(
            kMapMenuCollapsesOnTap.containsKey(e.id),
            isTrue,
            reason: e.id,
          );
          expect(e.collapseOnTap, kMapMenuCollapsesOnTap[e.id], reason: e.id);
        }
      }
      expect(ids, kMapMenuCollapsesOnTap.keys.toSet());
      await _disposeMap(tester);
    });

    testWidgets('My Location collapses the Map Controls menu', (tester) async {
      await _pumpMap(tester);
      await _openControlsEntry(tester, 'My Location');
      expect(_menuOpen(tester, 'map-controls-button'), isFalse);
      expect(find.text('My Location').hitTestable(), findsNothing);
      expect(find.byKey(const Key('map-menu-dismiss-barrier')), findsNothing);
      await tester.tap(find.byKey(const Key('map-controls-button')));
      await _settle(tester);
      expect(_menuOpen(tester, 'map-controls-button'), isTrue);
      await _disposeMap(tester);
    });

    testWidgets('Saved Hikes then Back returns to the open Tools menu', (
      tester,
    ) async {
      await _pumpMap(tester);
      await _openToolsEntry(tester, 'Hikes');
      expect(_menuOpen(tester, 'map-tools-button'), isTrue);
      await tester.tap(find.text('Saved Hikes'));
      await _settle(tester);
      expect(find.byType(SavedHikeTracksScreen), findsOneWidget);
      await _back(tester);
      expect(find.byType(SavedHikeTracksScreen), findsNothing);
      expect(_menuOpen(tester, 'map-tools-button'), isTrue);
      expect(find.text('Hikes').hitTestable(), findsOneWidget);
      // The menu still works after coming back.
      await tester.tap(find.text('Hikes').hitTestable());
      await _settle(tester);
      expect(find.text('Saved Hikes'), findsOneWidget);
      await _back(tester);
      await tester.tap(find.byKey(const Key('map-tools-button')));
      await _settle(tester);
      expect(_menuOpen(tester, 'map-tools-button'), isFalse);
      await _disposeMap(tester);
    });

    testWidgets('closing Settings returns to the open Map Controls menu', (
      tester,
    ) async {
      await _pumpMap(tester);
      await _openControlsEntry(tester, 'Settings');
      await tester.tap(find.byKey(const Key('toolbar-sheet-close')));
      await _settle(tester);
      expect(_menuOpen(tester, 'map-controls-button'), isTrue);
      expect(find.text('Offline Maps').hitTestable(), findsOneWidget);
      await _disposeMap(tester);
    });

    testWidgets('dismissing Compass returns to the open menu', (tester) async {
      await _pumpMap(tester);
      await _openControlsEntry(tester, 'Compass');
      expect(find.byType(CompassMenuSheet), findsOneWidget);
      await _back(tester);
      expect(_menuOpen(tester, 'map-controls-button'), isTrue);
      await _disposeMap(tester);
    });

    testWidgets('Firearms then Back returns to the open Tools menu', (
      tester,
    ) async {
      await _pumpMap(tester);
      await _openToolsEntry(tester, 'Firearms');
      await _back(tester);
      expect(_menuOpen(tester, 'map-tools-button'), isTrue);
      expect(find.text('Firearms').hitTestable(), findsOneWidget);
      await _disposeMap(tester);
    });

    testWidgets('a map action chosen inside a sheet collapses the menu', (
      tester,
    ) async {
      await _pumpMap(tester);
      await _openToolsEntry(tester, 'Hikes');
      await _tapOption(tester, const Key('hike-option-trails'));
      expect(_menuOpen(tester, 'map-tools-button'), isFalse);

      await _openLayers(tester);
      expect(_menuOpen(tester, 'map-controls-button'), isTrue);
      await _tapOption(tester, const Key('layers-option-trails'));
      expect(_menuOpen(tester, 'map-controls-button'), isFalse);
      await _disposeMap(tester);
    });

    testWidgets(
      'Remove all overlays turns every overlay off and it stays off',
      (tester) async {
        await _pumpMap(tester);
        const keys = [
          Key('layers-option-trails'),
          Key('layers-option-campsites'),
        ];
        for (final k in keys) {
          await _openLayers(tester);
          await _tapOption(tester, k);
          await tester.pump(const Duration(seconds: 5));
        }
        await _openLayers(tester);
        final on = keys.where((k) => _optionOn(tester, k)).toList();
        expect(on, keys);
        await tester.tap(find.byKey(const Key('layers-remove-all')));
        await _settle(tester);
        expect(find.byKey(const Key('layers-remove-all')), findsNothing);
        expect(find.text('All overlays removed'), findsOneWidget);
        expect(_menuOpen(tester, 'map-controls-button'), isFalse);

        await tester.pump(const Duration(seconds: 5));
        // Let the snackbar finish sliding away from the Map Controls button.
        await _settle(tester);
        expect(find.byType(SnackBar), findsNothing);
        await _openLayers(tester);
        for (final k in keys) {
          expect(_optionOn(tester, k), isFalse, reason: '$k');
        }
        final button = tester.widget<OutlinedButton>(
          find.byKey(const Key('layers-remove-all')),
        );
        expect(button.onPressed, isNull);
        await _disposeMap(tester);
      },
    );
  });
}
