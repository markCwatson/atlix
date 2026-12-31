import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/models/poi.dart';
import 'package:atlix/services/stand_wind_service.dart';
import 'package:atlix/widgets/stands/good_wind_picker.dart';

Poi stand(String id, {double lat = 44.65, double lon = -63.57}) => Poi(
  id: id,
  typeId: 'tree_stand',
  name: id,
  latitude: lat,
  longitude: lon,
  timestamp: DateTime(2026, 12, 30),
  goodWinds: const ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'],
);

List<Map<String, dynamic>> ticks(Iterable<Poi> stands, [double? wind]) {
  final data =
      jsonDecode(
            StandWindService.goodWindTicksGeoJson(
              stands,
              windDirectionDeg: wind,
            ),
          )
          as Map<String, dynamic>;
  return [
    for (final f in data['features'] as List)
      Map<String, dynamic>.from(f as Map),
  ];
}

String section(String source, String start, String end) {
  final a = source.indexOf(start);
  expect(a, greaterThanOrEqualTo(0), reason: start);
  final b = source.indexOf(end, a + start.length);
  expect(b, greaterThan(a), reason: end);
  return source.substring(a, b);
}

void main() {
  test('current wind wraps around north and follows sector boundaries', () {
    final cases = <double, String>{
      337.49: 'NW',
      337.5: 'N',
      359.9: 'N',
      0: 'N',
      22.49: 'N',
      22.5: 'NE',
      360: 'N',
      370: 'N',
      -10: 'N',
      -30: 'NW',
      -720: 'N',
    };
    for (final entry in cases.entries) {
      final current = ticks([
        stand('a'),
      ], entry.key).where((f) => f['properties']['current'] == true).toList();
      expect(current, hasLength(1), reason: '${entry.key}');
      expect(
        current.single['properties']['dir'],
        entry.value,
        reason: '${entry.key}',
      );
    }
  });

  test('ticks use the moved location at different latitudes and disappear', () {
    final original = stand('a');
    for (final location in const [
      [0.0, 0.0],
      [71.3, -156.8],
      [-78.0, 179.9],
    ]) {
      final moved = original.copyWith(
        latitude: location[0],
        longitude: location[1],
      );
      final fs = ticks([moved], 0);
      expect(fs, hasLength(8));
      for (final f in fs) {
        expect(f['geometry']['coordinates'], [location[1], location[0]]);
      }
    }
    expect(ticks([]), isEmpty);
    expect(ticks([original.copyWith(typeId: 'parking')]), isEmpty);
  });

  group('StandWindLayerQueue', () {
    test(
      'turning off waits for an in-flight refresh and removes its layers',
      () async {
        final queue = StandWindLayerQueue();
        final gate = Completer<void>();
        final layers = <String>[];
        final refresh = queue.refresh(() async {
          await gate.future;
          layers.add('ticks');
        });
        await Future<void>.delayed(Duration.zero);
        final clear = queue.clear(() async => layers.clear());
        final again = queue.refresh(() async => layers.add('new ticks'));
        gate.complete();
        await Future.wait([refresh, clear, again]);
        expect(layers, ['new ticks']);

        final gate2 = Completer<void>();
        final running = queue.refresh(() async {
          await gate2.future;
          layers.add('late');
        });
        final off = queue.clear(() async => layers.clear());
        gate2.complete();
        await Future.wait([running, off]);
        expect(layers, isEmpty);
      },
    );

    test(
      'coalesces pending refreshes but keeps clear as an ordering boundary',
      () async {
        final queue = StandWindLayerQueue();
        final gate = Completer<void>();
        final calls = <String>[];
        final first = queue.refresh(() async {
          calls.add('first');
          await gate.future;
        });
        await Future<void>.delayed(Duration.zero);

        final a = queue.refresh(() async => calls.add('a'));
        final b = queue.refresh(() async => calls.add('b'));
        expect(identical(a, b), isTrue);
        final clear = queue.clear(() async => calls.add('clear'));
        final c = queue.refresh(() async => calls.add('c'));
        expect(identical(a, c), isFalse);
        gate.complete();
        await Future.wait([first, a, b, clear, c]);
        expect(calls, ['first', 'a', 'clear', 'c']);
      },
    );

    test('continues after a failed operation', () async {
      final queue = StandWindLayerQueue();
      final failed = queue.refresh(() async => throw StateError('failed'));
      await expectLater(failed, throwsStateError);
      var cleared = false;
      await queue.clear(() async => cleared = true);
      expect(cleared, isTrue);
    });
  });

  // MapScreen needs a live Mapbox view, so check that its callbacks are wired.
  group('map wiring', () {
    final poi = File('lib/screens/map/_poi.dart').readAsStringSync();
    final move = File('lib/screens/map/_poi_move.dart').readAsStringSync();
    final wind = File('lib/screens/map/_stand_wind.dart').readAsStringSync();

    test('deleting a waypoint refreshes the stand overlay', () {
      final body = section(
        poi,
        'onDelete: () async {',
        'Future<Poi?> _editPoiNote',
      );
      expect(
        body.indexOf('_refreshStandWindCones()'),
        greaterThan(body.indexOf('_poiService.delete(poi.id)')),
      );
    });

    test('saving a moved waypoint refreshes the stand overlay', () {
      final body = section(
        move,
        '_poiAnnotations[pin.id] = moved;',
        "AppNotification.success(context, 'Moved",
      );
      expect(body, contains('_refreshStandWindCones()'));
    });

    test(
      'filters, waypoint list changes and trips redraw the stand overlay',
      () {
        final redraw = section(
          poi,
          'Future<void> _redrawPoiPins() async',
          'Future<void> _showPoiDetail',
        );
        expect(redraw, contains('_refreshStandWindCones()'));
        expect(
          redraw.indexOf('_refreshStandWindCones()'),
          lessThan(redraw.indexOf('if (manager == null) return;')),
        );
        final filter = section(
          poi,
          'Future<void> _applyWaypointFilter',
          'Widget _waypointFilterBanner',
        );
        expect(filter, contains('_redrawPoiPins()'));
      },
    );

    test('turning the overlay off queues removal behind refreshes', () {
      final toggle = section(
        wind,
        'Future<void> _toggleStandWindCones()',
        'Future<({double dir, double speed, LocationWeather? weather})>',
      );
      expect(
        toggle,
        contains('_standWindLayerQueue.clear(_clearStandWindLayers)'),
      );
      expect(
        wind,
        contains('_standWindLayerQueue.refresh(_refreshStandWindConesNow)'),
      );
    });
  });

  testWidgets('every compass wedge and boundary selects the drawn slice', (
    tester,
  ) async {
    var selected = <String>[];
    const dirs = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setState) => GoodWindPicker(
                selected: selected,
                currentWindDirectionDeg: 359,
                onChanged: (next) => setState(() => selected = next),
              ),
            ),
          ),
        ),
      ),
    );
    const size = Size.square(GoodWindPicker.roseSize);
    const center = Offset(132, 132);
    Offset at(double bearing, double radius) {
      final a = bearing * 3.141592653589793 / 180;
      return center + Offset(math.sin(a) * radius, -math.cos(a) * radius);
    }

    for (var i = 0; i < 8; i++) {
      for (final offset in [-22.0, 0.0, 22.0]) {
        for (final radius in [27.0, 84.0, 120.0]) {
          expect(
            GoodWindPicker.directionAt(at(i * 45 + offset, radius), size),
            dirs[i],
            reason: '${dirs[i]} offset $offset radius $radius',
          );
        }
      }
      expect(
        GoodWindPicker.directionAt(at(i * 45 - 22.5, 100), size),
        isIn([dirs[(i + 7) % 8], dirs[i]]),
      );
      await tester.tapAt(
        tester.getTopLeft(find.byType(CustomPaint).last) + at(i * 45.0, 112),
      );
      await tester.pump();
      expect(selected, contains(dirs[i]));
    }
    expect(selected, dirs);

    final origin = tester.getTopLeft(find.byType(CustomPaint).last);
    await tester.tapAt(origin + const Offset(132 + 20, 132));
    await tester.tapAt(origin + const Offset(4, 4));
    await tester.pump();
    expect(selected, dirs);
    expect(
      GoodWindPicker.directionAt(center + const Offset(132, 0), size),
      'E',
    );
    expect(
      GoodWindPicker.directionAt(center + const Offset(132.1, 0), size),
      isNull,
    );
    expect(find.textContaining('Current wind N'), findsOneWidget);
  });

  testWidgets('compass exposes spoken labels for screen readers', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GoodWindPicker(selected: const ['NW'], onChanged: (_) {}),
        ),
      ),
    );
    expect(
      tester.getSemantics(find.byKey(const ValueKey('good-wind-NW'))).label,
      'Northwest wind',
    );
    expect(
      tester.getSemantics(find.byKey(const ValueKey('good-wind-N'))).label,
      'North wind',
    );
    handle.dispose();
  });
}
