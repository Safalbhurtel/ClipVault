# Apple native methods

Both methods use Flutter's default `StandardMethodCodec` with a single positional argument, not a map. These are runner APIs; calling them from Dart is a separate step.

## On-device text recognition (macOS and iOS)

Pass the in-memory `Uint8List` from an explicit [PNG paste](images.md) or an already pasted image to `clipvault/picture` → `ocr`. The argument is the same as for `write`.

```dart
final text = await const MethodChannel('clipvault/picture')
    .invokeMethod<String>('ocr', png);
```

- Success returns a `String`: the best candidate per observation in Vision's order, joined with `\n`. No recognized text returns `''`. This does not reconstruct page layout or guarantee reading order.
- `PlatformException` code `invalid`: missing or wrong argument, empty data, more than **4 MiB** encoded, non-PNG, invalid dimensions or ImageIO decode failure. As in `PictureIO`, each side must be at most 8,192 pixels and the canvas at most 16,777,216 pixels. This is not full PNG integrity validation or a cap on peak memory.
- `PlatformException` code `ocr`: Vision could not perform recognition. Errors use fixed messages with no payload or underlying error details.

ImageIO decodes the first frame and Vision runs `VNRecognizeTextRequest` in accurate mode on a serial background queue. Replies go to Flutter on the main thread. The request uses Vision's default languages; coverage and accuracy depend on the OS, image and device. The Xcode projects target macOS 12.0 and iOS 15.0, above the request's macOS 10.15 and iOS 13.0 minimums. No additional dependency, permission or deployment change is needed for OCR.

OCR does not access or modify the pasteboard, run from the watcher, accept file paths or URLs, save bytes or text, log content or make network requests. It only processes the supplied bytes. A separate paste may prompt for permission. OS clipboard history, memory management and what the caller does with the result are outside the OCR bridge's control.

## Menu-bar access (macOS only)

```dart
final success = await const MethodChannel('clipvault/native')
    .invokeMethod<bool>('tray', enabled);
```

`enabled` must be a `bool`. `true` adds one menu-bar item and `false` removes it. The result is **success**, not the enabled state: repeating either request succeeds. Non-booleans (including 0 and 1) or failure to obtain the status button return `false`. The item starts off, is not persisted and is independent of [clipboard monitoring](native.md).

Click to unhide, restore and bring the window forward. Right-click or Control-click for **Show ClipVault**, **Minimize** (when not minimized) and **Quit ClipVault**. macOS controls available menu-bar space and foreground activation. Closing the last window still quits; minimize instead to keep the app available.

## Smoke checks on Apple hardware

1. Paste a clear text PNG, then change the clipboard. Run `ocr` on the original bytes offline and confirm it returns the original text without changing the new clipboard. Try a blank PNG, a JPEG and 4 MiB + 1 byte: expect `''`, `invalid` and `invalid`, respectively.
2. On macOS enable twice, verify one item, minimize from its menu, then click to restore. Hide the app and try Show. Disable twice, re-enable and test Quit. Relaunch and check that normal window close also quits with the item enabled.
