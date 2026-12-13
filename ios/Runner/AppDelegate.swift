import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    registerBackupChannel(engineBridge.pluginRegistry)
    // CarPlay data bridge (lib/services/car/car_bridge.dart).
    CarBridge.shared.attach(messenger: engineBridge.applicationRegistrar.messenger())
  }

  /// Free space for the backup free-space check, so Dart doesn't have to
  /// write a probe file. Other methods on this channel are Android-only.
  private func registerBackupChannel(_ registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "AtlixBackupFiles") else { return }
    let channel = FlutterMethodChannel(
      name: "dev.markcwatson.atlix/backup_files",
      binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      guard call.method == "freeBytes" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let url = URL(fileURLWithPath: NSTemporaryDirectory())
      if let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
        let capacity = values.volumeAvailableCapacityForImportantUsage
      {
        result(NSNumber(value: capacity))
      } else {
        result(nil)
      }
    }
  }
}
