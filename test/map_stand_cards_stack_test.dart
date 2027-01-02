import 'package:atlix/models/poi.dart';
import 'package:atlix/services/poi_service.dart';
import 'package:atlix/services/hunting_spot_service.dart';
import 'package:atlix/widgets/stands/best_stands_sheet.dart';
import 'package:atlix/widgets/stands/hunting_spot_map_card.dart';
import 'package:atlix/widgets/weather/location_weather_sheet.dart';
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
int _mockManager = 0;

void _mockChannels(WidgetTester tester) {
  final msgr = tester.binding.defaultBinaryMessenger;
  msgr.allMessagesHandler = (channel, handler, message) {
    if (handler != null) return handler(message);
    if (channel.startsWith('dev.flutter.pigeon.mapbox_maps_flutter')) {
      if (channel.contains('/')) {
        return Future.value(const StandardMethodCodec().encodeSuccessEnvelope(null));
      }
      return Future.value(const StandardMessageCodec().encodeMessage(<Object?>[null]));
    }
    if (channel.startsWith('plugins.flutter.io.') ||
        channel.startsWith('flutter/platform_views')) {
      if (message != null) {
        final call = const StandardMethodCodec().decodeMethodCall(message);
        if (call.method == 'annotation#create_manager') {
          return Future.value(
            const StandardMethodCodec().encodeSuccessEnvelope(
              'manager-${++_mockManager}',
            ),
          );
        }
      }
      return Future.value(const StandardMethodCodec().encodeSuccessEnvelope(null));
    }
    if (channel == 'dev.markcwatson.atlix/gnss_status') {
      return Future.value(const StandardMethodCodec().encodeSuccessEnvelope(null));
    }
    return msgr.delegate.send(channel, message);
  };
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

bool _storageStarted = false;
final List<Directory> _storageDirs = [];

Future<void> _proHive() async {
  if (!_storageStarted) {
    _hiveDir = Directory.systemTemp.createTempSync('atlix_stand_stack');
    _storageDirs.add(_hiveDir);
    Hive.init(_hiveDir.path);
    await Hive.openBox<dynamic>(
      SubscriptionService.subscriptionBoxName,
      bytes: Uint8List(0),
    );
    await Hive.openBox<dynamic>('settings', bytes: Uint8List(0));
    await Hive.openBox<String>('poi_pins', bytes: Uint8List(0));
    await Hive.openBox<String>(HuntingSpotService.boxName, bytes: Uint8List(0));
    _storageStarted = true;
  }
  await Hive.box<String>('poi_pins').clear();
  await Hive.box<String>(HuntingSpotService.boxName).clear();
  await Hive.box<dynamic>('settings').clear();
  await Hive.box<dynamic>(SubscriptionService.subscriptionBoxName).put(
    SubscriptionService.proActiveKey,
    true,
  );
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

Future<void> _open(WidgetTester tester, String menu) async {
  await tester.tap(find.byKey(Key(menu)));
  await _settle(tester);
}

void _set(Cubit<dynamic> cubit, dynamic state) {
  // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
  (cubit as dynamic).emit(state);
}


const _screens = <({String name, Size size, EdgeInsets padding})>[
  (
    name: 'small 320 pt phone',
    size: Size(320, 568),
    padding: EdgeInsets.only(top: 20),
  ),
  (
    name: 'medium phone',
    size: Size(390, 844),
    padding: EdgeInsets.only(top: 47, bottom: 34),
  ),
  (
    name: 'large phone',
    size: Size(440, 956),
    padding: EdgeInsets.only(top: 62, bottom: 34),
  ),
];

final _stand = find.byType(HuntingSpotMapCard);
Finder _standSurface() {
  final min = find.byKey(const ValueKey('hunting-spot-map-card-minimized'));
  return min.evaluate().isNotEmpty
      ? min
      : find.byKey(const ValueKey('hunting-spot-map-card'));
}

final _thermal = find.byKey(const Key('thermal-control-panel'));
Finder _shot() => find.byWidgetPredicate(
  (w) => w.runtimeType.toString() == '_DismissibleSolutionCard',
);
Finder _patternCard() => find.byWidgetPredicate(
  (w) => w.runtimeType.toString() == '_DismissiblePatternCard',
);

Future<void> _realSettle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 200));
  }
  await _settle(tester);
}

