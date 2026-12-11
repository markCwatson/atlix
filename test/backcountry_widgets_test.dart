import 'package:atlix/models/camp_target.dart';
import 'package:atlix/services/overnight_weather_service.dart';
import 'package:atlix/widgets/backcountry/back_to_camp_hud.dart';
import 'package:atlix/widgets/backcountry/sky_weather_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets('HUD shows kind, distance and closes', (tester) async {
    var closed = false;
    await tester.pumpWidget(
      _wrap(
        BackToCampHud(
          target: const CampTarget(
            kind: CampTargetKind.truck,
            latitude: 45.0,
            longitude: -63.0,
          ),
          position: () => (lat: 45.01, lon: -63.0),
          facing: () => null,
          breadcrumbs: () => const [],
          onClose: () => closed = true,
        ),
      ),
    );
    expect(find.textContaining('Truck'), findsOneWidget);
    expect(find.textContaining('yd'), findsOneWidget);
    expect(find.textContaining('S'), findsWidgets);
    await tester.tap(find.byIcon(Icons.close));
    expect(closed, isTrue);
    await tester.pumpWidget(const SizedBox()); // dispose timer
  });

  testWidgets('HUD without GPS waits', (tester) async {
    await tester.pumpWidget(
      _wrap(
        BackToCampHud(
          target: const CampTarget(
            kind: CampTargetKind.camp,
            latitude: 45,
            longitude: -63,
          ),
          position: () => null,
          facing: () => null,
          breadcrumbs: () => const [],
          onClose: () {},
        ),
      ),
    );
    expect(find.textContaining('Waiting for GPS'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('sky card is collapsed, expands, falls back offline', (
    tester,
  ) async {
    final offline = OvernightWeatherService(
      client: MockClient((_) async => throw http.ClientException('offline')),
    );
    await tester.pumpWidget(
      _wrap(
        SingleChildScrollView(
          child: SkyWeatherCard(
            latitude: 44.65,
            longitude: -63.57,
            weatherService: offline,
            now: DateTime.utc(2026, 12, 11, 16),
          ),
        ),
      ),
    );
    expect(find.text('Sun, Moon & Tonight'), findsOneWidget);
    expect(find.text('Sunrise / Sunset'), findsNothing);
    await tester.tap(find.text('Sun, Moon & Tonight'));
    await tester.pumpAndSettle();
    expect(find.text('Sunrise / Sunset'), findsOneWidget);
    expect(find.text('Forecast unavailable offline'), findsOneWidget);
  });
}
