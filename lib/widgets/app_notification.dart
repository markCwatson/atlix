import 'package:flutter/material.dart';

/// Semantic flavour of an in-app notification.
enum AppNotificationKind { success, info, warning, error }

/// Atlix's single way to tell the user that something happened (saved,
/// upgraded, copied, failed, ...).
///
/// Renders a compact dark floating card with a small tinted icon badge, and
/// is built on [SnackBar] / [ScaffoldMessenger] so it floats above bottom
/// chrome, swipes away and stays test-friendly. Showing a new notification
/// replaces the current one instead of queueing a train of stale toasts.
///
/// Usage:
///   AppNotification.success(context, 'Hike saved');
///   AppNotification.error(context, 'Could not import that file.');
///   AppNotification.info(context, 'Deleted', actionLabel: 'Undo', onAction: undo);
class AppNotification {
  AppNotification._();

  // Palette (kept in step with [theme]).
  static const Color surface = Color(0xFF1A1F26);
  static const Color border = Color(0xFF2E3640);
  static const Color _titleColor = Color(0xFFF1F5F9);
  static const Color _bodyColor = Color(0xFFB4BDC8);

  static const Color successColor = Color(0xFF34D399); // emerald
  static const Color infoColor = Color(0xFF60A5FA); // sky
  static const Color warningColor = Color(0xFFFBBF24); // amber
  static const Color errorColor = Color(0xFFF87171); // coral

  static const EdgeInsets margin = EdgeInsets.fromLTRB(16, 0, 16, 20);

  /// Global theme for every [SnackBar], including any raised directly with
  /// [ScaffoldMessenger.showSnackBar].
  static SnackBarThemeData theme() => SnackBarThemeData(
    behavior: SnackBarBehavior.floating,
    backgroundColor: surface,
    elevation: 10,
    insetPadding: margin,
    contentTextStyle: const TextStyle(
      color: _titleColor,
      fontSize: 14,
      height: 1.3,
      fontWeight: FontWeight.w500,
    ),
    actionTextColor: infoColor,
    dismissDirection: DismissDirection.horizontal,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: const BorderSide(color: border),
    ),
  );

  static Color colorFor(AppNotificationKind kind) => switch (kind) {
    AppNotificationKind.success => successColor,
    AppNotificationKind.info => infoColor,
    AppNotificationKind.warning => warningColor,
    AppNotificationKind.error => errorColor,
  };

  static IconData iconFor(AppNotificationKind kind) => switch (kind) {
    AppNotificationKind.success => Icons.check_rounded,
    AppNotificationKind.info => Icons.info_outline_rounded,
    AppNotificationKind.warning => Icons.warning_amber_rounded,
    AppNotificationKind.error => Icons.priority_high_rounded,
  };

  /// Crisp defaults: short for good news, longer for things to read.
  static Duration defaultDuration(AppNotificationKind kind, String text) {
    final base = switch (kind) {
      AppNotificationKind.success => 2400,
      AppNotificationKind.info => 2800,
      AppNotificationKind.warning => 3600,
      AppNotificationKind.error => 4000,
    };
    // Give long messages a little more time to be read.
    final extra = text.length > 70 ? 1500 : 0;
    return Duration(milliseconds: base + extra);
  }

  static ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? success(
    BuildContext context,
    String message, {
    String? title,
    Duration? duration,
    String? actionLabel,
    VoidCallback? onAction,
  }) => show(
    context,
    AppNotificationKind.success,
    message,
    title: title,
    duration: duration,
    actionLabel: actionLabel,
    onAction: onAction,
  );

  static ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? info(
    BuildContext context,
    String message, {
    String? title,
    Duration? duration,
    String? actionLabel,
    VoidCallback? onAction,
  }) => show(
    context,
    AppNotificationKind.info,
    message,
    title: title,
    duration: duration,
    actionLabel: actionLabel,
    onAction: onAction,
  );

  static ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? warning(
    BuildContext context,
    String message, {
    String? title,
    Duration? duration,
    String? actionLabel,
    VoidCallback? onAction,
  }) => show(
    context,
    AppNotificationKind.warning,
    message,
    title: title,
    duration: duration,
    actionLabel: actionLabel,
    onAction: onAction,
  );

  static ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? error(
    BuildContext context,
    String message, {
    String? title,
    Duration? duration,
    String? actionLabel,
    VoidCallback? onAction,
  }) => show(
    context,
    AppNotificationKind.error,
    message,
    title: title,
    duration: duration,
    actionLabel: actionLabel,
    onAction: onAction,
  );

  /// Shows a notification using the nearest [ScaffoldMessenger]. Does nothing
  /// (returns null) when there is none above [context].
  static ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? show(
    BuildContext context,
    AppNotificationKind kind,
    String message, {
    String? title,
    Duration? duration,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return null;
    return showOn(
      messenger,
      kind,
      message,
      title: title,
      duration: duration,
      actionLabel: actionLabel,
      onAction: onAction,
    );
  }

  /// Same as [show] for callers that captured the messenger before an async
  /// gap.
  static ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showOn(
    ScaffoldMessengerState messenger,
    AppNotificationKind kind,
    String message, {
    String? title,
    Duration? duration,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    // Replace, never queue.
    messenger.clearSnackBars();
    final hasAction = actionLabel != null && onAction != null;
    final accent = colorFor(kind);
    return messenger.showSnackBar(
      SnackBar(
        content: _NotificationBody(kind: kind, message: message, title: title),
        duration:
            duration ?? defaultDuration(kind, [title ?? '', message].join()),
        behavior: SnackBarBehavior.floating,
        backgroundColor: surface,
        elevation: 10,
        margin: margin,
        padding: EdgeInsets.fromLTRB(12, 10, hasAction ? 4 : 14, 10),
        dismissDirection: DismissDirection.horizontal,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: Color.alphaBlend(accent.withValues(alpha: 0.22), border),
          ),
        ),
        action: hasAction
            ? SnackBarAction(
                label: actionLabel,
                textColor: accent,
                onPressed: onAction,
              )
            : null,
      ),
    );
  }
}

class _NotificationBody extends StatelessWidget {
  const _NotificationBody({
    required this.kind,
    required this.message,
    this.title,
  });

  final AppNotificationKind kind;
  final String message;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final accent = AppNotification.colorFor(kind);
    final hasTitle = title != null;
    return Semantics(
      liveRegion: true,
      container: true,
      child: Row(
        children: [
          Container(
            key: const ValueKey('app-notification-badge'),
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: accent.withValues(alpha: 0.16),
            ),
            child: Icon(AppNotification.iconFor(kind), size: 17, color: accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (hasTitle)
                  Text(
                    title!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppNotification._titleColor,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                    ),
                  ),
                Text(
                  message,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: hasTitle
                        ? AppNotification._bodyColor
                        : AppNotification._titleColor,
                    fontSize: hasTitle ? 13 : 14,
                    fontWeight: hasTitle ? FontWeight.w400 : FontWeight.w500,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