Future<void> _start(
  WidgetTester tester,
  ({String name, Size size, EdgeInsets padding}) screen, {
  bool thermals = true,
}) async {
  await _pumpMap(tester);
  await _open(tester, 'map-tools-button');
  tester
      .widget<FloatingActionButton>(
        find.byKey(const Key('left-tool-best-stands')),
      )
      .onPressed!();
  await _realSettle(tester);
  expect(find.byType(BestStandsSheet), findsOneWidget);
  final sheet = tester.widget<BestStandsSheet>(find.byType(BestStandsSheet));
  Navigator.of(tester.element(find.byType(BestStandsSheet))).pop();
  sheet.onSelectStand(sheet.allPois.firstWhere((p) => p.id == 'stand-overlap'));
  await _realSettle(tester);
  expect(_stand, findsOneWidget);
  if (thermals) {
    tester.widget<HuntingSpotMapCard>(_stand).onToggleThermals!();
    await _realSettle(tester);
  }

  tester.view.physicalSize = screen.size * 3;
  tester.view.devicePixelRatio = 3;
  tester.view.padding = FakeViewPadding(
    left: screen.padding.left * 3,
    top: screen.padding.top * 3,
    right: screen.padding.right * 3,
    bottom: screen.padding.bottom * 3,
  );
  tester.view.viewPadding = FakeViewPadding(
    top: screen.padding.top * 3,
    bottom: screen.padding.bottom * 3,
  );
  await _settle(tester);
}

void _expectClear(WidgetTester tester, List<Finder> cards) {
  final screen =
      Offset.zero &
      (tester.view.physicalSize / tester.view.devicePixelRatio);
  final rects = <Rect>[];
  for (final c in cards) {
    expect(c, findsOneWidget);
    // A tall card scrolls inside its clipped viewport. Measure the part that
    // is actually visible, keeping the card's own horizontal bounds.
    final inner = tester.getRect(c);
    final viewport = tester.getRect(
      find.ancestor(of: c, matching: find.byType(MapMenuCard)).first,
    );
    final r = Rect.fromLTRB(
      inner.left,
      inner.top > viewport.top ? inner.top : viewport.top,
      inner.right,
      inner.bottom < viewport.bottom ? inner.bottom : viewport.bottom,
    );
    rects.add(r);
    expect(r.height, greaterThan(20), reason: '$c collapsed: $r');
    expect(r.top, greaterThanOrEqualTo(screen.top - 0.5), reason: '$c $r');
    expect(r.bottom, lessThanOrEqualTo(screen.bottom + 0.5), reason: '$c $r');
    expect(r.left, greaterThanOrEqualTo(screen.left - 0.5), reason: '$c $r');
    expect(r.right, lessThanOrEqualTo(screen.right + 0.5), reason: '$c $r');
  }
  for (var i = 0; i < rects.length; i++) {
    for (var j = i + 1; j < rects.length; j++) {
      final overlap = rects[i].intersect(rects[j]);
      expect(
        overlap.width > 0.5 && overlap.height > 0.5,
        isFalse,
        reason: '${cards[i]} ${rects[i]} overlaps ${cards[j]} ${rects[j]}',
      );
    }
  }
}

Future<void> _minimize(WidgetTester tester) async {
  final button = find.byKey(const ValueKey('spot-card-minimize'));
  await tester.ensureVisible(button);
  await tester.tap(button);
  await _settle(tester);
  expect(
    find.byKey(const ValueKey('hunting-spot-map-card-minimized')),
    findsOneWidget,
  );
}

Future<void> _expand(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('spot-card-expand-card')));
  await _settle(tester);
  expect(find.byKey(const ValueKey('hunting-spot-map-card')), findsOneWidget);
}


void _stackTest(String name, Future<void> Function(WidgetTester) body) {
  testWidgets(name, (tester) async {
    try {
      await body(tester);
    } finally {
      if (find.byType(MapScreen).evaluate().isNotEmpty) {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 30));
      }
    }
  }, timeout: const Timeout(Duration(seconds: 60)));
}

