# Android signing

Run `bash tools/ci/android_sign.sh` from the repository root on a fresh `ubuntu-24.04` Actions runner **after** building the unsigned release APKs and bundle. The script does not build, install tools, publish artifacts, or change the inputs. Use JDK 17 (`keytool`, `jarsigner`), Python 3, OpenSSL, GNU utilities and Android SDK Build Tools 35 or newer. Set `ANDROID_HOME` (or `ANDROID_SDK_ROOT`); the latest installed stable Build Tools are selected automatically.

Paths relative to `apps/clipvault/build/app/outputs/`:

| Unsigned input | Verified output at repository root |
| --- | --- |
| `flutter-apk/app-arm64-v8a-release.apk` | `dist/ClipVault-arm64-v8a.apk` |
| `flutter-apk/app-armeabi-v7a-release.apk` | `dist/ClipVault-armeabi-v7a.apk` |
| `flutter-apk/app-x86_64-release.apk` | `dist/ClipVault-x86_64.apk` |
| `../../compact.aab` (run `python3 tools/package.py android` first) | `dist/ClipVault.aab` |

## Preview builds (default, no secrets)

Leave `ANDROID_SIGNING_MODE` unset or set it to `preview`. Supply **none** of the four signing inputs below. The script creates one random-password RSA key per invocation with a certificate labeled **ClipVault PREVIEW ONLY - Disposable Build Key**. All four artifacts share this key. The private key is discarded, not cached or uploaded. Mark the release and downloads **preview only**; filenames do not distinguish signing modes.

- A preview signature is **not proof of a stable publisher identity**. Never enroll this key with Google Play, submit the preview AAB for distribution, or use preview artifacts as production releases. The AAB is not directly installable.
- The package ID is the same as production. A different signing key normally prevents installing over another build, including a previous preview run or a production install. Use a separate test device. Ending the current session discards all clips. For side-loading, choose the APK matching the device ABI.

## Production releases (explicit opt-in)

Use `ANDROID_SIGNING_MODE=production` **only** in a trusted release job for a protected tag. The script checks `GITHUB_ACTIONS=true`, `GITHUB_REF_TYPE=tag`, a `refs/tags/…` ref, `GITHUB_REF_PROTECTED=true` and a `push` or `release` event. For `release`, only a published, non-draft, non-prerelease event can use production signing; a stable release event rejects preview mode. For a tag push the script cannot infer release intent: the workflow must select stable release tags and set production mode explicitly. Missing production credentials cause failure, never a fallback.

Supply these environment variables **only to the signing step** from a protected GitHub Environment:

| Variable | Value |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | Standard Base64 of the complete, user-managed JKS or PKCS#12 keystore, not a path. Base64 is not encryption. |
| `ANDROID_KEYSTORE_PASSWORD` | Keystore password. |
| `ANDROID_KEY_ALIAS` | Alias of the stable private-key entry. |
| `ANDROID_KEY_PASSWORD` | Private-key password; set it explicitly even when identical to the store password. |

Protect the tag pattern with repository rules, restrict the deployment environment to those tags, require approval, and review the tagged code and workflow before granting access. **Environment checks in a script are not a security boundary.** Do not expose secrets to pull requests, forks, build steps, or untrusted code. Keep the original key and passwords backed up securely outside CI. The script does not create, recover, rotate or pin a production identity. Confirm the expected certificate fingerprint independently before shipping. With Play App Signing the upload key may differ from the Play app signing key: APKs signed with the upload key generally cannot update Play installs.

## Checks and cleanup

- Each APK is aligned with `zipalign -P 16 4` **before** `apksigner` signing. The script checks alignment again, verifies the signature, compares the verified signer certificate byte-for-byte with the selected certificate using the Android SDK apksig library, and reads the package with `aapt2`. ZIP alignment alone does not establish 16 KB ELF compatibility or runtime support.
- The AAB is JAR-signed and verified with `jarsigner -verify -strict` against the same keystore alias. A small Python reader checks the base manifest's AAPT2 protobuf package attribute. All four package IDs must be `app.clipvault.clipvault`. Native `.so` paths must match exactly the named ABI per APK and all three under `base/lib/` in the bundle. These are packaging checks, not device tests or Play validation.
- Signing tools receive passwords through environment references, not command-line values. Do not enable shell tracing, print the environment or archive temporary paths. The script uses a private directory under `RUNNER_TEMP` (fallback `/tmp`), removes the keystore after signing, and cleans up on exit or catchable termination. Forced runner loss or `SIGKILL` cannot run traps; use disposable runners.
- Only the four verified files are moved into `dist/` after all checks pass. Start with clean output paths and upload only those files on success. A failed run does not remove artifacts from older runs.
