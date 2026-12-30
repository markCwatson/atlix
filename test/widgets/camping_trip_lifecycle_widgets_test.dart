import 'dart:convert';
import 'dart:io';

import 'package:atlix/models/camping_trip.dart';
import 'package:atlix/models/hike_track.dart';
import 'package:atlix/screens/camping/camping_trip_detail_screen.dart';
import 'package:atlix/screens/camping/camping_trips_screen.dart';
import 'package:atlix/services/camping/camping_offline_maps.dart';
import 'package:atlix/services/camping/camping_storage_service.dart';
import 'package:atlix/services/camping/camping_trip_lifecycle.dart';
import 'package:atlix/services/saved_photo_store.dart';
import 'package:atlix/services/units.dart';
import 'package:atlix/services/waypoint_directions_service.dart';
import 'package:atlix/widgets/camping/camping_trip_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../camping_links_fixtures.dart';
import '../camping_plan_fixtures.dart';

class _Photos extends SavedPhotoStore {
  final deleted = <String>[];
  @override
  Future<String> importPhoto(String sourcePath, String id) async => '$id.jpg';
  @override
  Future<File?> find(String stored) async => null;
  @override
  Future<void> delete(String stored) async => deleted.add(stored);
}

class _Store extends CampingStorageService {
  final Map<String, String> data = {};
  final _Photos photos;
  _Store(this.photos) : super(boxPrefix: 'widget_life_', tripPhotos: photos);

  CampingTrip trip([String id = 'plan-1']) =>
      CampingTrip.fromJson(jsonDecode(data[id]!) as Map<String, dynamic>);

  @override
  Future<List<CampingTrip>> loadTrips() async => [
    for (final k in data.keys) trip(k),
  ];

  @override
  Future<void> saveTrip(CampingTrip trip) async {
    data[trip.id] = jsonEncode(trip.toJson());
    tripsRevision.value++;
  }

  @override
  Future<void> deleteTrip(String tripId) async {
    data.remove(tripId);
    tripsRevision.value++;
  }

  @override
  Future<void> deleteUnusedTripPhotos(Iterable<String> names) async {
    for (final n in names) {
      await photos.delete(n);
    }
  }

  @override
  Future<CampingTrip?> updateTripForecast(
    String tripId,
    CampingTripForecast? Function(CampingTrip latest) forecast,
  ) async {
    final current = await loadTrip(tripId);
    if (current == null) return null;
    final next = forecast(current);
    final updated = next == null
        ? current.copyWith(clearTripForecast: true, updatedAt: current.updatedAt)
        : current.copyWith(tripForecast: next, updatedAt: current.updatedAt);
    await saveTrip(updated);
    return updated;
  }
}

CampingTrip named(String id, String name) => CampingTrip(
  id: id,
  name: name,
  startDate: DateTime(2026, 12, 28),
  nights: [campingNight('x', 1)],
  createdAt: DateTime(2026, 12, 1),
  updatedAt: DateTime(2026, 12, 1),
);

