import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:atlix/models/field_journal_entry.dart';
import 'package:atlix/models/hike_track.dart';
import 'package:atlix/widgets/hike_journal_timeline.dart';

final _hike = HikeTrack(
  id: 'h',
  name: 'Hike',
  points: const [],
  startTime: DateTime(2026, 6, 14, 8),
  endTime: DateTime(2026, 6, 14, 12),
  totalDistanceMeters: 0,
  activeDurationSeconds: 0,
  elevationGainMeters: 0,
  elevationLossMeters: 0,
);

Future<void> _pump(WidgetTester tester, List<FieldJournalEntry> entries) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: HikeJournalTimeline(
            track: _hike,
            loader: (_) async => entries,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows an empty state', (tester) async {
    await _pump(tester, const []);
    expect(find.text('Field Journal'), findsOneWidget);
    expect(
      find.text('No waypoints or identifications during this hike.'),
      findsOneWidget,
    );
  });

  testWidgets('lists entries with time, kind and details', (tester) async {
    await _pump(tester, [
      FieldJournalEntry(
        id: 'w',
        kind: FieldJournalKind.waypoint,
        timestamp: DateTime(2026, 6, 14, 8, 5),
        title: 'Trailhead',
        note: 'Gravel lot',
        source: Object(),
      ),
      FieldJournalEntry(
        id: 's',
        kind: FieldJournalKind.scat,
        timestamp: DateTime(2026, 6, 14, 13, 30),
        title: 'Black bear',
        subtitle: '80%',
        source: Object(),
      ),
    ]);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('8:05 AM'), findsOneWidget);
    expect(find.text('1:30 PM'), findsOneWidget);
    expect(find.text('Trailhead'), findsOneWidget);
    expect(find.text('Waypoint'), findsOneWidget);
    expect(find.text('Gravel lot'), findsOneWidget);
    expect(find.text('Scat · 80%'), findsOneWidget);
    expect(find.text('Black bear'), findsOneWidget);
  });

  test('formatJournalTime', () {
    expect(formatJournalTime(DateTime(2026, 1, 2, 0, 7)), '12:07 AM');
    expect(formatJournalTime(DateTime(2026, 1, 2, 12, 0)), '12:00 PM');
    expect(
      formatJournalTime(DateTime(2026, 1, 2, 18, 45), withDate: true),
      '1/2 6:45 PM',
    );
  });
}
