import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

import 'package:atlix/models/track_result.dart';
import 'package:atlix/widgets/toolbar_sheets.dart';

Future<void> _open(WidgetTester tester, WidgetBuilder sheet) async {
  await tester.binding.setSurfaceSize(const Size(430, 932));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => showToolbarSheet<void>(context, builder: sheet),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  group('AI menu', () {
    testWidgets('offers new vs saved identifications', (tester) async {
      var newTaps = 0, savedTaps = 0;
      await _open(
        tester,
        (_) => AiMenuSheet(
          isPro: true,
          onNew: () => newTaps++,
          onSaved: () => savedTaps++,
          onUpgrade: () => fail('Pro user must not see the paywall'),
        ),
      );
      expect(find.text('AI Identify'), findsOneWidget);
      expect(find.text('New Identification'), findsOneWidget);
      expect(find.text('Saved Identifications'), findsOneWidget);

      await tester.tap(find.text('New Identification'));
      await tester.tap(find.text('Saved Identifications'));
      expect(newTaps, 1);
      expect(savedTaps, 1);
      expect(find.byKey(const ValueKey('pro-lock')), findsNothing);
    });

    testWidgets('free user reaches saved identifications, new is paywalled', (
      tester,
    ) async {
      var newTaps = 0, savedTaps = 0, upgrades = 0;
      await _open(
        tester,
        (_) => AiMenuSheet(
          isPro: false,
          onNew: () => newTaps++,
          onSaved: () => savedTaps++,
          onUpgrade: () => upgrades++,
        ),
      );
      expect(find.text('New Identification'), findsOneWidget);
      expect(find.text('Saved Identifications'), findsOneWidget);
      // Only the New option carries the Pro lock.
      expect(find.byKey(const ValueKey('pro-lock')), findsOneWidget);
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('New Identification'),
            matching: find.byType(ListTile),
          ),
          matching: find.byKey(const ValueKey('pro-lock')),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Saved Identifications'));
      expect(savedTaps, 1, reason: 'saved identifications are free');
      expect(upgrades, 0);

      await tester.tap(find.text('New Identification'));
      expect(newTaps, 0, reason: 'new identification is Pro-only');
      expect(upgrades, 1);
    });

    testWidgets('type picker keeps every classifier reachable', (tester) async {
      var plant = 0;
      final started = <(TraceType, ImageSource)>[];
      await _open(
        tester,
        (_) => AiTypeSheet(
          onPlant: () => plant++,
          onTrace: (t, s) => started.add((t, s)),
        ),
      );
      expect(find.text('Plant'), findsOneWidget);
      expect(find.text('Animal photo'), findsOneWidget);
      expect(find.text('Footprint'), findsOneWidget);
      expect(find.text('Scat / Feces'), findsOneWidget);

      await tester.tap(find.text('Plant'));
      expect(plant, 1);

      // Camera and Photos buttons, top to bottom: photo, footprint, scat.
      final cameras = find.byTooltip('Camera');
      final photos = find.byTooltip('Photos');
      expect(cameras, findsNWidgets(3));
      expect(photos, findsNWidgets(3));
      for (var i = 0; i < 3; i++) {
        await tester.tap(cameras.at(i));
        await tester.tap(photos.at(i));
      }
      expect(started, [
        (TraceType.animal, ImageSource.camera),
        (TraceType.animal, ImageSource.gallery),
        (TraceType.footprint, ImageSource.camera),
        (TraceType.footprint, ImageSource.gallery),
        (TraceType.feces, ImageSource.camera),
        (TraceType.feces, ImageSource.gallery),
      ]);
      expect(
        started.map((e) => e.$1).toSet(),
        TraceType.values.toSet(),
        reason: 'every animal classifier must stay reachable',
      );
    });

    testWidgets('saved identifications opens plants and animals', (
      tester,
    ) async {
      var plants = 0, animals = 0;
      await _open(
        tester,
        (_) => SavedIdentificationsSheet(
          onPlants: () => plants++,
          onAnimals: () => animals++,
        ),
      );
      expect(find.text('Saved Identifications'), findsOneWidget);
      await tester.tap(find.text('Saved Plants'));
      await tester.tap(find.text('Saved Animals'));
      expect(plants, 1);
      expect(animals, 1);
    });
  });

  group('Hike menu', () {
    testWidgets('offers start new hike and saved hikes', (tester) async {
      var start = 0, saved = 0;
      await _open(
        tester,
        (_) => HikeMenuSheet(
          isPro: true,
          onStart: () => start++,
          onSaved: () => saved++,
          onUpgrade: () => fail('Pro user must not see the paywall'),
        ),
      );
      expect(find.text('Hike'), findsOneWidget);
      await tester.tap(find.text('Start New Hike'));
      await tester.tap(find.text('Saved Hikes'));
      expect(start, 1);
      expect(saved, 1);
      expect(find.byKey(const ValueKey('pro-lock')), findsNothing);
    });

    testWidgets('free user reaches saved hikes, start is paywalled', (
      tester,
    ) async {
      var start = 0, saved = 0, upgrades = 0;
      await _open(
        tester,
        (_) => HikeMenuSheet(
          isPro: false,
          onStart: () => start++,
          onSaved: () => saved++,
          onUpgrade: () => upgrades++,
        ),
      );
      expect(find.byKey(const ValueKey('pro-lock')), findsOneWidget);

      await tester.tap(find.text('Saved Hikes'));
      expect(saved, 1, reason: 'saved hikes are free');
      expect(upgrades, 0);

      await tester.tap(find.text('Start New Hike'));
      expect(start, 0, reason: 'starting a hike is Pro-only');
      expect(upgrades, 1);
    });

    testWidgets('trips row shows only when wired and is free', (tester) async {
      var trips = 0;
      await _open(
        tester,
        (_) => HikeMenuSheet(
          isPro: false,
          onStart: () {},
          onSaved: () {},
          onUpgrade: () => fail('trips must not hit the paywall'),
          onTrips: () => trips++,
        ),
      );
      await tester.tap(find.text('Trips'));
      expect(trips, 1);
    });

    testWidgets('no trips row without a callback', (tester) async {
      await _open(
        tester,
        (_) => HikeMenuSheet(
          isPro: true,
          onStart: () {},
          onSaved: () {},
          onUpgrade: () {},
        ),
      );
      expect(find.text('Trips'), findsNothing);
    });

    testWidgets('trails row toggles for Pro and shows ON badge', (
      tester,
    ) async {
      var trails = 0, upgrades = 0;
      await _open(
        tester,
        (_) => HikeMenuSheet(
          isPro: true,
          onStart: () {},
          onSaved: () {},
          onUpgrade: () => upgrades++,
          onTrails: () => trails++,
          trailsEnabled: true,
        ),
      );
      expect(find.text('Trails'), findsOneWidget);
      expect(find.byKey(const ValueKey('sheet-option-on')), findsOneWidget);
      await tester.tap(find.text('Trails'));
      expect(trails, 1);
      expect(upgrades, 0);
    });

    testWidgets('search trails row opens search for Pro, paywall for free', (
      tester,
    ) async {
      var searches = 0, upgrades = 0;
      await _open(
        tester,
        (_) => HikeMenuSheet(
          isPro: true,
          onStart: () {},
          onSaved: () {},
          onUpgrade: () => upgrades++,
          onSearchTrails: () => searches++,
        ),
      );
      final row = find.byKey(const Key('hike-option-search-trails'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      expect(searches, 1);
      expect(upgrades, 0);
      Navigator.of(tester.element(row)).pop();
      await tester.pumpAndSettle();

      await _open(
        tester,
        (_) => HikeMenuSheet(
          isPro: false,
          onStart: () {},
          onSaved: () {},
          onUpgrade: () => upgrades++,
          onSearchTrails: () => searches++,
        ),
      );
      final lockedRow = find.byKey(const Key('hike-option-search-trails'));
      await tester.ensureVisible(lockedRow);
      await tester.pumpAndSettle();
      await tester.tap(lockedRow);
      expect(searches, 1);
      expect(upgrades, 1);
    });

    testWidgets('trails row is paywalled for free users', (tester) async {
      var trails = 0, upgrades = 0;
      await _open(
        tester,
        (_) => HikeMenuSheet(
          isPro: false,
          onStart: () {},
          onSaved: () {},
          onUpgrade: () => upgrades++,
          onTrails: () => trails++,
        ),
      );
      await tester.tap(find.text('Trails'));
      expect(trails, 0);
      expect(upgrades, 1);
    });
  });

  group('Layers menu', () {
    testWidgets('shows all four layers with active ON indicators for Pro', (
      tester,
    ) async {
      final tapped = <String>[];
      await _open(
        tester,
        (_) => LayersMenuSheet(
          isPro: true,
          showHuntingLayers: true,
          landOverlayEnabled: true,
          setbackOverlayEnabled: false,
          parcelOverlayEnabled: true,
          huntingUnitOverlayEnabled: false,
          trailsEnabled: false,
          campsitesEnabled: false,
          onLandOverlay: () => tapped.add('land'),
          onSetbacks: () => tapped.add('setbacks'),
          onPropertyLines: () => tapped.add('property'),
          onHuntingUnits: () => tapped.add('hunting'),
          onTrails: () => tapped.add('trails'),
          onCampsites: () => tapped.add('campsites'),
          onContours: () => tapped.add('contours'),
          onRelief: () => tapped.add('relief'),
          onSlope: () => tapped.add('slope'),
          onNaipImagery: () => tapped.add('naip'),
          onRadar: () => tapped.add('radar'),
          onUpgrade: () => fail('Pro user must not see paywall'),
        ),
      );
      expect(find.text('Layers'), findsOneWidget);
      expect(find.byKey(const ValueKey('sheet-option-on')), findsNWidgets(2));
      for (final label in [
        'Land Overlay',
        'Setbacks',
        'Property Lines',
        'Hunting Units',
        'Trails',
        'Campsites',
        'Contour Lines',
        'Shaded Relief',
        'Slope Angle (Lidar)',
        'High-Res Aerial (US)',
        'Rain Radar',
      ]) {
        expect(find.text(label), findsOneWidget);
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
      }
      expect(tapped, [
        'land',
        'setbacks',
        'property',
        'hunting',
        'trails',
        'campsites',
        'contours',
        'relief',
        'slope',
        'naip',
        'radar',
      ]);
    });

    testWidgets(
      'free user taps route to upgrade and non-hunting hides hunting layers',
      (tester) async {
        var upgrades = 0;
        var contourTaps = 0;
        await _open(
          tester,
          (_) => LayersMenuSheet(
            isPro: false,
            showHuntingLayers: false,
            landOverlayEnabled: false,
            setbackOverlayEnabled: false,
            parcelOverlayEnabled: false,
            huntingUnitOverlayEnabled: false,
            trailsEnabled: false,
            campsitesEnabled: false,
            onLandOverlay: () => fail('locked'),
            onSetbacks: () => fail('locked'),
            onPropertyLines: () => fail('locked'),
            onHuntingUnits: () => fail('locked'),
            onTrails: () => fail('locked'),
            onCampsites: () => fail('locked'),
            onContours: () => contourTaps++,
            onRelief: () => contourTaps++,
            onSlope: () => fail('locked'),
            onNaipImagery: () => fail('locked'),
            onRadar: () => fail('locked'),
            onUpgrade: () => upgrades++,
          ),
        );
        expect(find.text('Land Overlay'), findsOneWidget);
        expect(find.text('Property Lines'), findsOneWidget);
        expect(find.text('Setbacks'), findsNothing);
        expect(find.text('Hunting Units'), findsNothing);
        for (final label in [
          'Land Overlay',
          'Property Lines',
          'Trails',
          'Campsites',
          'Slope Angle (Lidar)',
          'High-Res Aerial (US)',
          'Rain Radar',
        ]) {
          await tester.ensureVisible(find.text(label));
          await tester.pumpAndSettle();
          await tester.tap(find.text(label));
        }
        expect(upgrades, 7);
        // Contour lines and Shaded Relief are free.
        for (final label in ['Contour Lines', 'Shaded Relief']) {
          await tester.ensureVisible(find.text(label));
          await tester.pumpAndSettle();
          await tester.tap(find.text(label));
        }
        expect(contourTaps, 2);
        expect(upgrades, 7);
      },
    );
  });

  group('Compass menu', () {
    testWidgets('Pro user opens Map Heading Mode and AR Compass', (
      tester,
    ) async {
      var headingTaps = 0, arTaps = 0;
      await _open(
        tester,
        (_) => CompassMenuSheet(
          isPro: true,
          compassEnabled: false,
          onMapHeading: () => headingTaps++,
          onArCompass: () => arTaps++,
          onUpgrade: () => fail('Pro user must not see the paywall'),
        ),
      );
      expect(find.text('Compass'), findsOneWidget);
      expect(find.text('Map Heading Mode'), findsOneWidget);
      expect(find.text('AR Compass'), findsOneWidget);
      expect(find.byKey(const ValueKey('pro-lock')), findsNothing);

      await tester.tap(find.text('Map Heading Mode'));
      await tester.tap(find.text('AR Compass'));
      expect(headingTaps, 1);
      expect(arTaps, 1);
    });

    testWidgets('free user keeps Map Heading Mode, AR Compass is paywalled', (
      tester,
    ) async {
      var headingTaps = 0, arTaps = 0, upgrades = 0;
      await _open(
        tester,
        (_) => CompassMenuSheet(
          isPro: false,
          compassEnabled: true,
          onMapHeading: () => headingTaps++,
          onArCompass: () => arTaps++,
          onUpgrade: () => upgrades++,
        ),
      );
      // Map heading is on, and its toggle stays free.
      expect(find.text('Disable Map Compass'), findsOneWidget);
      // Only AR Compass carries the Pro lock.
      expect(find.byKey(const ValueKey('pro-lock')), findsOneWidget);
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('AR Compass'),
            matching: find.byType(ListTile),
          ),
          matching: find.byKey(const ValueKey('pro-lock')),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Disable Map Compass'));
      expect(headingTaps, 1, reason: 'Map Heading Mode is free');
      expect(upgrades, 0);

      await tester.tap(find.text('AR Compass'));
      expect(arTaps, 0, reason: 'AR Compass is Pro-only');
      expect(upgrades, 1);
    });
  });
}
