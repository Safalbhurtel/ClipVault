# ClipVault native bridge

Use Flutter's `MethodChannel('clipvault/native')` with the default `StandardMethodCodec`. Arguments are single values, not maps. Install the Dart method handler **before** requesting notifications or calling `takeShared`. Only call methods supported by the current platform; unknown methods return not implemented.

| Platform | Direction | Method | Argument | Result |
| --- | --- | --- | --- | --- |
| Windows, Linux, macOS | Dart → native | `watch` | `bool` | `bool` success |
| Windows, Linux, macOS | Native → Dart | `changed` | `null` | ignored |
| Windows | Dart → native | `hotkey` | `bool` | `bool` success |
| Windows | Native → Dart | `quick` | `null` | ignored |
| Android | Dart → native | `takeShared` | `null` | `String?` |
| Android | Native → Dart | `shared` | `String` | ignored |

## Desktop

Both switches start off and are independent. Pass `true` to enable or `false` to disable. `true` as a **result** means the request succeeded, including a successful disable or a repeated request. A non-boolean argument or failed registration returns `false`. No switch is persisted. A notification already in transit can still reach Dart after disabling.

The watchers never read clipboard contents. `changed` is a hint, not a record of each copy: it may include the app's own writes, non-text formats or repeated notifications. There is no initial snapshot. Dart decides whether to read in accordance with user preferences and OS policy.

- **Windows:** `AddClipboardFormatListener` delivers `WM_CLIPBOARDUPDATE`. `hotkey` uses `RegisterHotKey` for global Ctrl+Alt+V without auto-repeat. If another app owns the combination, enabling can fail. On activation the runner shows/restores the window, requests foreground focus and sends `quick`; Windows may deny focus. The shortcut works only while the window exists.
- **Linux:** GTK 3 `owner-change` on `CLIPBOARD`, not `PRIMARY`. Success means the signal handler was installed, not that all owner changes are observable. In particular, Wayland may restrict background notifications. There is no polling or compositor workaround.
- **macOS:** A main-run-loop timer checks only `NSPasteboard.general.changeCount` every 500 ms while enabled. Enabling establishes a fresh baseline; multiple changes between checks coalesce. Debug, profile and release retain the sandbox and permit outbound network connections.

## Android share target

1. Register the Dart handler for `shared(String)`.
2. On startup, call `invokeMethod<String>('takeShared')` even after an ordinary launcher start. This signals readiness and consumes the pending share, if any. Handle a non-null result just like a `shared` argument. A second call returns `null`.
3. Subsequent `ACTION_SEND` intents go directly to the handler through `shared`. They are not also returned by `takeShared`.

The single-task activity accepts `text/plain` via `Intent.EXTRA_TEXT` only. It does not read the clipboard, open shared URIs, or process streams or multiple items. Treat all incoming text as untrusted. Before readiness, only the latest share is held in memory. It can be lost on activity or engine teardown; reopening from Recents is not a replay mechanism. There is no native history, logging of payloads, or background service. The manifest requests `INTERNET` and sets `allowBackup="false"`.

## Smoke checks

- Copy with monitoring off, enable twice, copy again, disable and copy once more. Only the enabled interval should produce new notifications. On macOS allow a timer tick between copies.
- On Windows, enable the shortcut, minimize, press Ctrl+Alt+V and check for `quick`. Disable and repeat. With a conflicting registration, verify the second registration reports `false`.
- On Android, share plain text to a stopped app and check the first and second `takeShared` results. Share again while running and check for exactly one `shared` callback. Reopen from Recents and verify there is no duplicate.
