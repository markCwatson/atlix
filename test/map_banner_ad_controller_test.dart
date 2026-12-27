import 'dart:async';

import 'package:atlix/services/map_banner_ad_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

void main() {
  group('useFixedLandscapeBanner', () {
    test('landscape uses the fixed 320x50 banner', () {
      expect(useFixedLandscapeBanner(Orientation.landscape), isTrue);
      expect(AdSize.banner.width, 320);
      expect(AdSize.banner.height, 50);
    });

    test('portrait keeps the adaptive banner', () {
      expect(useFixedLandscapeBanner(Orientation.portrait), isFalse);
    });
  });

  group('MapBannerAdController', () {
    late List<BannerAd> loaded;
    late List<BannerAd> disposed;
    late List<int> adaptiveWidths;
    late int adaptiveHeight;
    Completer<void>? adaptiveGate;
    late int changes;

    setUp(() {
      loaded = [];
      disposed = [];
      adaptiveWidths = [];
      adaptiveHeight = 110;
      adaptiveGate = null;
      changes = 0;
    });

    MapBannerAdController make({bool enable = true}) {
      final c = MapBannerAdController(
        adUnitId: () => 'test-unit',
        onChanged: () => changes++,
        adaptiveSizeLookup: (width) async {
          adaptiveWidths.add(width);
          final gate = adaptiveGate;
          if (gate != null) await gate.future;
          return AnchoredAdaptiveBannerAdSize(
            Orientation.portrait,
            width: width,
            height: adaptiveHeight,
          );
        },
        loadAd: (ad) async => loaded.add(ad),
        disposeAd: (ad) async => disposed.add(ad),
      );
      if (enable) c.enable();
      addTearDown(c.dispose);
      return c;
    }

    testWidgets('portrait loads the adaptive banner for the screen width', (
      tester,
    ) async {
      final c = make();
      await c.sync(orientation: Orientation.portrait, portraitWidth: 390);
      await tester.pump();

      expect(adaptiveWidths, [390]);
      expect(loaded, hasLength(1));
      expect(loaded.single.size.height, 110);
      expect(loaded.single.size.width, 390);
      expect(loaded.single.adUnitId, 'test-unit');
      expect(c.ad, same(loaded.single));
      // Not shown until it has loaded, as before this change.
      expect(c.visibleAd, isNull);
      expect(changes, 0);
      loaded.single.listener.onAdLoaded!(loaded.single);
      expect(c.visibleAd, same(loaded.single));
      expect(changes, greaterThan(0));
      c.dispose();
    });

    testWidgets('landscape loads the fixed 320x50 banner', (tester) async {
      final c = make();
      await c.sync(orientation: Orientation.landscape, portraitWidth: 844);
      await tester.pump();

      expect(adaptiveWidths, isEmpty);
      expect(loaded, hasLength(1));
      expect(loaded.single.size.width, 320);
      expect(loaded.single.size.height, 50);
      expect(c.ad!.size, AdSize.banner);
      c.dispose();
    });

    testWidgets('disabled controller never loads', (tester) async {
      final c = make(enable: false);
      await c.sync(orientation: Orientation.landscape, portraitWidth: 844);
      await c.sync(orientation: Orientation.portrait, portraitWidth: 390);
      await tester.pump();
      expect(loaded, isEmpty);
      c.dispose();
    });

    testWidgets('portrait with zero width waits for a real width', (
      tester,
    ) async {
      final c = make();
      await c.sync(orientation: Orientation.portrait, portraitWidth: 0);
      expect(loaded, isEmpty);
      await c.sync(orientation: Orientation.portrait, portraitWidth: 390);
      expect(loaded, hasLength(1));
      c.dispose();
    });

    testWidgets('repeat syncs for the same orientation do not reload', (
      tester,
    ) async {
      final c = make();
      await c.sync(orientation: Orientation.portrait, portraitWidth: 390);
      await c.sync(orientation: Orientation.portrait, portraitWidth: 390);
      await c.sync(orientation: Orientation.portrait, portraitWidth: 390);
      await tester.pump();
      expect(loaded, hasLength(1));
      expect(disposed, isEmpty);
      c.dispose();
    });

    testWidgets(
      'rotating to landscape disposes the portrait ad and loads 320x50, '
      'rotating back restores the adaptive banner',
      (tester) async {
        final c = make();
        await c.sync(orientation: Orientation.portrait, portraitWidth: 390);
        await tester.pump();
        final portraitAd = loaded.single;

        await c.sync(orientation: Orientation.landscape, portraitWidth: 844);
        // The landscape ad replaced the portrait ad straight away; the
        // portrait ad is disposed only after the frame that unmounts its
        // AdWidget.
        expect(c.ad, same(loaded[1]));
        expect(disposed, isEmpty);
        await tester.pump();

        expect(loaded, hasLength(2));
        expect(disposed, [same(portraitAd)]);
        expect(loaded[1].size.width, 320);
        expect(loaded[1].size.height, 50);
        final landscapeAd = loaded[1];
        expect(c.ad, same(landscapeAd));

        // Same orientation again: nothing new.
        await c.sync(orientation: Orientation.landscape, portraitWidth: 844);
        await tester.pump();
        expect(loaded, hasLength(2));

        adaptiveHeight = 62;
        await c.sync(orientation: Orientation.portrait, portraitWidth: 390);
        await tester.pump();
        expect(loaded, hasLength(3));
        expect(
          disposed,
          unorderedEquals([same(portraitAd), same(landscapeAd)]),
        );
        expect(adaptiveWidths, [390, 390]);
        expect(loaded[2].size.height, 62);
        expect(c.ad, same(loaded[2]));

        c.dispose();
        expect(disposed, hasLength(3));
        expect(disposed.last, same(loaded[2]));
      },
    );

    testWidgets(
      'a portrait lookup still in flight when the phone rotates is dropped',
      (tester) async {
        final c = make();
        adaptiveGate = Completer<void>();
        final portraitLoad = c.sync(
          orientation: Orientation.portrait,
          portraitWidth: 390,
        );
        await c.sync(orientation: Orientation.landscape, portraitWidth: 844);
        await tester.pump();
        expect(loaded, hasLength(1));
        expect(loaded.single.size.height, 50);

        adaptiveGate!.complete();
        await portraitLoad;
        await tester.pump();
        // The stale portrait result did not create a second ad.
        expect(loaded, hasLength(1));
        expect(c.ad, same(loaded.single));
        expect(c.requestedFor, Orientation.landscape);
        c.dispose();
        expect(disposed, [same(loaded.single)]);
      },
    );

    testWidgets(
      'rotating away and back while a lookup is in flight loads once',
      (tester) async {
        final c = make();
        final firstGate = Completer<void>();
        adaptiveGate = firstGate;
        final first = c.sync(
          orientation: Orientation.portrait,
          portraitWidth: 390,
        );
        await c.sync(orientation: Orientation.landscape, portraitWidth: 844);
        adaptiveGate = null;
        final second = c.sync(
          orientation: Orientation.portrait,
          portraitWidth: 390,
        );
        firstGate.complete();
        await Future.wait([first, second]);
        await tester.pump();

        // Landscape ad, then one portrait ad. The first portrait lookup was
        // dropped.
        expect(loaded.map((a) => a.size.height), [50, 110]);
        expect(c.ad, same(loaded.last));
        expect(disposed, [same(loaded.first)]);
        c.dispose();
      },
    );

    testWidgets('buying Pro while the size lookup is in flight drops the ad', (
      tester,
    ) async {
      final c = make();
      adaptiveGate = Completer<void>();
      final load = c.sync(
        orientation: Orientation.portrait,
        portraitWidth: 390,
      );
      c.disableAndDisposeAd();
      adaptiveGate!.complete();
      await load;
      await tester.pump();
      expect(loaded, isEmpty);
      expect(c.ad, isNull);
      c.dispose();
    });

    testWidgets('buying Pro disposes the showing ad and stops reloads', (
      tester,
    ) async {
      final c = make();
      await c.sync(orientation: Orientation.landscape, portraitWidth: 844);
      await tester.pump();
      final ad = loaded.single;
      c.disableAndDisposeAd();
      expect(c.ad, isNull);
      await tester.pump();
      expect(disposed, [same(ad)]);
      await c.sync(orientation: Orientation.portrait, portraitWidth: 390);
      await tester.pump();
      expect(loaded, hasLength(1));
      c.dispose();
      expect(disposed, [same(ad)]);
    });

    testWidgets('disposing the controller disposes an ad awaiting removal', (
      tester,
    ) async {
      final c = make();
      await c.sync(orientation: Orientation.portrait, portraitWidth: 390);
      await tester.pump();
      final portraitAd = loaded.single;
      await c.sync(orientation: Orientation.landscape, portraitWidth: 844);
      final landscapeAd = loaded[1];
      // Dispose before the post-frame callback runs.
      c.dispose();
      expect(disposed, [same(landscapeAd), same(portraitAd)]);
      await tester.pump();
      // The post-frame callback does not dispose the portrait ad twice.
      expect(disposed, hasLength(2));
      // Nothing happens after dispose.
      await c.sync(orientation: Orientation.portrait, portraitWidth: 390);
      expect(loaded, hasLength(2));
    });

    testWidgets('rotating hides the old banner until the new one loads', (
      tester,
    ) async {
      final c = make();
      await c.sync(orientation: Orientation.portrait, portraitWidth: 390);
      await tester.pump();
      final portraitAd = loaded.single;
      portraitAd.listener.onAdLoaded!(portraitAd);
      expect(c.visibleAd, same(portraitAd));

      await c.sync(orientation: Orientation.landscape, portraitWidth: 844);
      await tester.pump();
      final landscapeAd = loaded[1];
      expect(c.visibleAd, isNull);
      // A late load callback from the retired portrait ad shows nothing.
      portraitAd.listener.onAdLoaded!(portraitAd);
      expect(c.visibleAd, isNull);
      landscapeAd.listener.onAdLoaded!(landscapeAd);
      expect(c.visibleAd, same(landscapeAd));
      expect(c.visibleAd!.size, AdSize.banner);
      c.dispose();
    });

    testWidgets(
      'a retired ad that fails late is disposed once, after the frame',
      (tester) async {
        final c = make();
        await c.sync(orientation: Orientation.portrait, portraitWidth: 390);
        await tester.pump();
        final portraitAd = loaded.single;
        await c.sync(orientation: Orientation.landscape, portraitWidth: 844);
        final landscapeAd = loaded[1];
        portraitAd.listener.onAdFailedToLoad!(
          portraitAd,
          LoadAdError(0, 'test', 'late failure', null),
        );
        expect(c.ad, same(landscapeAd));
        await tester.pump();
        expect(disposed.where((a) => identical(a, portraitAd)), hasLength(1));
        c.dispose();
        portraitAd.listener.onAdFailedToLoad!(
          portraitAd,
          LoadAdError(0, 'test', 'later failure', null),
        );
        expect(disposed.where((a) => identical(a, portraitAd)), hasLength(1));
        expect(disposed.where((a) => identical(a, landscapeAd)), hasLength(1));
      },
    );

    testWidgets('no ad when the platform has no banner ad units', (
      tester,
    ) async {
      final c = MapBannerAdController(
        adUnitId: () => throw UnsupportedError('Unsupported platform'),
        onChanged: () => changes++,
        adaptiveSizeLookup: (width) async => AnchoredAdaptiveBannerAdSize(
          Orientation.portrait,
          width: width,
          height: 60,
        ),
        loadAd: (ad) async => loaded.add(ad),
        disposeAd: (ad) async => disposed.add(ad),
      )..enable();
      await c.sync(orientation: Orientation.portrait, portraitWidth: 390);
      await c.sync(orientation: Orientation.landscape, portraitWidth: 844);
      await tester.pump();
      expect(loaded, isEmpty);
      expect(c.ad, isNull);
      expect(c.visibleAd, isNull);
      c.dispose();
    });

    testWidgets('a failed load clears only its own ad', (tester) async {
      final c = make();
      await c.sync(orientation: Orientation.portrait, portraitWidth: 390);
      await tester.pump();
      final portraitAd = loaded.single;
      await c.sync(orientation: Orientation.landscape, portraitWidth: 844);
      await tester.pump();
      final landscapeAd = loaded[1];

      // The old portrait ad reports a failure late: the landscape ad stays.
      portraitAd.listener.onAdFailedToLoad!(
        portraitAd,
        LoadAdError(0, 'test', 'late failure', null),
      );
      expect(c.ad, same(landscapeAd));

      landscapeAd.listener.onAdFailedToLoad!(
        landscapeAd,
        LoadAdError(0, 'test', 'failure', null),
      );
      expect(c.ad, isNull);
      expect(disposed, contains(same(landscapeAd)));
      c.dispose();
    });
  });
}
