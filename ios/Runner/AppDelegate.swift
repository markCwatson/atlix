import AVFoundation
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
    registerCameraFovChannel(engineBridge.pluginRegistry)
    registerScreenWakeChannel(engineBridge.pluginRegistry)
    // CarPlay data bridge (lib/services/car/car_bridge.dart).
    CarBridge.shared.attach(messenger: engineBridge.applicationRegistrar.messenger())
  }

  /// Keeps the screen awake while driving directions are active.
  /// See lib/services/screen_wake.dart.
  private func registerScreenWakeChannel(_ registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "AtlixScreenWake") else { return }
    let channel = FlutterMethodChannel(
      name: "dev.markcwatson.atlix/screen_wake",
      binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      guard call.method == "setEnabled", let enabled = call.arguments as? Bool else {
        result(FlutterMethodNotImplemented)
        return
      }
      DispatchQueue.main.async {
        UIApplication.shared.isIdleTimerDisabled = enabled
      }
      result(nil)
    }
  }

  /// Rear wide camera horizontal field of view (degrees, landscape long side)
  /// for the Star Finder camera overlay. See lib/services/sky/camera_fov_service.dart.
  private func registerCameraFovChannel(_ registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "AtlixCameraFov") else { return }
    let channel = FlutterMethodChannel(
      name: "dev.markcwatson.atlix/camera_fov",
      binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      guard call.method == "backCameraFovDeg" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
      guard let device = device else {
        result(nil)
        return
      }
      // If the camera plugin's session is running, activeFormat is the format
      // in use; otherwise it is the default format, which may differ slightly.
      let fov = device.activeFormat.videoFieldOfView
      result(fov > 0 ? NSNumber(value: fov) : nil)
    }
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
