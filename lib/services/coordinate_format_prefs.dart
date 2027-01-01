import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:hive_flutter/hive_flutter.dart';

import 'coordinate_format.dart';

/// The coordinate display format (decimal, DMS, UTM or MGRS), saved in the
/// shared 'settings' Hive box so it survives restarts. Used by the GPS panel
/// and the waypoint details.
///
/// Like [GpsHudPrefs], it avoids starting Hive disk I/O from inside a widget
/// test body (see the note there).
class CoordinateFormatPrefs extends ChangeNotifier {
  CoordinateFormatPrefs._();

  static final CoordinateFormatPrefs instance = CoordinateFormatPrefs._();

  static const boxName = 'settings';
  static const formatKey = 'coordinate_format';

  CoordinateFormat _format = CoordinateFormat.decimal;
  Future<void>? _loading;

  @visibleForTesting
  static bool? debugDiskIoUnsafe;

  CoordinateFormat get format => _format;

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

  /// Loads the saved format. Never throws.
  Future<void> load() {
    if (_readIfOpen()) return Future<void>.value();
    if (_diskIoUnsafe) return Future<void>.value();
    return _loading ??= _load();
  }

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
    final f = CoordinateFormat.fromName(box.get(formatKey));
    if (f == _format) return;
    _format = f;
    notifyListeners();
  }

  Future<void> _load() async {
    try {
      final box = await Hive.openBox(boxName);
      if (box.isOpen) _apply(box);
    } catch (_) {
      // Keep the default if storage is unavailable.
    } finally {
      _loading = null;
    }
  }

  Future<void> setFormat(CoordinateFormat value) async {
    if (_format == value) return;
    _format = value;
    notifyListeners();
    await _put(value.name);
  }

  /// Switches to the next format (decimal, DMS, UTM, MGRS, decimal...).
  Future<void> cycle() => setFormat(_format.next);

  Future<void> _put(String value) async {
    try {
      if (Hive.isBoxOpen(boxName)) {
        final box = Hive.box(boxName);
        if (_diskIoUnsafe) {
          unawaited(
            Zone.root.run(() => box.put(formatKey, value)).catchError((Object _) {}),
          );
        } else {
          await box.put(formatKey, value);
        }
        return;
      }
      if (_diskIoUnsafe) return;
      final box = await Hive.openBox(boxName);
      await box.put(formatKey, value);
    } catch (_) {
      // A preference; ignore storage failures.
    }
  }

  @visibleForTesting
  void resetForTest({CoordinateFormat format = CoordinateFormat.decimal}) {
    _format = format;
    _loading = null;
  }
}