void main() {
  setUpAll(() async {
    final fonts = Directory(
      '/workspace/flutter-sdk-box/flutter/bin/cache/artifacts/material_fonts',
    );
    var dir = File(Platform.resolvedExecutable).parent;
    Directory? found;
    for (var i = 0; i < 7; i++) {
      final d = Directory('${dir.path}/bin/cache/artifacts/material_fonts');
      if (d.existsSync()) {
        found = d;
        break;
      }
      dir = dir.parent;
    }
    final loader = FontLoader('Roboto');
    final use = found ?? (fonts.existsSync() ? fonts : null);
    if (use == null) return;
    for (final name in [
      'Roboto-Regular.ttf',
      'Roboto-Medium.ttf',
      'Roboto-Bold.ttf',
    ]) {
      loader.addFont(
        Future.value(
          ByteData.sublistView(File('${use.path}/$name').readAsBytesSync()),
        ),
      );
    }
    await loader.load();
  });

  setUp(() async {
    await _proHive();
    final box = await Hive.openBox<dynamic>('settings');
    await box.put('thermals_display_mode', ThermalDisplayMode.off.name);
    final poi = Poi(
      id: 'stand-overlap',
      typeId: 'tree_stand',
      latitude: 45.585,
      longitude: -63.57,
      name: 'S2E5-2a',
      timestamp: DateTime(2027, 1, 1),
    );
    await PoiService().save(poi);
    await HuntingSpotService.instance.ensureSpotForStand(poi);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.allMessagesHandler = null;
  });

  tearDownAll(() {
    for (final dir in _storageDirs) {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  });

  for (final screen in _screens) {
    _stackTest('stand card and thermals stack on ${screen.name}', (
      tester,
    ) async {
      await _start(tester, screen, thermals: false);
      final expandedStand = tester.getRect(_standSurface());
      tester.widget<HuntingSpotMapCard>(_stand).onToggleThermals!();
      await _realSettle(tester);
      expect(_thermal, findsOneWidget);
      _expectClear(tester, [_standSurface(), _thermal]);
      expect(
        tester.getRect(_thermal).bottom,
        lessThanOrEqualTo(
          tester
              .getRect(
                find
                    .ancestor(
                      of: _standSurface(),
                      matching: find.byType(MapMenuCard),
                    )
                    .first,
              )
              .top,
        ),
      );

      await _minimize(tester);
      _expectClear(tester, [_standSurface(), _thermal]);
      expect(
        tester.getRect(_thermal).bottom,
        lessThanOrEqualTo(tester.getRect(_standSurface()).top),
      );

      // Collapsing the thermals panel keeps the two cards stacked.
      await tester.ensureVisible(
        find.byKey(const Key('thermal-panel-collapse')),
      );
      await tester.tap(find.byKey(const Key('thermal-panel-collapse')));
      await _settle(tester);
      expect(
        tester.widget<ThermalControlPanel>(find.byType(ThermalControlPanel))
            .collapsed,
        isTrue,
      );
      _expectClear(tester, [_standSurface(), _thermal]);
      await tester.tap(find.byKey(const Key('thermal-panel-collapse')));
      await _settle(tester);
      _expectClear(tester, [_standSurface(), _thermal]);

      await _expand(tester);
      _expectClear(tester, [_standSurface(), _thermal]);

      // Closing the stand returns the thermals panel to the bottom.
      tester.widget<HuntingSpotMapCard>(_stand).onClose();
      await _realSettle(tester);
      expect(_stand, findsNothing);
      expect(tester.getRect(_thermal).bottom, closeTo(expandedStand.bottom, 1));
      await _disposeMap(tester);
    });

    for (final kind in ['saved hike', 'GPX route', 'shot', 'shotgun']) {
      _stackTest('stand card and $kind stack on ${screen.name}', (
        tester,
      ) async {
        await _start(tester, screen, thermals: false);
        final context = _mapContext(tester);
        late Finder other;
        switch (kind) {
          case 'saved hike':
            context.read<ShownHikeCubit>().show(_hike);
            other = find.byKey(const ValueKey('shown-hike-card'));
          case 'GPX route':
            final route = GpxParser.parse(_gpx);
            _set(
              context.read<GpxRouteCubit>(),
              GpxRouteState(
                routes: [route],
                activeRouteId: route.id,
                visible: true,
              ),
            );
            other = find.byType(ActiveRouteCard);
          case 'shot':
            _set(
              context.read<SolutionCubit>(),
              const SolutionReady(_solution),
            );
            other = _shot();
          default:
            _set(
              context.read<ShotgunPatternCubit>(),
              PatternReady(_pattern, setup: ShotgunSetup.default12gaMod()),
            );
            other = _patternCard();
        }
        await _realSettle(tester);
        _expectClear(tester, [_standSurface(), other]);
        await _minimize(tester);
        _expectClear(tester, [_standSurface(), other]);

        tester.widget<HuntingSpotMapCard>(_stand).onToggleThermals!();
        await _realSettle(tester);
        _expectClear(tester, [_standSurface(), other, _thermal]);
        await _disposeMap(tester);
      });
    }

    _stackTest('weather sheet opens over the stand card on ${screen.name}', (
      tester,
    ) async {
      await _start(tester, screen);
      for (var i = 0; i < 2; i++) {
        if (i == 1) await _minimize(tester);
        unawaited(
          LocationWeatherSheet.show(
            _mapContext(tester),
            builder: (_) => LocationWeatherSheet(
              latitude: 45.585,
              longitude: -63.57,
              isPro: true,
              onUpgrade: () {},
            ),
          ),
        );
        await _realSettle(tester);
        final weather = find.byType(LocationWeatherSheet);
        expect(weather, findsOneWidget);
        expect(_standSurface().hitTestable(), findsNothing);
        Navigator.of(tester.element(weather)).pop();
        await _realSettle(tester);
        expect(weather, findsNothing);
        _expectClear(tester, [_standSurface(), _thermal]);
        expect(_standSurface().hitTestable(), findsOneWidget);
      }
      await _disposeMap(tester);
    });
  }
}