void main() {
  late _Store store;
  late DateTime now;
  late int weatherCalls;
  late List<CampingOfflineRegion> regions;
  late List<String> downloads;

  setUp(() {
    store = _Store(_Photos());
    now = DateTime(2026, 12, 28, 16);
    weatherCalls = 0;
    regions = [];
    downloads = [];
  });

  void size(WidgetTester t, [Size s = const Size(430, 2400)]) {
    t.view.physicalSize = s;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  Future<void> open(
    WidgetTester t,
    CampingTrip trip, {
    List<HikeTrack> hikes = const [],
    Size s = const Size(430, 2400),
  }) async {
    await store.saveTrip(trip);
    size(t, s);
    await t.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        theme: ThemeData.dark(),
        home: CampingTripDetailScreen(
          trip: trip,
          availableSites: const [],
          units: Units.metric,
          storage: store,
          clock: () => now,
          linkSources: linkSources(hikes: hikes),
          offlineMaps: CampingOfflineMaps(() async => regions),
          openOfflineMaps: (b, name) async {
            downloads.add(name);
            regions = [
              CampingOfflineRegion(
                CampingOfflineMaps.regionIdFor(name),
                bounds: b,
              ),
            ];
          },
          pickPhoto: (_) async => '/tmp/pick.jpg',
          fetchWeather: (_, _) async {
            weatherCalls++;
            return campingForecast(DateTime(2026, 12, 28));
          },
          fetchLeg:
              ({
                required double fromLat,
                required double fromLon,
                required double toLat,
                required double toLon,
                required String targetName,
              }) async => WaypointDirectionsRoute.straightLine(
                targetName: targetName,
                targetLat: toLat,
                targetLon: toLon,
                originLat: fromLat,
                originLon: fromLon,
                mode: WaypointTravelMode.driving,
                reason: 'test',
              ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String key) async {
    await t.tap(find.byKey(Key(key)));
    await t.pumpAndSettle();
  }

  String text(WidgetTester t, String key) =>
      t.widget<Text>(find.byKey(Key(key))).data!;

  CampingTrip family() => campingPlan(
    start: DateTime(2026, 12, 28),
    nights: 2,
  ).copyWith(partyAdults: 2, partyKids: 1, partyDogs: 1);

  testWidgets('supplies and photos sit below the nights', (t) async {
    await open(t, family());
    expect(text(t, 'camping-water'), 'Water: 27 L');
    expect(text(t, 'camping-food'), 'Food: 5.4–7.2 kg');
    expect(find.byKey(const Key('camping-dog-food')), findsOneWidget);
    expect(find.textContaining('Rough estimate'), findsOneWidget);
    final y = t.getTopLeft(find.byKey(const Key('camping-supplies'))).dy;
    expect(
      y,
      greaterThan(t.getTopLeft(find.byKey(const Key('trip-night-date-2'))).dy),
    );
    await tap(t, 'camping-add-photo');
    await tap(t, 'camping-photo-camera');
    expect(store.trip().photoPaths, hasLength(1));
    expect(find.text('Photos (1)'), findsOneWidget);
    await tap(t, 'camping-open-gallery');
    expect(find.byKey(const Key('camping-photo-grid')), findsOneWidget);
    await tap(t, 'camping-gallery-add');
    await tap(t, 'camping-photo-library');
    expect(store.trip().photoPaths, hasLength(2));
    await t.tap(find.byTooltip('Remove photo').first);
    await t.pumpAndSettle();
    await tap(t, 'camping-photo-remove-confirm');
    expect(store.trip().photoPaths, hasLength(1));
    expect(store.photos.deleted, hasLength(1));
  });

  testWidgets('start checklist reviews packing, weather and supplies', (
    t,
  ) async {
    await open(t, family());
    final initial = weatherCalls;
    await tap(t, 'camping-start-trip');
    expect(find.text('Before you go'), findsOneWidget);
    expect(text(t, 'camping-start-left'), '12 items still to pack');
    expect(find.text('Start anyway'), findsOneWidget);
    expect(text(t, 'camping-start-supplies'), contains('27 L water'));
    expect(text(t, 'camping-start-supplies'), contains('5.4–7.2 kg'));
    expect(weatherCalls, initial + 2);
    expect(text(t, 'camping-start-weather'), contains('2 of 2 nights'));

    await tap(t, 'camping-start-back');
    expect(store.trip().isPlanned, isTrue);

    await tap(t, 'camping-start-trip');
    await tap(t, 'camping-mark-all-packed');
    expect(store.trip().packedCount, 12);
    expect(text(t, 'camping-start-left'), 'Everything is packed.');
    await tap(t, 'camping-start-confirm');
    expect(store.trip().isActive, isTrue);
    expect(store.trip().startedAt!.isAtSameMomentAs(now), isTrue);
    expect(store.trip().weatherByNight, hasLength(2));
    expect(find.byKey(const Key('camping-offline-prompt')), findsOneWidget);
    await tap(t, 'camping-offline-download');
    expect(downloads, ['Lake Loop']);
    expect(store.trip().offlineRegionId, 'lake-loop');
    expect(find.byKey(const Key('camping-active-card')), findsOneWidget);
    expect(find.byKey(const Key('camping-start-trip')), findsNothing);
  });

  testWidgets('an early start asks first and a covered area is not offered', (
    t,
  ) async {
    regions = [const CampingOfflineRegion('lake-loop')];
    await open(t, campingPlan(start: DateTime(2026, 12, 30), nights: 1));
    await tap(t, 'camping-start-trip');
    expect(find.text('Start early?'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(find.text('Before you go'), findsNothing);
    await tap(t, 'camping-start-trip');
    await tap(t, 'camping-start-early-confirm');
    await tap(t, 'camping-start-confirm');
    expect(store.trip().isActive, isTrue);
    expect(find.byKey(const Key('camping-offline-prompt')), findsNothing);
  });

  testWidgets('an undated trip gets weather when started', (t) async {
    await open(t, campingPlan(nights: 1));
    await tap(t, 'camping-start-trip');
    await tap(t, 'camping-start-confirm');
    await tap(t, 'camping-offline-skip');
    expect(store.trip().startDate, DateTime(2026, 12, 28));
    expect(store.trip().weatherByNight, hasLength(1));
  });

  testWidgets('a second trip cannot start while one is active', (t) async {
    await store.saveTrip(startCampingTrip(named('other', 'Coast'), [], now));
    await open(t, family());
    await tap(t, 'camping-start-trip');
    expect(find.text('Another trip is underway'), findsOneWidget);
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    expect(store.trip().isPlanned, isTrue);
  });

  testWidgets('active card ticks and End Trip shows the summary', (t) async {
    final start = DateTime(2026, 12, 28, 10);
    await open(
      t,
      startCampingTrip(
        family().copyWith(photoPaths: ['p1.jpg', 'p2.jpg']),
        [],
        start,
      ),
      hikes: [
        hikeAt('in', DateTime(2026, 12, 28, 12)),
        hikeAt('old', DateTime(2026, 11, 1)),
      ],
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('camping-active-card')),
        matching: find.text('Day 1 · 0 nights · 6 h'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Tonight: Camp 1'), findsOneWidget);
    now = DateTime(2026, 12, 29, 16);
    await t.pump(const Duration(seconds: 21));
    expect(text(t, 'camping-active-label'), 'Day 2 · 1 night · 30 h');

    await tap(t, 'camping-end-trip');
    expect(find.text('End this trip?'), findsOneWidget);
    await tap(t, 'camping-end-confirm');
    expect(store.trip().isCompleted, isTrue);
    expect(find.byKey(const Key('camping-active-card')), findsNothing);
    final dialog = find.byKey(const Key('camping-summary-dialog'));
    String stat(String k) => t
        .widget<Text>(
          find.descendant(
            of: dialog,
            matching: find.byKey(Key('camping-summary-$k')),
          ),
        )
        .data!;
    expect(stat('duration'), '1 day 6 h');
    expect(stat('nights'), '1');
    expect(stat('distance'), Units.metric.distance(3000, precise: true));
    expect(stat('elevation'), Units.metric.elevation(100));
    expect(stat('photos'), '2');
    await tap(t, 'camping-summary-done');
    expect(find.byKey(const Key('camping-summary-card')), findsOneWidget);
    expect(find.byKey(const Key('camping-add-photo')), findsNothing);
  });

  testWidgets('reopening a completed trip loads its summary', (t) async {
    final done = endCampingTrip(
      startCampingTrip(family(), [], DateTime(2026, 12, 26, 9)),
      DateTime(2026, 12, 28, 9),
    );
    await open(t, done);
    expect(text(t, 'camping-summary-nights'), '2');
    expect(text(t, 'camping-summary-duration'), '2 days');
    expect(find.byKey(const Key('camping-summary-elevation')), findsNothing);
    expect(weatherCalls, 0);
    expect(find.text('Loading weather…'), findsNothing);
  });

  testWidgets('active and completed layouts fit a small phone', (t) async {
    final active = startCampingTrip(
      family().copyWith(photoPaths: ['a', 'b', 'c', 'd', 'e']),
      [],
      now,
    );
    const small = Size(320, 3000);
    await open(t, active, s: small);
    expect(t.takeException(), isNull);
    await open(t, endCampingTrip(active, now), s: small);
    expect(t.takeException(), isNull);
    await open(t, family(), s: const Size(320, 640));
    await tap(t, 'camping-start-trip');
    expect(t.takeException(), isNull);
  });

  testWidgets('trips list marks the active trip and groups completed', (
    t,
  ) async {
    final real = DateTime.now();
    await store.saveTrip(named('p', 'Planned One'));
    await store.saveTrip(
      startCampingTrip(
        named('a', 'Active One'),
        [],
        real.subtract(const Duration(hours: 3)),
      ),
    );
    final began = real.subtract(const Duration(days: 10));
    await store.saveTrip(
      endCampingTrip(
        startCampingTrip(
          named('c', 'Done One').copyWith(photoPaths: ['a', 'b']),
          [],
          began,
        ),
        began.add(const Duration(days: 2, hours: 3)),
      ),
    );
    size(t);
    await t.pumpWidget(
      MaterialApp(
        home: CampingTripsScreen(availableSites: const [], storage: store),
      ),
    );
    await t.pumpAndSettle();
    double y(String k) => t.getTopLeft(find.byKey(Key(k))).dy;
    expect(find.text('Completed'), findsOneWidget);
    expect(find.textContaining('Active · Day'), findsOneWidget);
    expect(find.textContaining('2 days 3 h'), findsOneWidget);
    expect(find.textContaining('2 photos'), findsOneWidget);
    expect(y('camping-trip-a'), lessThan(y('camping-trip-p')));
    expect(y('camping-trip-p'), lessThan(y('camping-completed-header')));
    expect(y('camping-completed-header'), lessThan(y('camping-trip-c')));
  });

  testWidgets('map chip follows the active trip', (t) async {
    final opened = <String>[];
    size(t, const Size(390, 800));
    await t.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            ActiveCampingTripLayer(
              storage: store,
              bottom: 100,
              clock: () => now,
              onOpen: (trip) => opened.add(trip.id),
            ),
          ],
        ),
      ),
    );
    await t.pumpAndSettle();
    final chip = find.byKey(const ValueKey('active-camping-chip'));
    expect(chip, findsNothing);
    final active = startCampingTrip(family(), [], now);
    await store.saveTrip(active);
    await t.pumpAndSettle();
    expect(find.text('Day 1 · 0 nights · 0 s'), findsOneWidget);
    await t.tap(chip);
    expect(opened, ['plan-1']);
    await store.saveTrip(endCampingTrip(active, now));
    await t.pumpAndSettle();
    expect(chip, findsNothing);
  });
}
