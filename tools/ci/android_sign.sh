#!/usr/bin/env bash
# Run from the repository root after both unsigned Flutter release builds.
set +x
set -euo pipefail
umask 077
trap 'echo "::error::Android signing stopped at script line $LINENO"' ERR

fail() { printf '::error::Android signing: %s\n' "$1" >&2; exit 1; }

# Do not pass signing inputs to unrelated child processes.
export -n ANDROID_KEYSTORE_BASE64 ANDROID_KEYSTORE_PASSWORD ANDROID_KEY_ALIAS ANDROID_KEY_PASSWORD
mode=${ANDROID_SIGNING_MODE-preview}
case "$mode" in
  preview)
    [[ -z ${ANDROID_KEYSTORE_BASE64:-}${ANDROID_KEYSTORE_PASSWORD:-}${ANDROID_KEY_ALIAS:-}${ANDROID_KEY_PASSWORD:-} ]] ||
      fail 'Do not supply signing credentials in preview mode.'
    ;;
  production)
    [[ ${GITHUB_ACTIONS:-} == true && ${GITHUB_REF_TYPE:-} == tag &&
       ${GITHUB_REF:-} == refs/tags/?* && ${GITHUB_REF_PROTECTED:-} == true &&
       ( ${GITHUB_EVENT_NAME:-} == push || ${GITHUB_EVENT_NAME:-} == release ) ]] ||
      fail 'Production requires a protected release tag push or release event in GitHub Actions.'
    [[ -n ${ANDROID_KEYSTORE_BASE64:-} && -n ${ANDROID_KEYSTORE_PASSWORD:-} &&
       -n ${ANDROID_KEY_ALIAS:-} && -n ${ANDROID_KEY_PASSWORD:-} ]] ||
      fail 'Production requires all four Android signing inputs. See docs/signing.md.'
    [[ $ANDROID_KEY_ALIAS != -* ]] || fail 'Invalid key alias.'
    ;;
  *) fail 'ANDROID_SIGNING_MODE must be preview or production.' ;;
esac

# A stable GitHub release must never silently fall back to a preview certificate.
if [[ ${GITHUB_EVENT_NAME:-} == release ]]; then
  python3 - "$mode" <<'PY'
import json, os, sys
with open(os.environ['GITHUB_EVENT_PATH']) as f:
    event = json.load(f)
release = event['release']
if sys.argv[1] == 'production':
    if event['action'] != 'published' or release['prerelease'] or release['draft']:
        sys.exit('Production signing requires a published stable release.')
elif not release['prerelease']:
    sys.exit('Refusing preview signing for a stable release.')
PY
fi

abis=(arm64-v8a armeabi-v7a x86_64)
package=app.clipvault.clipvault
outputs=apps/clipvault/build/app/outputs
bundle=apps/clipvault/build/compact.aab
[[ -s $bundle ]] || fail "Missing $bundle"
for abi in "${abis[@]}"; do
  [[ -s $outputs/flutter-apk/app-$abi-release.apk ]] || fail "Missing $abi release APK."
done

sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
[[ -n $sdk ]] || fail 'Set ANDROID_HOME or ANDROID_SDK_ROOT.'
# Prefer the latest stable SDK Build Tools, not an installed release candidate.
build_tools=$(find "$sdk/build-tools" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' |
  grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -n 1) || fail 'No stable Android Build Tools found.'
(( ${build_tools%%.*} >= 35 )) || fail 'Android Build Tools 35 or newer required.'
bin=$sdk/build-tools/$build_tools
[[ -s $bin/lib/apksigner.jar ]] || fail 'Missing APK signing toolkit.'
for tool in zipalign aapt2; do
  [[ -x $bin/$tool ]] || fail "Missing $tool in Android Build Tools $build_tools."
done

