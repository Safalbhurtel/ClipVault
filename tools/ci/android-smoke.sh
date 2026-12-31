#!/usr/bin/env bash
# Disposable hosted runner only. Do not use an existing device or AVD.
set -euo pipefail
trap 'echo "::error::Android emulator failed at script line $LINENO"' ERR
[[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted ]] || exit 1
export PATH="$ANDROID_HOME/emulator:$ANDROID_HOME/platform-tools:$PATH"
export ANDROID_AVD_HOME="$RUNNER_TEMP/clipvault-avd"
mkdir -p "$ANDROID_AVD_HOME"
image='system-images;android-35;google_apis;x86_64'
sdkmanager 'emulator' 'platform-tools' "$image"
printf 'no\n' | avdmanager create avd -n cvtest -k "$image" --device pixel_6
# Grant the hosted build user access to hardware acceleration on this disposable VM.
sudo setfacl -m "u:$(id -un):rw" /dev/kvm
emulator -avd cvtest -no-window -no-audio -no-boot-anim -no-snapshot -no-metrics -gpu swiftshader_indirect -port 5580 > "$RUNNER_TEMP/cv-emulator.log" 2>&1 &
emu=$!
export ANDROID_SERIAL=emulator-5580
trap 'adb emu kill >/dev/null 2>&1 || kill "$emu" 2>/dev/null || true' EXIT
timeout 300 bash -c 'adb wait-for-device; until [[ $(adb shell getprop sys.boot_completed | tr -d "\r") == 1 ]]; do sleep 2; done'
adb install dist/ClipVault-x86_64.apk
package=app.clipvault.clipvault
adb shell input keyevent 82
adb shell am start -W -n "$package/.MainActivity" | grep 'Status: ok'
sleep 6
adb shell pidof "$package"
adb shell am start -W -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT 'https://github.com/Safalbhurtel/ClipVault' -n "$package/.MainActivity" | grep 'Status: ok'
sleep 4
adb shell pidof "$package"
adb shell am force-stop "$package"
echo 'Android emulator: install, launch and text share process smoke passed.'
