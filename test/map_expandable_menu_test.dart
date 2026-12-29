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
import 'package:atlix/widgets/gps_hud.dart';
import 'package:atlix/widgets/map_expandable_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

// ── MapExpandableMenu in isolation ──────────────────────────────────

const _toolsKey = Key('tools-toggle');

Widget _roundButton(String id, VoidCallback onPressed) => SizedBox(
  width: 44,
  height: 44,
  child: FloatingActionButton(
    heroTag: id,
    mini: true,
    onPressed: onPressed,
    child: const Icon(Icons.star, size: 20),
  ),
);

/// Hosts a menu and mirrors how the map screen drives it: the host owns the
/// expanded flag and collapses when an entry asks it to.
class _MenuHost extends StatefulWidget {
  const _MenuHost({
    required this.side,
    required this.onPressed,
    this.showActiveDot = false,
    this.initiallyExpanded = false,
  });

  final MapMenuSide side;
  final void Function(String id) onPressed;
  final bool showActiveDot;
  final bool initiallyExpanded;

  @override
  State<_MenuHost> createState() => _MenuHostState();
}

class _MenuHostState extends State<_MenuHost> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: widget.side == MapMenuSide.left
              ? Alignment.bottomLeft
              : Alignment.bottomRight,
          child: MapExpandableMenu(
            side: widget.side,
            expanded: _expanded,
            icon: Icons.handyman,
            tooltip: 'Tools',
            toggleKey: _toolsKey,
            showActiveDot: widget.showActiveDot,
            onToggle: () => setState(() => _expanded = !_expanded),
            onEntryTap: (collapse) {
              if (collapse) setState(() => _expanded = false);
            },
            entries: [
              MapMenuEntry(
                id: 'weather',
                label: 'Weather',
                button: _roundButton(
                  'weather',
                  () => widget.onPressed('weather'),
                ),
              ),
              MapMenuEntry(
                id: 'trails',
                label: 'Trails',
                collapseOnTap: false,
                button: _roundButton(
                  'trails',
                  () => widget.onPressed('trails'),
                ),
              ),
              MapMenuEntry(
                id: 'property-lines',
                label: 'Property Lines',
                button: _roundButton(
                  'property-lines',
                  () => widget.onPressed('property-lines'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

// ── Real MapScreen (Tools vs Map Controls) ──────────────────────────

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
        create: (_) => SubscriptionCubit(SubscriptionService())..load(),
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
  await tester.pumpWidget(_mapApp());
  // Let the startup route transition and initial camera lookup finish so the
  // HUD is on screen and hit-testable.
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}

/// Unmounts the map and swallows the Mapbox platform-view plugin errors that
/// only happen because there is no native map in a widget test.
Future<void> _disposeMap(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 30));
  while (tester.takeException() != null) {}
}

bool _visible(WidgetTester tester, String text) =>
    find.text(text).hitTestable().evaluate().isNotEmpty;

void main() {
  group('MapExpandableMenu', () {
    testWidgets('collapsed shows only the toggle button', (tester) async {
      await tester.pumpWidget(
        _MenuHost(side: MapMenuSide.left, onPressed: (_) {}),
      );
      expect(find.byKey(_toolsKey), findsOneWidget);
      expect(find.byIcon(Icons.handyman), findsOneWidget);
      for (final label in ['Weather', 'Trails', 'Property Lines']) {
        expect(find.text(label), findsNothing);
      }
      expect(find.byKey(const Key('map-menu-item-weather')), findsNothing);
    });

    testWidgets('active dot shows only when showActiveDot is true', (
      tester,
    ) async {
      await tester.pumpWidget(
        _MenuHost(side: MapMenuSide.left, onPressed: (_) {}),
      );
      expect(find.byKey(const Key('map-tools-active-dot')), findsNothing);

      await tester.pumpWidget(
        _MenuHost(
          side: MapMenuSide.left,
          onPressed: (_) {},
          showActiveDot: true,
        ),
      );
      expect(find.byKey(const Key('map-tools-active-dot')), findsOneWidget);
    });

    testWidgets('active dot is hidden while the menu is expanded', (
      tester,
    ) async {
      await tester.pumpWidget(
        _MenuHost(
          side: MapMenuSide.right,
          onPressed: (_) {},
          showActiveDot: true,
          initiallyExpanded: true,
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('map-controls-active-dot')), findsNothing);
    });

    testWidgets('expanding shows every entry with its short label', (
      tester,
    ) async {
      await tester.pumpWidget(
        _MenuHost(side: MapMenuSide.left, onPressed: (_) {}),
      );
      await tester.tap(find.byKey(_toolsKey));
      await _settle(tester);

      for (final id in ['weather', 'trails', 'property-lines']) {
        expect(find.byKey(Key('map-menu-item-$id')), findsOneWidget);
      }
      for (final label in ['Weather', 'Trails', 'Property Lines']) {
        expect(find.text(label), findsOneWidget);
        expect(label.split(' ').length, lessThanOrEqualTo(2));
      }
      // Expanded toggle turns into a close button; tapping it collapses.
      expect(find.byIcon(Icons.close), findsOneWidget);
      await tester.tap(find.byKey(_toolsKey));
      await _settle(tester);
      expect(find.text('Weather'), findsNothing);
    });

    testWidgets('left menu puts the icon before the label', (tester) async {
      await tester.pumpWidget(
        _MenuHost(
          side: MapMenuSide.left,
          onPressed: (_) {},
          initiallyExpanded: true,
        ),
      );
      await _settle(tester);
      final item = find.byKey(const Key('map-menu-item-weather'));
      final icon = tester.getCenter(
        find.descendant(of: item, matching: find.byIcon(Icons.star)),
      );
      final label = tester.getCenter(
        find.descendant(of: item, matching: find.text('Weather')),
      );
      expect(icon.dx, lessThan(label.dx));
    });

    testWidgets('right menu puts the label before the icon', (tester) async {
      await tester.pumpWidget(
        _MenuHost(
          side: MapMenuSide.right,
          onPressed: (_) {},
          initiallyExpanded: true,
        ),
      );
      await _settle(tester);
      final item = find.byKey(const Key('map-menu-item-weather'));
      final icon = tester.getCenter(
        find.descendant(of: item, matching: find.byIcon(Icons.star)),
      );
      final label = tester.getCenter(
        find.descendant(of: item, matching: find.text('Weather')),
      );
      expect(label.dx, lessThan(icon.dx));
    });

    testWidgets('tapping an entry button runs it and collapses the menu', (
      tester,
    ) async {
      final pressed = <String>[];
      await tester.pumpWidget(
        _MenuHost(
          side: MapMenuSide.left,
          onPressed: pressed.add,
          initiallyExpanded: true,
        ),
      );
      await _settle(tester);
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('map-menu-item-weather')),
          matching: find.byIcon(Icons.star),
        ),
      );
      await _settle(tester);
      expect(pressed, ['weather']);
      expect(find.text('Weather'), findsNothing);
    });

    testWidgets('tapping an entry label runs the same button action', (
      tester,
    ) async {
      final pressed = <String>[];
      await tester.pumpWidget(
        _MenuHost(
          side: MapMenuSide.right,
          onPressed: pressed.add,
          initiallyExpanded: true,
        ),
      );
      await _settle(tester);
      await tester.tap(find.text('Property Lines'));
      await _settle(tester);
      expect(pressed, ['property-lines']);
      expect(find.text('Property Lines'), findsNothing);
    });

    testWidgets('an entry with collapseOnTap false keeps the menu open', (
      tester,
    ) async {
      final pressed = <String>[];
      await tester.pumpWidget(
        _MenuHost(
          side: MapMenuSide.left,
          onPressed: pressed.add,
          initiallyExpanded: true,
        ),
      );
      await _settle(tester);
      await tester.tap(find.text('Trails'));
      await _settle(tester);
      expect(pressed, ['trails']);
      expect(find.text('Trails'), findsOneWidget);
      expect(find.text('Weather'), findsOneWidget);
    });
  });

  group('MapScreen Tools and Map Controls menus', () {
    setUp(() {
      _hiveDir = Directory.systemTemp.createTempSync('atlix_menu_test');
      Hive.init(_hiveDir.path);
    });

    testWidgets('a tap in the gap between entries keeps the menu open', (
      tester,
    ) async {
      final pressed = <String>[];
      await tester.pumpWidget(
        _MenuHost(
          side: MapMenuSide.left,
          onPressed: pressed.add,
          initiallyExpanded: true,
        ),
      );
      await _settle(tester);
      final a = tester.getRect(find.byKey(const Key('map-menu-item-weather')));
      final b = tester.getRect(find.byKey(const Key('map-menu-item-trails')));
      final gapY = (a.bottom + b.top) / 2;
      await tester.tapAt(Offset(a.left + 10, gapY));
      await _settle(tester);
      expect(pressed, isEmpty);
      expect(find.text('Weather').hitTestable(), findsOneWidget);
    });

    testWidgets('a tap just above or below an entry presses that entry', (
      tester,
    ) async {
      final pressed = <String>[];
      await tester.pumpWidget(
        _MenuHost(
          side: MapMenuSide.left,
          onPressed: pressed.add,
          initiallyExpanded: true,
        ),
      );
      await _settle(tester);
      final trails = tester.getRect(
        find.byKey(const Key('map-menu-item-trails')),
      );
      expect(trails.height, greaterThanOrEqualTo(44));
      // 1 pt above the visible pill: inside the enlarged 48 pt target.
      await tester.tapAt(Offset(trails.left + 22, trails.top - 1));
      await _settle(tester);
      expect(pressed, ['trails']);
      // collapseOnTap false for trails: still open.
      expect(find.text('Trails').hitTestable(), findsOneWidget);
    });

    testWidgets('entry touch targets are at least 48 pt tall', (tester) async {
      await tester.pumpWidget(
        _MenuHost(
          side: MapMenuSide.right,
          onPressed: (_) {},
          initiallyExpanded: true,
        ),
      );
      await _settle(tester);
      final pill = tester.getRect(
        find.byKey(const Key('map-menu-item-weather')),
      );
      final row = tester.getRect(
        find
            .ancestor(
              of: find.byKey(const Key('map-menu-item-weather')),
              matching: find.byType(Listener),
            )
            .first,
      );
      expect(pill.height, 44);
      expect(row.height, greaterThanOrEqualTo(48));
    });

    testWidgets(
      'the toggle has a working 48 pt target and near-misses do not dismiss',
      (tester) async {
        for (final side in MapMenuSide.values) {
          for (final expanded in [false, true]) {
            var toggles = 0;
            var outside = 0;
            await tester.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: Stack(
                    children: [
                      // Stands in for the map's tap-outside dismiss barrier.
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => outside++,
                        ),
                      ),
                      Align(
                        alignment: side == MapMenuSide.left
                            ? Alignment.bottomLeft
                            : Alignment.bottomRight,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: MapExpandableMenu(
                            side: side,
                            expanded: expanded,
                            icon: Icons.handyman,
                            tooltip: 'Tools',
                            toggleKey: _toolsKey,
                            onToggle: () => toggles++,
                            onEntryTap: (_) {},
                            entries: [
                              MapMenuEntry(
                                id: 'weather',
                                label: 'Weather',
                                button: _roundButton('weather', () {}),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
            await _settle(tester);
            final r = tester.getRect(find.byKey(_toolsKey));
            expect(r.size, const Size(44, 44));
            final halo = <Offset>[
              Offset(r.left - 1.5, r.center.dy),
              Offset(r.right + 1.5, r.center.dy),
              Offset(r.center.dx, r.bottom + 1.5),
              if (!expanded) Offset(r.center.dx, r.top - 1.5),
            ];
            for (final p in halo) {
              await tester.tapAt(p);
              await tester.pump();
            }
            expect(toggles, halo.length, reason: '$side expanded=$expanded');
            expect(outside, 0, reason: '$side expanded=$expanded');

            // Just beyond the 48 pt target the tap reaches the barrier.
            await tester.tapAt(Offset(r.center.dx, r.bottom + 4));
            await tester.pump();
            expect(toggles, halo.length);
            expect(outside, 1);

            // The button itself still toggles exactly once.
            await tester.tap(find.byKey(_toolsKey));
            await tester.pump();
            expect(toggles, halo.length + 1);
          }
        }
      },
    );

    testWidgets('collapsed map shows both toggles and no entries', (
      tester,
    ) async {
      await _pumpMap(tester);
      expect(find.byKey(const Key('map-tools-button')), findsOneWidget);
      expect(find.byKey(const Key('map-controls-button')), findsOneWidget);
      expect(find.text('Land Overlay'), findsNothing);
      expect(find.text('Settings'), findsNothing);
      expect(find.byKey(const Key('map-menu-dismiss-barrier')), findsNothing);
      await _disposeMap(tester);
    });

    testWidgets(
      'Tools expands without Layers or Measure, and includes Firearms',
      (tester) async {
        await _pumpMap(tester);
        await tester.tap(find.byKey(const Key('map-tools-button')));
        await _settle(tester);
        for (final label in [
          'Ballistics',
          'Firearms',
          'Weather',
          'Night Sky',
          'Camping',
          'Hikes',
          'Field Manual',
          'Identify',
        ]) {
          expect(_visible(tester, label), isTrue, reason: label);
          expect(label.split(' ').length, lessThanOrEqualTo(2));
        }
        // Individual layers and Trails moved into submenus.
        for (final moved in [
          'Land Overlay',
          'Setbacks',
          'Property Lines',
          'Hunting Units',
          'Trails',
        ]) {
          expect(_visible(tester, moved), isFalse, reason: moved);
        }
        expect(find.text('Settings'), findsNothing);
        expect(_visible(tester, 'Layers'), isFalse);
        expect(_visible(tester, 'Measure'), isFalse);
        await _disposeMap(tester);
      },
    );

    testWidgets('Measure is in the Map Controls menu and starts measure mode', (
      tester,
    ) async {
      await _pumpMap(tester);
      expect(find.byKey(const Key('map-controls-active-dot')), findsNothing);

      await tester.tap(find.byKey(const Key('map-controls-button')));
      await _settle(tester);
      final measureItem = find.byKey(const Key('map-menu-item-measure'));
      expect(measureItem, findsOneWidget);
      expect(_visible(tester, 'Measure'), isTrue);
      expect(
        find.descendant(
          of: measureItem,
          matching: find.byIcon(Icons.straighten),
        ),
        findsOneWidget,
      );
      expect(find.text('Tap the map to start measuring'), findsNothing);

      await tester.tap(find.text('Measure'));
      await _settle(tester);
      // Measure mode is on and the Map Controls menu collapsed.
      expect(find.text('Tap the map to start measuring'), findsOneWidget);
      expect(find.byKey(const ValueKey('measure-close')), findsOneWidget);
      expect(_visible(tester, 'Measure'), isFalse);
      // Collapsed Map Controls button shows the active dot while measuring.
      expect(find.byKey(const Key('map-controls-active-dot')), findsOneWidget);

      // Reopening Map Controls shows the Measure button highlighted.
      await tester.tap(find.byKey(const Key('map-controls-button')));
      await _settle(tester);
      FloatingActionButton measureFab() => tester.widget<FloatingActionButton>(
        find.byKey(const Key('map-measure-button')),
      );
      expect(measureFab().backgroundColor, Colors.orangeAccent);

      // Tapping Measure again stops measuring and collapses the menu.
      await tester.tap(find.text('Measure'));
      await _settle(tester);
      expect(find.text('Tap the map to start measuring'), findsNothing);
      expect(_visible(tester, 'Measure'), isFalse);
      expect(find.byKey(const Key('map-controls-active-dot')), findsNothing);
      await _disposeMap(tester);
    });

    testWidgets(
      'ending Measure from the Measure panel close button clears the right '
      'Map Controls active dot',
      (tester) async {
        await _pumpMap(tester);
        expect(find.byKey(const Key('map-controls-active-dot')), findsNothing);

        await tester.tap(find.byKey(const Key('map-controls-button')));
        await _settle(tester);
        await tester.tap(find.text('Measure'));
        await _settle(tester);
        expect(find.byKey(const ValueKey('measure-close')), findsOneWidget);
        expect(
          find.byKey(const Key('map-controls-active-dot')),
          findsOneWidget,
        );

        // Close Measure from its panel, not from the Measure button.
        await tester.tap(find.byKey(const ValueKey('measure-close')));
        await _settle(tester);
        expect(find.byKey(const ValueKey('measure-close')), findsNothing);
        expect(find.text('Tap the map to start measuring'), findsNothing);
        expect(
          find.byKey(const Key('map-controls-active-dot')),
          findsNothing,
          reason: 'the right dot must clear when Measure ends from its panel',
        );
        await _disposeMap(tester);
      },
    );

    testWidgets(
      'Hikes sheet offers Trails and no longer offers Measure Distance',
      (tester) async {
        await _pumpMap(tester);
        await tester.tap(find.byKey(const Key('map-tools-button')));
        await _settle(tester);
        await tester.tap(find.text('Hikes'));
        await _settle(tester);
        expect(find.text('Saved Hikes'), findsOneWidget);
        expect(find.text('Trails'), findsOneWidget);
        expect(find.text('Measure Distance'), findsNothing);
        await _disposeMap(tester);
      },
    );

    testWidgets(
      'opening one menu closes the other and right menu has Layers and Measure',
      (tester) async {
        await _pumpMap(tester);
        await tester.tap(find.byKey(const Key('map-tools-button')));
        await _settle(tester);
        expect(_visible(tester, 'Weather'), isTrue);
        // Collapsed Map Controls button uses a map icon.
        expect(
          find.descendant(
            of: find.byKey(const Key('map-controls-button')),
            matching: find.byIcon(Icons.map_outlined),
          ),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('map-controls-button')));
        await _settle(tester);
        expect(_visible(tester, 'Weather'), isFalse);
        for (final label in [
          'Settings',
          'Offline Maps',
          'Layers',
          'Measure',
          '3D Terrain',
          'Compass',
          'My Location',
          'Shooter',
        ]) {
          expect(_visible(tester, label), isTrue, reason: label);
        }
        expect(_visible(tester, 'Firearms'), isFalse);

        await tester.tap(find.byKey(const Key('map-tools-button')));
        await _settle(tester);
        expect(_visible(tester, 'Settings'), isFalse);
        expect(_visible(tester, 'Weather'), isTrue);
        await _disposeMap(tester);
      },
    );

    testWidgets('Field Manual is in Tools and opens from there', (
      tester,
    ) async {
      await _pumpMap(tester);
      await tester.tap(find.byKey(const Key('map-tools-button')));
      await _settle(tester);
      expect(_visible(tester, 'Field Manual'), isTrue);
      // Field Manual is free, so its icon is plain white like the other
      // unlocked tool icons (it used to be light green).
      final fmIcon = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const Key('left-tool-field-manual')),
          matching: find.byIcon(Icons.menu_book),
        ),
      );
      expect(fmIcon.color, Colors.white);
      await tester.tap(find.text('Field Manual'));
      await _settle(tester);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Field Manual'), findsWidgets);
      // The Field Manual screen itself is open (its search / guide list).
      expect(
        find.byKey(const Key('left-tool-field-manual')).hitTestable(),
        findsNothing,
      );
      await _disposeMap(tester);
    });

    testWidgets('tapping outside dismisses the open menu', (tester) async {
      await _pumpMap(tester);
      await tester.tap(find.byKey(const Key('map-controls-button')));
      await _settle(tester);
      expect(_visible(tester, 'Settings'), isTrue);
      expect(find.byKey(const Key('map-menu-dismiss-barrier')), findsOneWidget);

      // Middle of the map, away from any HUD control. (400 sat on the
      // Settings entry once each entry got a 48 pt touch target.)
      await tester.tapAt(const Offset(195, 300));
      await _settle(tester);
      expect(_visible(tester, 'Settings'), isFalse);
      expect(find.byKey(const Key('map-menu-dismiss-barrier')), findsNothing);
      expect(find.byKey(const Key('map-controls-button')), findsOneWidget);
      await _disposeMap(tester);
    });

    Future<void> pumpMapSized(
      WidgetTester tester,
      Size logical, {
      FakeViewPadding padding = FakeViewPadding.zero,
    }) async {
      tester.view.physicalSize = logical * 3;
      tester.view.devicePixelRatio = 3;
      tester.view.padding = padding;
      tester.view.viewPadding = padding;
      addTearDown(tester.view.reset);
      _mockChannels(tester);
      await tester.pumpWidget(_mapApp());
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    ScrollPosition menuScroll(WidgetTester tester, Key toggle) {
      final scrollable = find.descendant(
        of: find.ancestor(
          of: find.byKey(toggle),
          matching: find.byType(MapExpandableMenu),
        ),
        matching: find.byKey(const Key('map-menu-entries-scroll')),
      );
      return tester
          .state<ScrollableState>(
            find.descendant(of: scrollable, matching: find.byType(Scrollable)),
          )
          .position;
    }

    testWidgets(
      'landscape: expanded menus stay below the top HUD, scroll, and keep the toggle visible',
      (tester) async {
        // iPhone 16e landscape with typical insets (sides 47, bottom 21).
        await pumpMapSized(
          tester,
          const Size(844, 390),
          padding: const FakeViewPadding(left: 141, right: 141, bottom: 63),
        );
        for (final (toggle, top, bottom) in [
          (const Key('map-tools-button'), 'Ballistics', 'Identify'),
          (const Key('map-controls-button'), 'Settings', 'Shooter'),
        ]) {
          await tester.tap(find.byKey(toggle));
          await _settle(tester);

          final toggleRect = tester.getRect(find.byKey(toggle));
          expect(toggleRect.top, greaterThanOrEqualTo(0), reason: '$toggle');
          expect(toggleRect.bottom, lessThanOrEqualTo(390), reason: '$toggle');
          expect(find.byKey(toggle).hitTestable(), findsOneWidget);

          final scroll = menuScroll(tester, toggle);
          expect(scroll.maxScrollExtent, greaterThan(0), reason: '$toggle');
          // Starts at the entries nearest the toggle.
          expect(scroll.pixels, scroll.maxScrollExtent, reason: '$toggle');
          expect(_visible(tester, bottom), isTrue, reason: bottom);
          expect(_visible(tester, top), isFalse, reason: top);

          // The entries viewport starts below the top HUD row.
          final viewport = tester.getRect(
            find.byKey(const Key('map-menu-entries-scroll')).hitTestable(),
          );
          final gps = tester.getRect(find.byKey(kGpsHudKey));
          expect(
            viewport.top,
            greaterThanOrEqualTo(gps.bottom),
            reason: '$toggle viewport $viewport gps $gps',
          );
          expect(viewport.bottom, lessThanOrEqualTo(toggleRect.top));

          // Scroll to the far end: the top entry becomes reachable.
          scroll.jumpTo(0);
          await _settle(tester);
          expect(_visible(tester, top), isTrue, reason: top);
          // Toggle still pinned.
          expect(tester.getRect(find.byKey(toggle)), toggleRect);

          // A drag inside the menu scrolls it and does not dismiss it.
          await tester.drag(find.text(top), const Offset(0, -120));
          await _settle(tester);
          expect(scroll.pixels, greaterThan(0), reason: '$toggle');
          expect(
            find.byKey(const Key('map-menu-dismiss-barrier')),
            findsOneWidget,
            reason: '$toggle',
          );

          // Back at the bottom, the last entry can be tapped.
          scroll.jumpTo(scroll.maxScrollExtent);
          await _settle(tester);
          expect(_visible(tester, bottom), isTrue, reason: bottom);
          await tester.tap(find.text(bottom));
          await _settle(tester);
          await tester.pump(const Duration(milliseconds: 400));
          // Entry tap fired: its sheet opened over the map.
          final nav = tester.state<NavigatorState>(
            find.byType(Navigator).first,
          );
          expect(nav.canPop(), isTrue, reason: '$toggle after tapping $bottom');
          // Close whatever the entry opened, back to the map.
          nav.popUntil((r) => r.isFirst);
          await _settle(tester);
          // Both entries open a sheet, so the menu is still open.
          expect(
            find.byKey(const Key('map-menu-dismiss-barrier')),
            findsOneWidget,
            reason: '$toggle after closing $bottom',
          );
          await tester.tap(find.byKey(toggle));
          await _settle(tester);
        }
        await _disposeMap(tester);
      },
    );

    testWidgets(
      'landscape with a banner ad below the map: expanded menus stay below the top HUD',
      (tester) async {
        // iPhone 16e landscape with typical insets (sides 47, bottom 21).
        tester.view.physicalSize = const Size(844, 390) * 3;
        tester.view.devicePixelRatio = 3;
        const padding = FakeViewPadding(left: 141, right: 141, bottom: 63);
        tester.view.padding = padding;
        tester.view.viewPadding = padding;
        addTearDown(tester.view.reset);
        _mockChannels(tester);
        // The device shows a banner ad under the map (measured on the
        // iPhone 16e: map area 280 pt of the 390 pt screen), so the map is
        // shorter than MediaQuery.size.height.
        const banner = 110.0;
        await tester.pumpWidget(
          Column(
            children: [
              Expanded(child: _mapApp()),
              const SizedBox(height: banner),
            ],
          ),
        );
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 300));
        }
        const mapBottom = 390.0 - banner;
        for (final (toggle, top, bottom) in [
          (const Key('map-tools-button'), 'Ballistics', 'Identify'),
          (const Key('map-controls-button'), 'Settings', 'Shooter'),
        ]) {
          await tester.tap(find.byKey(toggle));
          await _settle(tester);

          final toggleRect = tester.getRect(find.byKey(toggle));
          expect(toggleRect.bottom, lessThanOrEqualTo(mapBottom), reason: '$toggle');
          expect(find.byKey(toggle).hitTestable(), findsOneWidget);

          final scroll = menuScroll(tester, toggle);
          expect(scroll.maxScrollExtent, greaterThan(0), reason: '$toggle');
          expect(scroll.pixels, scroll.maxScrollExtent, reason: '$toggle');
          expect(_visible(tester, bottom), isTrue, reason: bottom);

          final viewport = tester.getRect(
            find.byKey(const Key('map-menu-entries-scroll')).hitTestable(),
          );
          final gps = tester.getRect(find.byKey(kGpsHudKey));
          expect(
            viewport.top,
            greaterThanOrEqualTo(gps.bottom),
            reason: '$toggle viewport $viewport gps $gps',
          );
          expect(viewport.bottom, lessThanOrEqualTo(toggleRect.top));

          scroll.jumpTo(0);
          await _settle(tester);
          expect(_visible(tester, top), isTrue, reason: top);
          final topViewport = tester.getRect(
            find.byKey(const Key('map-menu-entries-scroll')).hitTestable(),
          );
          expect(
            topViewport.top,
            greaterThanOrEqualTo(gps.bottom),
            reason: '$toggle top viewport $topViewport gps $gps',
          );
          expect(tester.getRect(find.byKey(toggle)), toggleRect);

          await tester.tap(find.byKey(toggle));
          await _settle(tester);
        }
        await _disposeMap(tester);
      },
    );

    testWidgets('portrait: menus fit, do not scroll, and lay out as before', (
      tester,
    ) async {
      await _pumpMap(tester);
      for (final (toggle, top, bottom) in [
        (const Key('map-tools-button'), 'Ballistics', 'Identify'),
        (const Key('map-controls-button'), 'Settings', 'Shooter'),
      ]) {
        final collapsedToggle = tester.getRect(find.byKey(toggle));
        await tester.tap(find.byKey(toggle));
        await _settle(tester);
        expect(tester.getRect(find.byKey(toggle)), collapsedToggle);
        final scroll = menuScroll(tester, toggle);
        expect(scroll.maxScrollExtent, 0, reason: '$toggle');
        expect(_visible(tester, top), isTrue, reason: top);
        expect(_visible(tester, bottom), isTrue, reason: bottom);

        // Viewport is exactly as tall as its entries: no extra space.
        final viewport = tester.getRect(
          find.byKey(const Key('map-menu-entries-scroll')),
        );
        final first = tester.getRect(
          find.byKey(Key('map-menu-item-${top.toLowerCase()}')),
        );
        final last = tester.getRect(
          find.byKey(Key('map-menu-item-${bottom.toLowerCase()}')),
        );
        // Rows carry 2 pt of transparent touch padding above and below the pill.
        expect(viewport.top, closeTo(first.top - 2, 0.01), reason: '$toggle');
        expect(
          viewport.bottom,
          closeTo(last.bottom + 2, 0.01),
          reason: '$toggle',
        );

        // A vertical drag does not move anything and does not dismiss.
        await tester.drag(find.text(bottom), const Offset(0, -60));
        await _settle(tester);
        expect(scroll.pixels, 0);
        expect(
          find.byKey(const Key('map-menu-dismiss-barrier')),
          findsOneWidget,
        );
        expect(_visible(tester, top), isTrue, reason: top);

        await tester.tap(find.byKey(toggle));
        await _settle(tester);
      }
      await _disposeMap(tester);
    });
  });
}
