# Explicit PNG clipboard access

Import `package:clipvault/picture_io.dart`. `PictureIO.supported` checks API availability without requesting content or permission. Call `await PictureIO.read()` or `await PictureIO.write(png)` directly from a user action. Do not attach these to clipboard notifications, polling or startup. There is no image watcher. The native bridge uses `clipvault/picture` (`read`: no arguments → `Uint8List?`; `write`: `Uint8List` → void), separate from `clipvault/native`.

`read()` returns one PNG or `null` when no PNG is offered. `write()` replaces clipboard contents; a failing native write can leave the clipboard empty. Unsupported calls, detectable access failures, invalid containers and limit violations throw exceptions with fixed messages, not clipboard data or raw platform errors. A platform that hides a denied paste or an unavailable selection may look like an empty clipboard.

## Limits

- Both directions: at most **4 MiB** encoded, **8,192** pixels per side and **16,777,216** pixels in the declared canvas. Dart checks the signature, initial IHDR, dimensions, chunk bounds, presence of nonempty IDAT and an IEND. It discards trailing bytes. This is not a full decoder: it does not verify CRCs, compressed data, metadata or animation frame counts. Treat bytes as untrusted. PNG metadata can travel with the image.
- No app-side image conversion or file/URI fallback. Only representations exposed as PNG work. Native code caps responses before sending bytes to Dart; the browser checks Blob size before reading its buffer. The OS, GTK or browser may already have allocated or converted the source before these checks. Limits are not a bound on peak memory use.

## Platforms

| Platform | Behavior |
| --- | --- |
| Web | Requires a secure context (HTTPS or trusted localhost), `ClipboardItem` and async clipboard read and write. The first `image/png` item is used. User activation, focus, permissions and embedding policy still apply. Browsers may re-encode or sanitize images. |
| Windows | Registered `PNG` stream only, no DIB/bitmap fallback. Apps that require DIB may not paste it. The allocation size (including padding) must fit. Writes include the Windows clipboard history/cloud exclusion marker. |
| Linux | GTK 3 `CLIPBOARD` selection, `image/png` only. Bytes are served from memory while the app owns the selection. They may disappear when the app closes. Wayland and the current owner can restrict availability. |
| macOS / iOS | Uses the PNG pasteboard type, not TIFF/JPEG or file references. Requests local-only writes. Paste access may prompt. iOS provides no success result for `setItems`. |
| Android | Unsupported. No temporary image files or content URI provider. The existing text share bridge is unchanged. |

**RAM-only applies to ClipVault's bridge.** It does not create files, persist history, upload images or log payloads. The system clipboard is shared, not private. Clipboard services, other apps, browser internals, OS history, swap and device sync are outside this guarantee. Clipboard data may survive closing ClipVault; releasing app memory does not erase the clipboard or guarantee secure zeroization.