work=$(mktemp -d "${RUNNER_TEMP:-/tmp}/clipvault-sign.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
store=$work/signing.keystore

# Passwords go only to the signing tools, never on the command line. Suppress
# diagnostics that could echo sensitive input; callers report the failed step.
with_key() {
  ANDROID_KEYSTORE_PASSWORD=$ANDROID_KEYSTORE_PASSWORD ANDROID_KEY_PASSWORD=$ANDROID_KEY_PASSWORD \
    "$@" </dev/null 2>/dev/null
}

if [[ $mode == preview ]]; then
  echo 'WARNING: PREVIEW ONLY — one disposable certificate for this build. Not for distribution as a stable release.' >&2
  ANDROID_KEY_ALIAS=clipvault-preview
  ANDROID_KEYSTORE_PASSWORD=$(openssl rand -hex 32)
  ANDROID_KEY_PASSWORD=$ANDROID_KEYSTORE_PASSWORD
  with_key keytool -genkeypair -noprompt -keystore "$store" -storetype PKCS12 \
    -alias "$ANDROID_KEY_ALIAS" -keyalg RSA -keysize 3072 -validity 365 \
    -dname 'CN=ClipVault PREVIEW ONLY - Disposable Build Key, O=ClipVault Preview' \
    -storepass:env ANDROID_KEYSTORE_PASSWORD -keypass:env ANDROID_KEY_PASSWORD >/dev/null ||
    fail 'Could not generate preview certificate.'
else
  printf '%s' "$ANDROID_KEYSTORE_BASE64" | base64 --decode >"$store" 2>/dev/null || fail 'Invalid keystore encoding.'
  unset ANDROID_KEYSTORE_BASE64
fi

store_args=(-keystore "$store" -storepass:env ANDROID_KEYSTORE_PASSWORD)
cert=$(with_key keytool -exportcert "${store_args[@]}" -alias "$ANDROID_KEY_ALIAS" | sha256sum) ||
  fail 'Cannot read signing certificate.'
cert=${cert%% *}

artifacts=()
for abi in "${abis[@]}"; do
  apk=$work/ClipVault-$abi.apk
  "$bin/zipalign" -P 16 4 "$outputs/flutter-apk/app-$abi-release.apk" "$work/aligned-$abi.apk"
  with_key java -jar "$bin/lib/apksigner.jar" sign --ks "$store" --ks-key-alias "$ANDROID_KEY_ALIAS" \
    --ks-pass env:ANDROID_KEYSTORE_PASSWORD --key-pass env:ANDROID_KEY_PASSWORD \
    --v4-signing-enabled false --out "$apk" "$work/aligned-$abi.apk" >/dev/null ||
    fail "Signing failed for $abi."
  "$bin/zipalign" -c -P 16 4 "$apk"
  report=$(java -jar "$bin/lib/apksigner.jar" verify --print-certs "$apk" 2>/dev/null) || fail "Invalid $abi signature."
  digest=$(sed -n 's/^Signer #[0-9]* certificate SHA-256 digest: //p' <<<"$report")
  [[ $digest == "$cert" ]] || fail "Unexpected $abi signer."
  id=$("$bin/aapt2" dump badging "$apk" | sed -n "s/^package: name='\([^']*\)'.*/\1/p")
  [[ $id == "$package" ]] || fail "Unexpected $abi package ID."
  artifacts+=("$apk")
done

aab=$work/ClipVault.aab
with_key jarsigner "${store_args[@]}" -keypass:env ANDROID_KEY_PASSWORD -sigfile CLIPVLT \
  -signedjar "$aab" "$bundle" "$ANDROID_KEY_ALIAS" >/dev/null || fail 'AAB signing failed.'
with_key jarsigner -verify -strict "${store_args[@]}" "$aab" "$ANDROID_KEY_ALIAS" >/dev/null ||
  fail 'AAB verification against the signing alias failed.'
unset ANDROID_KEYSTORE_PASSWORD ANDROID_KEY_PASSWORD ANDROID_KEY_ALIAS
rm -f -- "$store"
artifacts+=("$aab")

# AAB manifests are AAPT2 Resources.proto XmlNode messages, not APK binary
# XML. Read only the root attributes, without downloading bundletool in CI.
python3 - "$work" "$package" "${abis[@]}" <<'PY'
from io import BytesIO
from pathlib import Path
import sys
from zipfile import ZipFile

root, package, *abis = sys.argv[1:]

def varint(stream):
    value = 0
    for shift in range(0, 70, 7):
        byte = stream.read(1)[0]
        value |= (byte & 127) << shift
        if byte < 128:
            return value
    raise ValueError('Invalid AAB manifest varint')

def fields(data, number):
    stream = BytesIO(data)
    while stream.tell() < len(data):
        tag = varint(stream)
        wire = tag & 7
        if wire == 0:
            varint(stream)
        elif wire in (1, 2, 5):
            size = varint(stream) if wire == 2 else {1: 8, 5: 4}[wire]
            value = stream.read(size)
            if len(value) != size:
                raise ValueError('Truncated AAB manifest')
            if wire == 2 and tag >> 3 == number:
                yield value
        else:
            raise ValueError('Unsupported AAB manifest wire type')

def check_abis(archive, prefix, expected):
    actual = {name[len(prefix):].split('/')[0] for name in archive.namelist()
              if name.startswith(prefix) and name.endswith('.so')}
    if actual != expected:
        sys.exit(f'Unexpected native ABIs in {Path(archive.filename).name}: {sorted(actual)}')

for abi in abis:
    with ZipFile(Path(root) / f'ClipVault-{abi}.apk') as apk:
        check_abis(apk, 'lib/', {abi})
with ZipFile(Path(root) / 'ClipVault.aab') as bundle:
    check_abis(bundle, 'base/lib/', set(abis))
    manifest, = fields(bundle.read('base/manifest/AndroidManifest.xml'), 1)
    ids = [value for attr in fields(manifest, 4) if list(fields(attr, 2)) == [b'package']
           and not any(fields(attr, 1)) for value in fields(attr, 3)]
    if list(fields(manifest, 3)) != [b'manifest'] or ids != [package.encode()]:
        sys.exit('Unexpected AAB package ID.')
PY

mkdir -p dist
mv -t dist -- "${artifacts[@]}"
printf 'Verified %s signing: %s, three split APKs and one AAB in dist/.\n' "$mode" "$package"
