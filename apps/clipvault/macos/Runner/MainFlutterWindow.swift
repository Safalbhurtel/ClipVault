import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var channel: FlutterMethodChannel?
  private var pasteboardTimer: Timer?
  private var lastChangeCount = 0

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    channel = FlutterMethodChannel(
      name: "clipvault/native", binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel?.setMethodCallHandler { [weak self] call, result in
      guard call.method == "watch" else {
        result(FlutterMethodNotImplemented)
        return
      }
      // NSNumber also bridges 0 and 1 to Bool. Accept only codec booleans.
      guard let self = self, let value = call.arguments as? NSNumber,
        CFGetTypeID(value) == CFBooleanGetTypeID()
      else {
        result(false)
        return
      }
      self.setWatching(value.boolValue)
      result(true)
    }

    let picture = FlutterMethodChannel(
      name: "clipvault/picture", binaryMessenger: flutterViewController.engine.binaryMessenger)
    picture.setMethodCallHandler { call, result in
      let maxBytes = 4 * 1024 * 1024
      let board = NSPasteboard.general
      switch call.method {
      case "read":
        guard board.availableType(from: [.png]) != nil else {
          result(nil)
          return
        }
        guard let data = board.data(forType: .png) else {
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
        board.prepareForNewContents(with: .currentHostOnly)
        guard board.setData(png.data, forType: .png) else {
          result(FlutterError(code: "write", message: "Cannot copy PNG.", details: nil))
          return
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }

  private func setWatching(_ enabled: Bool) {
    guard enabled else {
      pasteboardTimer?.invalidate()
      pasteboardTimer = nil
      return
    }
    guard pasteboardTimer == nil else { return }
    lastChangeCount = NSPasteboard.general.changeCount
    let timer = Timer(timeInterval: 0.5, target: self,
                      selector: #selector(checkPasteboard), userInfo: nil, repeats: true)
    pasteboardTimer = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  @objc private func checkPasteboard(_ timer: Timer) {
    let count = NSPasteboard.general.changeCount
    guard count != lastChangeCount else { return }
    lastChangeCount = count
    channel?.invokeMethod("changed", arguments: nil)
  }

  override func close() {
    setWatching(false)
    channel?.setMethodCallHandler(nil)
    channel = nil
    super.close()
  }
}
