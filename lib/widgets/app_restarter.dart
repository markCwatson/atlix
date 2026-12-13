import 'package:flutter/material.dart';

import '../screens/backup_screen.dart';
import '../services/backup/backup_intake.dart';

/// Rebuilds the whole app (fresh cubits and map) after a restore, and opens
/// the import screen when the OS hands Atlix a backup file.
class AppRestarter extends StatefulWidget {
  final Widget child;
  const AppRestarter({super.key, required this.child});

  static final navigatorKey = GlobalKey<NavigatorState>();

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
    _intake.pending.addListener(_onIncoming);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onIncoming());
  }

  @override
  void dispose() {
    _intake.pending.removeListener(_onIncoming);
    super.dispose();
  }

  void _restart() => setState(() => _key = UniqueKey());

  void _onIncoming() {
    final f = _intake.pending.value;
    if (f == null) return;
    final nav = AppRestarter.navigatorKey.currentState;
    if (nav == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onIncoming());
      return;
    }
    _intake.pending.value = null;
    openIncomingBackup(nav, f);
  }

  @override
  Widget build(BuildContext context) =>
      KeyedSubtree(key: _key, child: widget.child);
}
