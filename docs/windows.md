# ClipVault on Windows

Use `MethodChannel('clipvault/native')` with the default `StandardMethodCodec` and a single argument, not a map. These calls are independent of [`watch` and `hotkey`](native.md).

| Dart call | Result |
| --- | --- |
| `await channel.invokeMethod<bool>('tray', enabled)` | `true` on success, including a repeated setting. `false` for a non-boolean argument or shell registration/removal failure. |
| `await channel.invokeMethod<String>('ocr', png)` | `png` is a `Uint8List`. Returns the Windows recognizer's text, possibly `''` when nothing was recognized. Failures throw `PlatformException`. |

## Minimize to tray

Tray mode starts **off** and is not persisted by the runner. Enabling adds the ClipVault icon to the Windows notification area (possibly under hidden icons). **Minimize** hides the window; **Close** still follows normal application shutdown. Click the icon to restore, or right-click for **Show ClipVault** and **Quit**. Quit requests a normal window close. Ctrl+Alt+V still works if separately enabled. Disabling tray mode restores a hidden window and requests icon removal. Shutdown removes the icon. If Explorer restarts, the runner tries to re-add the icon; on failure it disables tray mode and restores a hidden window. Windows can deny foreground focus.

## Local PNG recognition

Request OCR only on an explicit user action. For clipboard images, first use [`PictureIO.read()`](images.md) and handle a `null` result. `ocr` uses only the bytes supplied by Dart. It never reads the clipboard or runs automatically in response to a copy. Neither enabling the tray nor enabling notifications requests OCR.

A worker thread uses an in-memory stream, Windows' PNG decoder and `Windows.Media.Ocr.OcrEngine.TryCreateFromUserProfileLanguages()`. Recognition requires an available OS recognizer matching the user's language preferences. There are no bundled models, language downloads, network calls, temporary files or payload logs in this path. OS internals such as paging are outside the runner's control. The engine supplies plain text, not layout or confidence scores. Transparency, contrast and language affect accuracy.

| Error code | Meaning |
| --- | --- |
| `invalid_png` | Not bytes, empty, invalid header or undecodable PNG. |
| `too_large` | Over 4 MiB encoded, 8,192 pixels per side, 16,777,216 pixels total or Windows' `MaxImageDimension`. No automatic resizing. |
| `ocr_unavailable` | WinRT or the Windows OCR engine/language is unavailable. |
| `busy` | One OCR request is already pending. No queue. |
| `ocr_failed` | Worker startup, recognition or completion failed, or the window closed during OCR. |

Flutter receives replies on the platform thread. Closing the window drops the pending result after reporting an error; it does not wait for or forcibly cancel the OS operation. There is no recognition timeout.

## Clipboard notification privacy

With `watch` enabled, the runner suppresses `changed` when Windows reports the registered `ExcludeClipboardContentFromMonitorProcessing` format. Only format availability is checked; the watcher never opens the clipboard or fetches any contents. This is a best-effort check at notification time, not an access control: the clipboard may change again before a consumer reads it. Explicit reads are unchanged.

## Build and smoke checks

Use Visual Studio with Desktop development with C++ and a Windows SDK including C++/WinRT. From `apps/clipvault` with dependencies already resolved, run `flutter build windows --release --no-pub`.

- Minimize with tray mode off, enable twice, minimize and restore from the icon. Check **Show ClipVault**, disable, then verify normal taskbar minimization. Separately verify Close and **Quit** remove the icon and exit.
- With a matching Windows OCR language installed, submit a high-contrast text PNG, a blank PNG and invalid bytes. Verify the UI remains responsive and errors contain no input or OS diagnostics.
- With `watch` enabled, compare a normal copy with an explicit ClipVault PNG write (which sets the exclusion marker). Only the ordinary copy should trigger `changed` while its formats remain current.
