import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:atlix/widgets/app_notification.dart';

Future<BuildContext> _pump(WidgetTester tester) async {
  late BuildContext ctx;
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark().copyWith(snackBarTheme: AppNotification.theme()),
      home: Scaffold(
        body: Builder(
          builder: (c) {
            ctx = c;
            return const SizedBox.expand();
          },
        ),
      ),
    ),
  );
  return ctx;
}

int _rgb(Color c) => c.toARGB32() & 0x00FFFFFF;

Color _badgeColor(WidgetTester tester) {
  final box =
      tester
              .widget<Container>(
                find.byKey(const ValueKey('app-notification-badge')),
              )
              .decoration!
          as BoxDecoration;
  return box.color!;
}

Future<void> _settleIn(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('success renders message, check icon and emerald accent', (
    tester,
  ) async {
    final ctx = await _pump(tester);
    AppNotification.success(ctx, 'Hike saved');
    await _settleIn(tester);

    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text('Hike saved'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(_rgb(_badgeColor(tester)), _rgb(AppNotification.successColor));
    final snack = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snack.behavior, SnackBarBehavior.floating);
    expect(snack.backgroundColor, AppNotification.surface);
  });

  testWidgets('info, warning and error use their own icon and accent', (
    tester,
  ) async {
    final ctx = await _pump(tester);
    final cases = <AppNotificationKind, IconData>{
      AppNotificationKind.info: Icons.info_outline_rounded,
      AppNotificationKind.warning: Icons.warning_amber_rounded,
      AppNotificationKind.error: Icons.priority_high_rounded,
    };
    for (final e in cases.entries) {
      final msg = 'msg ${e.key.name}';
      AppNotification.show(ctx, e.key, msg);
      await _settleIn(tester);
      expect(find.text(msg), findsOneWidget);
      expect(find.byIcon(e.value), findsOneWidget);
      expect(_rgb(_badgeColor(tester)), _rgb(AppNotification.colorFor(e.key)));
    }
    final accents = AppNotificationKind.values
        .map((k) => AppNotification.colorFor(k))
        .toSet();
    expect(accents.length, 4);
  });

  testWidgets('title renders above the message', (tester) async {
    final ctx = await _pump(tester);
    AppNotification.success(
      ctx,
      'All features are unlocked.',
      title: 'Welcome to Atlix Pro',
    );
    await _settleIn(tester);
    expect(find.text('Welcome to Atlix Pro'), findsOneWidget);
    expect(find.text('All features are unlocked.'), findsOneWidget);
  });

  testWidgets('a new notification replaces the current one, no queue', (
    tester,
  ) async {
    final ctx = await _pump(tester);
    AppNotification.success(ctx, 'First');
    AppNotification.success(ctx, 'Second');
    AppNotification.error(ctx, 'Third');
    await _settleIn(tester);

    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text('Third'), findsOneWidget);

    // Once Third is gone, nothing stale appears afterwards.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('First'), findsNothing);
    expect(find.text('Second'), findsNothing);
  });

  testWidgets('action button shows and fires its callback', (tester) async {
    final ctx = await _pump(tester);
    var undone = 0;
    AppNotification.info(
      ctx,
      'Waypoint deleted',
      actionLabel: 'Undo',
      onAction: () => undone++,
    );
    await _settleIn(tester);
    expect(find.text('Undo'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(undone, 1);
  });

  testWidgets('no action button without a callback', (tester) async {
    final ctx = await _pump(tester);
    AppNotification.info(ctx, 'Hello', actionLabel: 'Undo');
    await _settleIn(tester);
    expect(find.byType(SnackBarAction), findsNothing);
  });

  testWidgets('long messages are clamped to three lines', (tester) async {
    final ctx = await _pump(tester);
    AppNotification.warning(ctx, List.filled(80, 'offline').join(' '));
    await _settleIn(tester);
    final text = tester.widget<Text>(
      find.textContaining('offline offline').first,
    );
    expect(text.maxLines, 3);
    expect(text.overflow, TextOverflow.ellipsis);
  });

  testWidgets('auto-dismisses after its duration', (tester) async {
    final ctx = await _pump(tester);
    AppNotification.success(ctx, 'Saved');
    await _settleIn(tester);
    expect(find.text('Saved'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Saved'), findsNothing);
  });

  test('durations: crisp for success/info, longer for errors', () {
    Duration d(AppNotificationKind k, [String t = 'x']) =>
        AppNotification.defaultDuration(k, t);
    expect(
      d(AppNotificationKind.success).inMilliseconds,
      inInclusiveRange(2200, 2800),
    );
    expect(
      d(AppNotificationKind.info).inMilliseconds,
      inInclusiveRange(2200, 2800),
    );
    expect(
      d(AppNotificationKind.error).inMilliseconds,
      inInclusiveRange(3500, 4000),
    );
    expect(
      d(AppNotificationKind.success, 'x' * 100),
      greaterThan(d(AppNotificationKind.success)),
    );
  });

  testWidgets('does nothing without a ScaffoldMessenger', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      Builder(
        builder: (c) {
          ctx = c;
          return const SizedBox();
        },
      ),
    );
    expect(AppNotification.success(ctx, 'x'), isNull);
  });

  testWidgets('theme gives plain SnackBars the same floating dark look', (
    tester,
  ) async {
    final ctx = await _pump(tester);
    ScaffoldMessenger.of(
      ctx,
    ).showSnackBar(const SnackBar(content: Text('Plain')));
    await _settleIn(tester);
    final snack = tester.widget<Material>(
      find
          .descendant(
            of: find.byType(SnackBar),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(snack.color, AppNotification.surface);
    final theme = AppNotification.theme();
    expect(theme.behavior, SnackBarBehavior.floating);
    expect(theme.dismissDirection, DismissDirection.horizontal);
  });
}
