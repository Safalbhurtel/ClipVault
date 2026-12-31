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
    let picture = FlutterMethodChannel(
      name: "clipvault/picture", binaryMessenger: engineBridge.applicationRegistrar.messenger())
    picture.setMethodCallHandler { call, result in
      let maxBytes = 4 * 1024 * 1024
      let type = "public.png"
      switch call.method {
      case "read":
        let board = UIPasteboard.general
        guard board.contains(pasteboardTypes: [type]) else {
          result(nil)
          return
        }
        guard let data = board.data(forPasteboardType: type) else {
          result(FlutterError(code: "read", message: "Cannot read PNG.", details: nil))
          return
        }
        guard data.count <= maxBytes else {
          result(FlutterError(code: "too_large", message: "PNG exceeds 4 MiB.", details: nil))
          return
        }
        result(FlutterStandardTypedData(bytes: data))
      case "write":
        guard let png = call.arguments as? FlutterStandardTypedData,
          !png.data.isEmpty, png.data.count <= maxBytes
        else {
          result(FlutterError(code: "invalid", message: "Invalid PNG size.", details: nil))
          return
        }
        UIPasteboard.general.setItems([[type: png.data]], options: [.localOnly: true])
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
