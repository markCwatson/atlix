import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Keeps the screen from auto-locking while driving directions are active.
///
/// Uses the platform idle timer (iOS) / keep-screen-on window flag (Android)
/// through a small app channel. No background location or foreground service
/// is involved: if the app is backgrounded or the screen is locked manually,
/// location updates may pause as before.
class ScreenWake {
  ScreenWake._();

  static const channel = MethodChannel('dev.markcwatson.atlix/screen_wake');

  static bool _enabled = false;

  /// Whether the screen is currently being kept awake by this class.
  static bool get enabled => _enabled;

  static Future<void> setEnabled(bool enabled) async {
    if (enabled == _enabled) return;
    _enabled = enabled;
    if (kIsWeb) return;
    try {
      await channel.invokeMethod<void>('setEnabled', enabled);
    } on MissingPluginException {
      // Platform without the channel (tests, desktop): nothing to do.
    } on PlatformException {
      // Best effort only.
    }
  }
}
