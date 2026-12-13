/// Build-time switch for Apple CarPlay and Android Auto.
///
/// Off by default so store builds never depend on the CarPlay navigation
/// entitlement. Turn on with `--dart-define=CARPLAY_ENABLED=true` (see
/// docs/carplay-android-auto.md). The same define also adds the Android Auto
/// manifest entries (android/app/build.gradle.kts reads it).
class CarConfig {
  static const bool enabled = bool.fromEnvironment('CARPLAY_ENABLED');

  /// MethodChannel shared by the CarPlay scene (iOS) and the CarAppService
  /// (Android).
  static const String channel = 'dev.markcwatson.atlix/car';
}
