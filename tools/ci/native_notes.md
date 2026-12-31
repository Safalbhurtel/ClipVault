# Native CI builds and launch checks

Use fresh GitHub-hosted runners, one job per host. Start at the repository root with Flutter on `PATH` (Dart `^3.14.4` per `apps/clipvault/pubspec.yaml`), desktop support enabled, and Flutter's default build directory. If the job already ran `flutter pub get` in `apps/clipvault`, omit that line. Invoke the scripts with Bash; no executable-bit change is needed. Upload the named archives only after the script succeeds.

## Ubuntu 24.04 x64 (`ubuntu-24.04`)

```bash
sudo apt-get update
sudo apt-get install -y build-essential clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev \
  binutils tar xz-utils dbus-daemon xvfb xauth libgl1 libgl1-mesa-dri libglx-mesa0 libegl1 libegl-mesa0
(cd apps/clipvault && flutter pub get)
bash tools/ci/linux.sh
```

- `dist/ClipVault-linux-x64.tar.xz` contains a single `ClipVault/` directory. Extract and keep the entire tree together; start `./ClipVault/clipvault` (current executable spelling). It needs compatible system libraries, including GTK 3, not a Flutter SDK. Resolution on Ubuntu 24.04 does not guarantee compatibility with older distributions.
- Flutter writes separate Dart debug symbols under `apps/clipvault/build/symbols/linux-x64/`. Retain these privately alongside the matching build if needed for symbolization. Only the staged native runner gets `strip --strip-unneeded`; bundled libraries and assets are copied intact.
- The script checks required files and `ldd` resolution, runs the packaged runner for eight seconds under Xvfb with software GL and an isolated D-Bus session, then compares the tarball against the staging tree. Missing dependencies, early exit (including status zero), timeout or archive mismatch fail the job.

## Apple Silicon (`macos-15`)

Use full Xcode selected via `xcode-select` or `DEVELOPER_DIR`, with first launch completed, macOS and iOS Simulator SDKs, and a compatible iOS 15+ simulator device/runtime. Use the image's Python 3, `ditto`, `unzip`, `plutil`, `codesign`, `launchctl` and Xcode tools (`xcrun`, `lipo`, `simctl`). Leave CocoaPods available for Flutter projects that require it. No Apple account, certificate import or provisioning profile is needed.

```bash
(cd apps/clipvault && flutter pub get)
bash tools/ci/apple.sh
```

- `dist/ClipVault-macos-arm64.zip`: macOS release app. Flutter is asked for arm64 only; the script verifies arm64 support in the runner and both Flutter frameworks. It ad hoc signs the app with the project's release entitlements and verifies the signature including nested code. **Not Developer ID signed or notarized**: Gatekeeper may block downloaded copies. The eight-second launch check runs the app executable directly, not through Gatekeeper's download flow.
- `dist/ClipVault-ios-simulator.zip`: **debug iOS Simulator `.app` only**, not an IPA, physical-device build, or App Store artifact. Flutter does not support release mode on the iOS Simulator. The script checks the simulator platform and arm64 slice, boots or waits for an available simulator, installs and launches by bundle ID, checks the returned PID after eight seconds, then terminates the app. It shuts down a simulator it booted. Use a disposable runner: installation can replace an existing simulator app with the same ID.
- Both zips preserve the original `.app` folder (typically `ClipVault.app` and `Runner.app`) via `ditto` and are tested with `unzip`. Extract with `ditto -x -k archive.zip destination` on macOS.
- A missing GUI login session skips only the macOS launch; no available compatible simulator skips only simulator smoke. Each skip emits a GitHub warning, **not** evidence of a successful launch. Missing build SDKs, failed builds, signature or archive checks, and failures during attempted launches, boot or installation are errors. Allow several minutes for a cold boot (five-minute boot limit).

These are startup checks, not UI or clipboard tests. They do not verify rendering, OCR, pasteboard permissions, persistence or physical-device behavior.
