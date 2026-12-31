import Cocoa
import FlutterMacOS
import ImageIO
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

class MainFlutterWindow: NSWindow {
  private var channel: FlutterMethodChannel?
  private var statusItem: NSStatusItem?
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
      guard call.method == "watch" || call.method == "tray" else {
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
      if call.method == "tray" {
        result(self.setTray(value.boolValue))
      } else {
        self.setWatching(value.boolValue)
        result(true)
      }
    }

    let picture = FlutterMethodChannel(
      name: "clipvault/picture", binaryMessenger: flutterViewController.engine.binaryMessenger)
    picture.setMethodCallHandler { call, result in
      let maxBytes = 4 * 1024 * 1024
      switch call.method {
      case "read":
        let board = NSPasteboard.general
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
        let board = NSPasteboard.general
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

  private func setTray(_ enabled: Bool) -> Bool {
    guard enabled else {
      if let item = statusItem {
        NSStatusBar.system.removeStatusItem(item)
        statusItem = nil
      }
      return true
    }
    guard statusItem == nil else { return true }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    guard let button = item.button else {
      NSStatusBar.system.removeStatusItem(item)
      return false
    }
    button.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "ClipVault")
    if button.image == nil { button.title = "CV" }
    button.toolTip = "Show ClipVault (right-click for options)"
    button.target = self
    button.action = #selector(trayClicked(_:))
    button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    statusItem = item
    return true
  }

  @objc private func trayClicked(_ button: NSStatusBarButton) {
    let event = NSApp.currentEvent
    guard event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true else {
      showFromTray(button)
      return
    }
    let menu = NSMenu()
    menu.addItem(withTitle: "Show ClipVault", action: #selector(showFromTray(_:)),
                 keyEquivalent: "").target = self
    if !isMiniaturized {
      menu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)),
                   keyEquivalent: "").target = self
    }
    menu.addItem(.separator())
    menu.addItem(withTitle: "Quit ClipVault", action: #selector(NSApplication.terminate(_:)),
                 keyEquivalent: "q").target = NSApp
    let y = button.isFlipped ? button.bounds.maxY : button.bounds.minY
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: y), in: button)
  }

  @objc private func showFromTray(_ sender: Any?) {
    if NSApp.isHidden { NSApp.unhide(nil) }
    if isMiniaturized { deminiaturize(nil) }
    if #available(macOS 14.0, *) {
      NSApp.activate()
    } else {
      NSApp.activate(ignoringOtherApps: true)
    }
    makeKeyAndOrderFront(nil)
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
    _ = setTray(false)
    channel?.setMethodCallHandler(nil)
    channel = nil
    super.close()
  }
}
