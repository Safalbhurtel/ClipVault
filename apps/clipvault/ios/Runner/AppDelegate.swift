import Flutter
import ImageIO
import UIKit
import Vision

// Serialize image decoding and Vision's synchronous work off the platform thread.
private let ocrQueue = DispatchQueue(
  label: "app.clipvault.ocr", qos: .userInitiated, autoreleaseFrequency: .workItem)

private func recognizeText(in png: Data, result: @escaping FlutterResult) {
  ocrQueue.async {
    // Match PictureIO's canvas limits before decoding the first frame.
    guard let source = CGImageSourceCreateWithData(png as CFData, nil),
      CGImageSourceGetType(source) as String? == "public.png",
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = properties[kCGImagePropertyPixelWidth] as? Int,
      let height = properties[kCGImagePropertyPixelHeight] as? Int,
      (1...8192).contains(width), (1...8192).contains(height),
      width * height <= 16 * 1024 * 1024,
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else {
      DispatchQueue.main.async {
        result(FlutterError(code: "invalid", message: "Invalid or oversized PNG.", details: nil))
      }
      return
    }

    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    do {
      try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
      let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        .joined(separator: "\n")
      DispatchQueue.main.async { result(text) }
    } catch {
      DispatchQueue.main.async {
        result(FlutterError(code: "ocr", message: "Text recognition failed.", details: nil))
      }
    }
  }
}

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
      case "write", "ocr":
        guard let png = call.arguments as? FlutterStandardTypedData,
          !png.data.isEmpty, png.data.count <= maxBytes
        else {
          result(FlutterError(code: "invalid", message: "Invalid PNG size.", details: nil))
          return
        }
        if call.method == "ocr" {
          recognizeText(in: png.data, result: result)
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
