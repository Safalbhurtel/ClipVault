# Explicit PNG clipboard access

Import `package:clipvault/picture_io.dart`. `PictureIO.supported` checks API availability without requesting content or permission. Call `await PictureIO.read()` or `await PictureIO.write(png)` directly from a user action. Do not attach these to clipboard notifications, polling or startup. There is no image watcher. The native bridge uses `clipvault/picture` (`read`: no arguments → `Uint8List?`; `write`: `Uint8List` → void), separate from `clipvault/native`.

`read()` returns one PNG or `null` when no PNG is offered. `write()` replaces clipboard contents; a failing native write can leave the clipboard empty. Unsupported calls, detectable access failures, invalid containers and limit violations throw exceptions with fixed messages, not clipboard data or raw platform errors. A platform that hides a denied paste or an unavailable selection may look like an empty clipboard.

## Limits

- Both directions: at most **4 MiB** encoded, **8,192** pixels per side and **16,777,216** pixels in the declared canvas. Dart checks the signature, initial IHDR, dimensions, chunk bounds, presence of nonempty IDAT and an IEND. It discards trailing bytes. This is not a full decoder: it does not verify CRCs, compressed data, metadata or animation frame counts. Treat bytes as untrusted. PNG metadata can travel with the image.
- No app-side image conversion or file fallback. Android uses a granted content URI as the PNG transport, not a file path or URL from clipboard text. Only representations exposed as PNG work. Native code caps responses before sending bytes to Dart; the browser checks Blob size before reading its buffer. The OS, GTK or browser may already have allocated or converted the source before these checks. Limits are not a bound on peak memory use.

## Platforms

| Platform | Behavior |
| --- | --- |
| Web | Requires a secure context (HTTPS or trusted localhost), `ClipboardItem` and async clipboard read and write. The first `image/png` item is used. User activation, focus, permissions and embedding policy still apply. Browsers may re-encode or sanitize images. |
| Windows | Registered `PNG` stream only, no DIB/bitmap fallback. Apps that require DIB may not paste it. The allocation size (including padding) must fit. Writes include the Windows clipboard history/cloud exclusion marker. |
| Linux | GTK 3 `CLIPBOARD` selection, `image/png` only. Bytes are served from memory while the app owns the selection. They may disappear when the app closes. Wayland and the current owner can restrict availability. |
| macOS / iOS | Uses the PNG pasteboard type, not TIFF/JPEG or file references. Requests local-only writes. Paste access may prompt. iOS provides no success result for `setItems`. |
| Android | Use the image paste button or copy an image while the window has focus. Paste the copy into a compatible app within **five minutes**, while ClipVault is still running. No storage permission or temporary files. The text share target is unchanged. |

## Android clipboard lifetime and reset

- **Paste into ClipVault:** Only an explicit `read` asks Android for the primary clip. A worker checks for `image/png` in the clip description and opens the first `content://` item with that MIME type from `ContentResolver`. It reads at most 4 MiB plus one byte to detect overflow (`too_large`). There is no text coercion, URL fetch, persistent grant or clipboard watcher. Android may deny access or show a paste notification. An external provider can stall a read; further reads return `busy` until it finishes.
- **Copy out:** `write` gives Android a new, random URI, not the PNG payload. Android manages temporary read access. A non-exported, read-only provider streams the most recent PNG through a non-seekable pipe; apps requiring a file or seekable descriptor may not paste it. ClipVault sets the sensitive-preview hint where supported, not a guarantee of secrecy. A successful write does not guarantee another app accepted the image.
- **Expiration:** A new image copy, session reset, engine teardown, process death or five-minute expiry invalidates the old URI. Switching apps alone does not clear it. Because ClipVault never watches the Android clipboard, replacing it elsewhere need not immediately release the in-memory image. Expiry is checked on access even if Android deferred the cleanup timer.
- **Process death:** Android cannot guarantee a final callback or notification when it kills an app. No service keeps ClipVault alive. A stale URI may still be on the system clipboard, but restarting the provider cannot restore the bytes. An interrupted transfer uses Android's reliable pipe so a reader that checks for errors can detect writer failure. Already delivered bytes and copies made by other apps cannot be recalled.

On **Clear session**, invalidate pending Dart operations and call this Android-only method on `clipvault/picture` (no arguments, void result), even if the clipboard now contains something else:

```dart
await const MethodChannel('clipvault/picture').invokeMethod<void>('clear');
```

`clear` is idempotent. It drops the provider reference, invalidates new opens and cancels delivery of any pending read (`cancelled`). An external provider's blocking I/O may take longer to unwind. It does **not** read, erase or replace the system clipboard. The user can separately replace the clipboard if needed.

**RAM-only applies to ClipVault's bridge.** It does not create files, persist history, upload images or log payloads. The system clipboard is shared, not private. Clipboard services, other apps, browser internals, OS history, swap and device sync are outside this guarantee. Clipboard data may survive closing ClipVault; releasing app memory does not erase the clipboard or guarantee secure zeroization.
