import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:hive_flutter/hive_flutter.dart';

/// GPS HUD preferences in the shared 'settings' Hive box:
/// whether the panel is shown (Settings toggle, default on) and whether it
/// is collapsed to its header (tap the header). The panel starts collapsed
/// until the user expands it; their choice is then saved and honoured.
///
/// Widget tests (testWidgets) run in a fake-async zone where dart:io
/// completions are never delivered. A Hive.openBox started from there never
/// finishes and stays in Hive's "opening boxes" table, so every later test
/// that opens the 'settings' box hangs; a Box.put started from there makes a
/// later Hive.close hang. So while a widget test body is running, this class
/// never starts Hive disk I/O: it reads the box synchronously if it is
/// already open, otherwise keeps defaults / in-memory values. Plain tests
/// and the real app are unaffected.
class GpsHudPrefs extends ChangeNotifier {
  GpsHudPrefs._();

  static final GpsHudPrefs instance = GpsHudPrefs._();

  static const boxName = 'settings';
  static const visibleKey = 'gps_hud_visible';
  static const collapsedKey = 'gps_hud_collapsed';

  /// Collapsed until the user expands it (no saved choice yet).
  static const defaultCollapsed = true;

  bool _visible = true;
  bool _collapsed = defaultCollapsed;
  Future<void>? _loading;

  /// Overrides [_diskIoUnsafe] in tests of this class.
  @visibleForTesting
  static bool? debugDiskIoUnsafe;

  bool get visible => _visible;
  bool get collapsed => _collapsed;

  /// True while a testWidgets body is running in fake async.
  ///
  /// TestWidgetsFlutterBinding.inTest is true only inside a widget test
  /// body. App builds don't have that getter, so the lookup fails there and
  /// disk I/O stays enabled.
  static bool get _diskIoUnsafe {
    final override = debugDiskIoUnsafe;
    if (override != null) return override;
    try {
      final dynamic binding = WidgetsBinding.instance;
      return binding.inTest == true;
    } catch (_) {
      return false;
    }
  }

  /// Loads saved values. If the settings box is already open they are read
  /// synchronously; otherwise the box is opened in the background and
  /// listeners are notified when the values arrive. Never throws.
  Future<void> load() {
    if (_readIfOpen()) return Future<void>.value();
    if (_diskIoUnsafe) return Future<void>.value();
    return _loading ??= _load();
  }

  /// Reads from the settings box if it is open. Returns true if it was.
  bool _readIfOpen() {
    try {
      if (!Hive.isBoxOpen(boxName)) return false;
      _apply(Hive.box(boxName));
      return true;
    } catch (_) {
      return false;
    }
  }

  void _apply(Box box) {
    final v = box.get(visibleKey);
    final c = box.get(collapsedKey);
    final visible = v is bool ? v : true;
    final collapsed = c is bool ? c : defaultCollapsed;
    if (visible == _visible && collapsed == _collapsed) return;
    _visible = visible;
    _collapsed = collapsed;
    notifyListeners();
  }

  Future<void> _load() async {
    try {
      final box = await Hive.openBox(boxName);
      if (box.isOpen) _apply(box);
    } catch (_) {
      // Keep defaults if storage is unavailable.
    } finally {
      // Allow a later load() to retry (e.g. after Hive was closed and
      // re-initialised, or if storage was not ready yet).
      _loading = null;
    }
  }

  Future<void> setVisible(bool value) async {
    if (_visible == value) return;
    _visible = value;
    notifyListeners();
    await _put(visibleKey, value);
  }

  Future<void> setCollapsed(bool value) async {
    if (_collapsed == value) return;
    _collapsed = value;
    notifyListeners();
    await _put(collapsedKey, value);
  }

  Future<void> _put(String key, bool value) async {
    try {
      if (Hive.isBoxOpen(boxName)) {
        final box = Hive.box(boxName);
        if (_diskIoUnsafe) {
          // Update memory now; write to disk from the root zone so the
          // write completes even though this runs in fake async.
          unawaited(
            Zone.root.run(() => box.put(key, value)).catchError((Object _) {}),
          );
        } else {
          await box.put(key, value);
        }
        return;
      }
      if (_diskIoUnsafe) return;
      final box = await Hive.openBox(boxName);
      await box.put(key, value);
    } catch (_) {
      // A preference; ignore storage failures.
    }
  }

  @visibleForTesting
  void resetForTest({bool visible = true, bool collapsed = false}) {
    _visible = visible;
    _collapsed = collapsed;
    _loading = null;
  }
}
