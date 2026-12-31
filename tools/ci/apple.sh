#!/usr/bin/env bash
# From the repository root, after flutter pub get in apps/clipvault.
set -Eeuo pipefail
trap 'echo "::error::Apple verification failed at script line $LINENO"' ERR
shopt -s nullglob

fail() { echo "::error::$*" >&2; exit 1; }
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]] || fail 'Expected an Apple Silicon macOS host'
[[ -f apps/clipvault/.dart_tool/package_config.json ]] || fail 'Run flutter pub get in apps/clipvault first'

dist="$PWD/dist"
mac_zip=ClipVault-macos-arm64.zip
ios_zip=ClipVault-ios-simulator.zip
mkdir -p "$dist"
rm -f "$dist/$mac_zip" "$dist/$ios_zip"
work=$(mktemp -d "$dist/.apple.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd apps/clipvault

# Product, executable and display names need not match (e.g. Runner.app).
app_in() {
  local dir=$1
  set -- "$dir"/*.app
  [[ $# == 1 && -d $1 ]] || fail "Expected exactly one application in $dir"
  printf '%s\n' "$1"
}

check_arm64() {
  local exe=$1
  [[ -s $exe && -f $exe ]] || fail "Missing executable: $exe"
  xcrun lipo "$exe" -verify_arch arm64
}

zip_app() {
  ditto -c -k --sequesterRsrc --keepParent "$1" "$work/$2"
  unzip -tq "$work/$2"
}

xcrun xcodebuild -version
xcrun --sdk iphonesimulator --show-sdk-version
FLUTTER_MACOS_ARM64_ONLY=true flutter build macos --release --no-pub
mac=$(app_in "$PWD/build/macos/Build/Products/Release")
mac_exe=$(plutil -extract CFBundleExecutable raw "$mac/Contents/Info.plist")
mac_bin="$mac/Contents/MacOS/$mac_exe"
[[ -x $mac_bin ]] || fail 'macOS runner cannot execute'
check_arm64 "$mac_bin"
check_arm64 "$mac/Contents/Frameworks/App.framework/Versions/A/App"
check_arm64 "$mac/Contents/Frameworks/FlutterMacOS.framework/FlutterMacOS"

# Restore the project's release sandbox entitlements even if Flutter disabled
# them for CI. Xcode signs nested code; sign only the outer app, then verify all.
codesign --force --sign - --timestamp=none --entitlements macos/Runner/Release.entitlements "$mac"
codesign --verify --deep --strict --verbose=2 "$mac"
if launchctl print "gui/$(id -u)" >/dev/null 2>&1; then
  python3 - "$mac_bin" <<'PY'
import subprocess, sys

with subprocess.Popen([sys.argv[1]]) as app:
    try:
        status = app.wait(timeout=8)
    except subprocess.TimeoutExpired:
        app.terminate()
        try:
            app.wait(timeout=5)
        except subprocess.TimeoutExpired:
            app.kill()
            raise SystemExit('::error::macOS app failed to terminate')
        print('macOS: runner survived 8 seconds.')
    else:
        raise SystemExit(f'::error::macOS app exited early (status {status})')
PY
else
  echo '::warning::No GUI login session; macOS launch smoke SKIPPED.'
fi
zip_app "$mac" "$mac_zip"

# Flutter supports debug on the simulator. Let Xcode apply its local simulator
# signature; neither a development team nor a device provisioning profile is used.
flutter build ios --release --no-codesign --no-pub
flutter build ios --simulator --debug --no-pub
ios=$(app_in "$PWD/build/ios/iphonesimulator")
plist="$ios/Info.plist"
ios_exe=$(plutil -extract CFBundleExecutable raw "$plist")
bundle_id=$(plutil -extract CFBundleIdentifier raw "$plist")
[[ $(plutil -extract CFBundleSupportedPlatforms.0 raw "$plist") == iPhoneSimulator ]] || fail 'Expected an iOS Simulator product'
check_arm64 "$ios/$ios_exe"

python3 - "$ios" "$bundle_id" <<'PY'
import json, os, subprocess, sys, time, tempfile

app, bundle = sys.argv[1:]

def sim(*args, timeout=90, check=True):
    # Simulator processes can inherit simctl's stdout. Waiting for a PIPE EOF
    # can hang for the app's entire lifetime even after simctl exited normally.
    with tempfile.TemporaryFile(mode='w+t') as output:
        subprocess.run(['xcrun', 'simctl', *args], check=check, timeout=timeout,
                       stdout=output, text=True)
        output.seek(0)
        return output.read().strip()

# Prefer the newest compatible installed iOS runtime, then an iPhone. Never
# address a physical device or guess an iPhone model from a runner image.
devices = json.loads(sim('list', 'devices', 'available', '--json'))['devices']
candidates = []
for runtime, models in devices.items():
    if '.iOS-' not in runtime:
        continue
    version = tuple(map(int, runtime.rsplit('.iOS-', 1)[1].split('-')))
    for model in models:
        if version >= (15,) and model['state'] in ('Shutdown', 'Booted'):
            candidates.append((version, model['name'].startswith('iPhone'), model['udid'], model))
if not candidates:
    print('::warning::No available iOS 15+ simulator; boot/install/launch smoke SKIPPED.')
    sys.exit(0)

version, _, udid, device = max(candidates)
print('Simulator:', device['name'], 'iOS', '.'.join(map(str, version)), udid, flush=True)
try:
    if device['state'] == 'Shutdown':
        sim('boot', udid, timeout=120)
    sim('bootstatus', udid, timeout=480)
    sim('install', udid, app, timeout=180)
    result = sim('launch', udid, bundle, timeout=240)
    print(result, flush=True)
    pid = int(result.splitlines()[-1].rsplit(':', 1)[-1].strip())
    if pid <= 0:
        raise SystemExit('::error::No simulator process ID')
    time.sleep(8)
    os.kill(pid, 0)  # CoreSimulator runs the app as a host process.
    sim('terminate', udid, bundle)
    print('iOS Simulator: installed, launched and survived 8 seconds.')
finally:
    if device['state'] == 'Shutdown':
        sim('shutdown', udid, check=False)
PY
zip_app "$ios" "$ios_zip"
mv "$work/$mac_zip" "$work/$ios_zip" "$dist/"
echo "Created $dist/$mac_zip and $dist/$ios_zip"
