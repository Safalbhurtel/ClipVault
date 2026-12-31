# ClipVault

A session-only clipboard workspace. No account, database, analytics, bundled clips, backup files or cloud history. **Clips, folders, snippets, pins, rules and favourites are temporary.** Reloading, quitting or losing the process loses them. Minimizing or switching apps need not end a session. Use **Clear session** before stepping away.

## Try the web build

On the development machine, double-click **Launch ClipVault.cmd** in this directory. It starts a Python 3 loopback server for the built web assets and opens your browser. Stop it with Ctrl+C. This is a local preview server, not a public deployment. Alternatively run `python tools/preview.py` and open the printed URL. Do not open `index.html` directly. Clipboard access requires localhost or HTTPS and may need permission. If permission is refused, paste into **New clip** using the browser's normal paste command.

For a fresh checkout, build the assets first. Tested toolchain: Flutter 3.50.4, Dart 3.14.4. Use `pubspec.lock`.

```sh
cd apps/clipvault
flutter pub get
flutter build web --release --no-web-resources-cdn
cd ../..
python tools/preview.py --open
```

The web build can also be served as static files at an HTTPS site root. The app has a web manifest. No offline reload guarantee. No service is needed for local clipboard operations.

## Use it

- **Paste** adds clipboard text; **New clip** writes or edits text. The image button imports PNG when the platform offers the required APIs. Repeated text updates a clip's recency. Select a row to inspect, star, pin, edit, move, archive or remove it. On smaller screens the preview opens as a sheet. The copy icon copies directly.
- **Search** includes body, names, tags and folders. Combine filters like `type:link`, `is:pinned`, `is:favourite`, `tag:design`, `folder:"Project notes"`, `device:peer`, `after:2026-01-01`. Exact substring search covers the whole text; one-typo matching covers ASCII words near the beginning. **Preferences → Auto-file by type** routes new clips to existing folders.
- **Snippets** support `{{date}}`, `{{time}}`, `{{datetime}}`, `{{uuid}}`, `{{clipboard}}` and custom fields. Review the expansion before copying. Reading the clipboard for a template requires an extra button press.
- **Paste queue** copies one queued item at a time; paste it in the target application yourself. Plain text items can also be combined with a separator. **Text tools & QR** works locally, including formatting JSON, text transformations, replacing text and removing tracking parameters.
- In-app shortcuts: Ctrl/Cmd+F search, Ctrl/Cmd+K Quick access, Ctrl/Cmd+N new, Ctrl/Cmd+V import outside the search field. Browser or OS shortcuts may take precedence. In Quick access use the arrow keys and Enter. Native Windows can optionally register Ctrl+Alt+V while running. It brings the window forward; it does not inject keystrokes into other apps.
- **Pair device** is entirely optional. Run `dart server/relay.dart` from the repository root for two clients on the same machine. Select **Use local relay** on both, generate one private invite and transfer it privately to the second client, then connect both. On separate devices use a private `wss://` endpoint. Use **Send to device** or explicitly switch on **Sync manual pastes** per connection to send future text imported with the workspace Paste action. Incoming text goes to the session, not the recipient's system clipboard. There is no persisted backlog or delivery receipt. [Relay instructions, threat model and limits](docs/sync.md).

## Privacy and limits

Automatic desktop text monitoring starts **off**. When enabled it can read background copies; common sensitive patterns are filtered but detection is not reliable protection. Pause capture for private work. Clipboard access on web and mobile is explicit. Android also accepts text from the system Share menu. No app-operated persistent content storage, account or third-party sync endpoint. System clipboards and histories, other applications, browsers, keyboard services, swap, diagnostics, infrastructure and recipients are outside the app's control. Clearing drops app references, not a guarantee of secure memory wiping, and does not wipe system or remote copies.

The default budget is 10,000 clips or 16 MiB of estimated payload, not a process RAM cap. Oldest unprotected clips are evicted first. Pins, favourites, snippets, tagged, queued, archived and folder items are protected; if there is insufficient room the import fails without partial eviction. Text: 131,072 UTF-16 units per clip. PNG: 4 MiB encoded, not supported on Android. Encrypted live transfer: 64 KiB UTF-8 per text item, two peers only. No automatic syncing of passive captures, templates, images or folders. [Native integration](docs/native.md) · [Image compatibility](docs/images.md).

## Build and verify

From `apps/clipvault`:

```sh
flutter analyze
flutter test
flutter test -r expanded benchmark/search.dart
flutter build apk --debug
flutter build appbundle --release
```

Android uses JDK 17 and NDK 29.0.14206865. The debug APK is for local device testing only. Configure your own production signing credentials before distribution. The release bundle is intentionally unsigned. `tools/web_check.py` renders the empty web release in isolated Edge profiles on Windows (Python and Pillow). Test and benchmark inputs do not seed the application.

| Target | Status in this workspace |
|---|---|
| Web | Release built, inspected in Edge at 1300 × 820 and 375 × 760. |
| Android | Debug APK built and signature verified; release AAB built. No emulator or device runtime verification. |
| Windows | Runner implemented. Needs Visual Studio Desktop development with C++ and Windows SDK; run `flutter run -d windows`. |
| iOS / macOS | Runner sources only; build on macOS with Xcode, e.g. `flutter build ios --no-codesign` and `flutter build macos`. Device distribution requires signing. |
| Linux | Runner sources only; build with Linux Flutter toolchain and GTK via `flutter build linux`. Capture depends on compositor. |

This is not a fully certified release. The native watchers, system image formats, share intents and hotkey still need platform testing. The relay is for restricted networks and has not had an independent security review. iOS keyboard/share extensions, tray utilities, OCR, rich-text capture, multi-device history reconciliation and direct paste injection are not included. Persistent databases, exports/backups and offline sync queues are excluded by the no-storage requirement.
