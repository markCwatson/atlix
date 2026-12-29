import 'dart:convert';

import 'package:atlix/models/camping_trip.dart';
import 'package:atlix/models/trip.dart';
import 'package:atlix/screens/camping/camping_trip_detail_screen.dart';
import 'package:atlix/screens/field_manual_detail_screen.dart';
import 'package:atlix/services/camping/camping_offline_maps.dart';
import 'package:atlix/services/camping/camping_storage_service.dart';
import 'package:atlix/services/units.dart';
import 'package:atlix/services/waypoint_directions_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../camping_links_fixtures.dart';
import '../camping_plan_fixtures.dart';

class _Store extends CampingStorageService {
  String? data;
  _Store() : super(boxPrefix: 'widget_extras_');

  CampingTrip get trip =>
      CampingTrip.fromJson(jsonDecode(data!) as Map<String, dynamic>);

  @override
  Future<List<CampingTrip>> loadTrips() async => [if (data != null) trip];

  @override
  Future<void> saveTrip(CampingTrip trip) async {
    data = jsonEncode(trip.toJson());
    tripsRevision.value++;
  }
}

void main() {
  late _Store store;
  late List<String> shared;
  final start = DateTime(2026, 12, 28);

  Finder key(String k) => find.byKey(Key(k));
  Future<void> tap(WidgetTester t, String k) async {
    await t.tap(key(k));
    await t.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester,
    CampingTrip trip, {
    Size size = const Size(430, 2400),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    store = _Store();
    shared = [];
    await store.saveTrip(trip);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: CampingTripDetailScreen(
          trip: trip,
          availableSites: const [],
          units: Units.imperial,
          storage: store,
          clock: () => DateTime(2026, 12, 28, 16),
          linkSources: linkSources(pois: [linkPoi('w1', 'water', 'Spring')]),
          offlineMaps: CampingOfflineMaps(() async => const []),
          shareText: (text) async => shared.add(text),
          fetchWeather: (_, _) async {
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
    await tester.pumpAndSettle();
  }

  CampingTrip plan([int n = 2]) => campingPlan(start: start, nights: n);

  testWidgets('sleeping bag rating flags cold nights', (tester) async {
    await open(tester, plan());
    expect(key('trip-night-cold-1'), findsNothing);
    await tap(tester, 'camping-bag');
    await tester.enterText(key('camping-bag-field'), '20');
    await tap(tester, 'camping-text-save');
    expect(store.trip.sleepingBagF, 20);
    expect(key('trip-night-cold-1'), findsOneWidget);
    await tap(tester, 'camping-bag');
    await tap(tester, 'camping-text-clear');
    expect(store.trip.sleepingBagF, isNull);
    expect(key('trip-night-cold-1'), findsNothing);
  });

  testWidgets('site and permit show on the night card', (tester) async {
    await open(tester, plan());
    await tap(tester, 'trip-night-menu-1');
    await tap(tester, 'trip-night-site-1');
    await tester.enterText(key('camping-site-field'), '17');
    await tester.enterText(key('camping-permit-field'), 'P-1');
    await tap(tester, 'camping-text-save');
    expect(store.trip.nights.first.siteNumber, '17');
    expect(find.text('Site 17 · Permit/reservation P-1'), findsOneWidget);
    await tap(tester, 'trip-night-sitedetails-1');
    await tester.enterText(key('camping-site-field'), '');
    await tester.enterText(key('camping-permit-field'), '');
    await tap(tester, 'camping-text-save');
    expect(store.trip.nights.first.permitNumber, isNull);
    expect(key('trip-night-sitedetails-1'), findsNothing);
  });

  testWidgets('fire reminder and note are saved', (tester) async {
    await open(tester, plan());
    await tap(tester, 'camping-fire-check');
    expect(store.trip.checkFireRestrictions, isTrue);
    await tap(tester, 'camping-fire-note');
    await tester.enterText(key('camping-fire-field'), 'Open fires banned');
    await tap(tester, 'camping-text-save');
    expect(store.trip.fireNote, 'Open fires banned');
    expect(find.text('Open fires banned'), findsOneWidget);
  });

  testWidgets('nearest water shows per night', (tester) async {
    await open(tester, plan().copyWith(waypointIds: ['w1']));
    expect(key('trip-night-water-1'), findsOneWidget);
    expect(key('trip-night-water-2'), findsOneWidget);
  });

  testWidgets('templates merge into the packing list', (tester) async {
    await open(
      tester,
      plan(1).copyWith(
        partyDogs: 1,
        packingList: const [PackingItem(id: 'a', name: 'Snow shovel')],
      ),
    );
    await tester.tap(find.textContaining('Packing ('));
    await tester.pumpAndSettle();
    await tap(tester, 'camping-template');
    await tap(tester, 'camping-template-apply');
    final list = store.trip.packingList;
    expect(list.where((i) => i.name == 'Snow shovel'), hasLength(1));
    expect(list.any((i) => i.id == 'tpl_dog_food'), isTrue);
    expect(list.any((i) => i.id == 'tpl_chairs'), isFalse);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    await tap(tester, 'camping-template');
    expect(find.textContaining('already on your list'), findsOneWidget);
    await tap(tester, 'camping-length-weekend');
    await tap(tester, 'camping-season-summer');
    await tap(tester, 'camping-template-apply');
    final next = store.trip.packingList;
    expect(next.any((i) => i.id == 'tpl_sun'), isTrue);
    expect(next.any((i) => i.id == 'tpl_chairs'), isTrue);
    expect(next.map((i) => i.id).toSet().length, next.length);
  });

  testWidgets('packing actions fit a narrow phone', (tester) async {
    await open(tester, plan(1), size: const Size(320, 640));
    await tester.tap(find.textContaining('Packing ('));
    await tester.pumpAndSettle();
    await tap(tester, 'camping-template');
    expect(key('camping-template-dialog'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('share sends the itinerary text', (tester) async {
    await open(tester, plan().copyWith(waypointIds: ['w1']));
    await tap(tester, 'camping-share');
    expect(shared.single, contains('Spring ('));
  });

  testWidgets('Before you go reminders open the Field Manual', (tester) async {
    await open(
      tester,
      plan(1).copyWith(
        sleepingBagF: 30,
        checkFireRestrictions: true,
        fireNote: 'Ask ranger',
      ),
    );
    await tap(tester, 'camping-start-trip');
    expect(key('camping-start-cold'), findsOneWidget);
    expect(
      find.descendant(
        of: key('camping-start-fire'),
        matching: find.text('Ask ranger'),
      ),
      findsOneWidget,
    );
    expect(key('camping-bear-reminder'), findsOneWidget);
    expect(key('camping-lnt-reminder'), findsOneWidget);
    expect(key('camping-guide-sanitation_classic_squat'), findsOneWidget);
    await tap(tester, 'camping-guide-bear_hang_pct');
    expect(find.byType(FieldManualDetailScreen), findsOneWidget);
  });
}
