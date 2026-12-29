import 'package:flutter/material.dart';

import '../screens/backup_screen.dart';
import '../services/backup/backup_intake.dart';
import 'on_device_data_notice.dart';

/// Rebuilds the whole app (fresh cubits, Navigator and screens) after a
/// restore, and opens the import screen when the OS hands Atlix a backup.
///
/// Each restart creates a new navigator [GlobalKey]. Reusing one key would
/// make Flutter re-parent the old Navigator, keeping every route and screen
/// State alive under the new cubits.
class AppRestarter extends StatefulWidget {
  final Widget Function(GlobalKey<NavigatorState> navigatorKey) builder;

  /// Hold incoming backup files until the first-launch notice is acknowledged.
  final bool waitForDataNotice;
  const AppRestarter({
    super.key,
    required this.builder,
    this.waitForDataNotice = false,
  });

  static GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  /// The navigator of the current app instance.
  static GlobalKey<NavigatorState> get navigatorKey => _navigatorKey;

  static void restart(BuildContext context) =>
      context.findAncestorStateOfType<_AppRestarterState>()?._restart();

  @override
  State<AppRestarter> createState() => _AppRestarterState();
}

class _AppRestarterState extends State<AppRestarter> {
  Key _key = UniqueKey();
  final _intake = BackupIntake.instance;

  @override
  void initState() {
    super.initState();
    AppRestarter._navigatorKey = GlobalKey<NavigatorState>();
    _intake.pending.addListener(_onIncoming);
    _intake.errors.addListener(_onIntakeError);
    OnDeviceDataNotice.acknowledgements.addListener(_onAcknowledged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _onIncoming();
      _onIntakeError();
    });
  }

  @override
  void dispose() {
    _intake.pending.removeListener(_onIncoming);
    _intake.errors.removeListener(_onIntakeError);
    OnDeviceDataNotice.acknowledgements.removeListener(_onAcknowledged);
    super.dispose();
  }

  void _restart() => setState(() {
    _key = UniqueKey();
    AppRestarter._navigatorKey = GlobalKey<NavigatorState>();
  });

  void _onAcknowledged() {
    if (!widget.waitForDataNotice) return;
    // Let the home screen mount before pushing the import screen.
    WidgetsBinding.instance.addPostFrameCallback((_) => _onIncoming());
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _onIncoming() {
    final f = _intake.pending.value;
    if (f == null || !mounted) return;
    if (widget.waitForDataNotice && !OnDeviceDataNotice.isAcknowledged) return;
    final nav = AppRestarter.navigatorKey.currentState;
    if (nav == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onIncoming());
      return;
    }
    _intake.pending.value = null;
    openIncomingBackup(nav, f);
  }

  void _onIntakeError() {
    final msg = _intake.errors.value;
    if (msg == null || !mounted) return;
    final ctx = AppRestarter.navigatorKey.currentContext;
    final messenger = ctx == null ? null : ScaffoldMessenger.maybeOf(ctx);
    if (messenger == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onIntakeError());
      return;
    }
    _intake.errors.value = null;
    messenger.showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) =>
      KeyedSubtree(key: _key, child: widget.builder(AppRestarter.navigatorKey));
}
