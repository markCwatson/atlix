import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:geolocator/geolocator.dart' as geo;
import 'package:hive_flutter/hive_flutter.dart';

/// Low Power Mode preference in the shared 'settings' Hive box
/// (Settings toggle, default off). When on, the app trades some
/// responsiveness and GPS precision for battery life; see [LowPowerTuning].
///
/// Storage follows [GpsHudPrefs]: while a widget test body is running in
/// fake async, no Hive disk I/O is started (see gps_hud_prefs.dart for why).
class LowPowerPrefs extends ChangeNotifier {
  LowPowerPrefs._();

  static final LowPowerPrefs instance = LowPowerPrefs._();

  static const boxName = 'settings';
  static const enabledKey = 'low_power_mode';

  bool _enabled = false;
  Future<void>? _loading;

  /// Overrides [_diskIoUnsafe] in tests of this class.
  @visibleForTesting
  static bool? debugDiskIoUnsafe;

  bool get enabled => _enabled;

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

  /// Loads the saved value. Never throws.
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
    final v = box.get(enabledKey);
    final enabled = v is bool ? v : false;
    if (enabled == _enabled) return;
    _enabled = enabled;
    notifyListeners();
  }

  Future<void> _load() async {
    try {
      final box = await Hive.openBox(boxName);
      if (box.isOpen) _apply(box);
    } catch (_) {
      // Keep defaults if storage is unavailable.
    } finally {
      _loading = null;
    }
  }

  Future<void> setEnabled(bool value) async {
    if (_enabled == value) return;
    _enabled = value;
    notifyListeners();
    await _put(enabledKey, value);
  }

  Future<void> _put(String key, bool value) async {
    try {
      if (Hive.isBoxOpen(boxName)) {
        final box = Hive.box(boxName);
        if (_diskIoUnsafe) {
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
  void resetForTest({bool enabled = false}) {
    _enabled = enabled;
    _loading = null;
  }
}

/// The values Low Power Mode changes, in one place so the Settings dialog,
/// the services and the tests agree.
///
/// Accuracy stays [geo.LocationAccuracy.high] in both modes on purpose.
/// In geolocator, "high" is kCLLocationAccuracyNearestTenMeters on iOS and
/// PRIORITY_HIGH_ACCURACY on Android. The next step down, "medium", is
/// kCLLocationAccuracyHundredMeters on iOS and balanced power (Wi-Fi / cell,
/// ~100 m) on Android, which is far too coarse for a usable hike track or
/// for showing where you are. So Low Power Mode saves power by asking for
/// fewer fixes (a larger distance filter, and on Android a longer minimum
/// interval) rather than by asking for coarse fixes.
class LowPowerTuning {
  LowPowerTuning._();

  /// Live map position stream distance filter (m).
  static const int mapDistanceFilterNormal = 5;
  static const int mapDistanceFilterLowPower = 20;

  /// Hike recording distance filter (m).
  static const int hikeDistanceFilterNormal = 2;
  static const int hikeDistanceFilterLowPower = 15;

  /// Android minimum time between hike fixes. Null = platform default (5 s).
  static const Duration hikeAndroidIntervalLowPower = Duration(seconds: 10);

  /// GPS panel standing-still refresh.
  static const Duration gpsHudRefreshNormal = Duration(seconds: 5);
  static const Duration gpsHudRefreshLowPower = Duration(seconds: 20);

  /// Map compass: minimum time between applied heading updates and the
  /// smallest heading change worth redrawing for, in Low Power Mode.
  static const Duration compassMinIntervalLowPower = Duration(seconds: 1);
  static const double compassMinChangeDegLowPower = 3;

  /// Wind particle overlay frame cap in Low Power Mode.
  static const Duration windFrameIntervalLowPower = Duration(
    milliseconds: 66, // ~15 fps
  );

  static const geo.LocationAccuracy accuracy = geo.LocationAccuracy.high;

  static int mapDistanceFilter(bool lowPower) =>
      lowPower ? mapDistanceFilterLowPower : mapDistanceFilterNormal;

  static int hikeDistanceFilter(bool lowPower) =>
      lowPower ? hikeDistanceFilterLowPower : hikeDistanceFilterNormal;

  static Duration gpsHudRefreshInterval(bool lowPower) =>
      lowPower ? gpsHudRefreshLowPower : gpsHudRefreshNormal;

  /// Settings for the live map position stream.
  static geo.LocationSettings mapLocationSettings(bool lowPower) =>
      geo.LocationSettings(
        accuracy: accuracy,
        distanceFilter: mapDistanceFilter(lowPower),
      );

  /// Settings for hike recording. [android] picks the platform variant.
  static geo.LocationSettings hikeLocationSettings({
    required bool lowPower,
    required bool android,
  }) {
    if (android) {
      return geo.AndroidSettings(
        accuracy: accuracy,
        distanceFilter: hikeDistanceFilter(lowPower),
        intervalDuration: lowPower ? hikeAndroidIntervalLowPower : null,
        forceLocationManager: false,
        foregroundNotificationConfig: const geo.ForegroundNotificationConfig(
          notificationTitle: 'Atlix Outdoors — Tracking Hike',
          notificationText: 'Recording your path in the background',
          enableWakeLock: true,
        ),
      );
    }
    return geo.AppleSettings(
      accuracy: accuracy,
      distanceFilter: hikeDistanceFilter(lowPower),
      activityType: geo.ActivityType.fitness,
      allowBackgroundLocationUpdates: true,
      showBackgroundLocationIndicator: true,
      pauseLocationUpdatesAutomatically: false,
    );
  }

  /// Whether a compass heading should be applied now, given the last one
  /// applied. Always true outside Low Power Mode.
  static bool shouldApplyCompass({
    required bool lowPower,
    required DateTime now,
    required DateTime? lastAppliedAt,
    required double heading,
    required double? lastHeading,
  }) {
    if (!lowPower || lastAppliedAt == null) return true;
    if (now.difference(lastAppliedAt) < compassMinIntervalLowPower) {
      return false;
    }
    if (lastHeading != null) {
      var d = (heading - lastHeading).abs() % 360;
      if (d > 180) d = 360 - d;
      if (d < compassMinChangeDegLowPower) return false;
    }
    return true;
  }
}
