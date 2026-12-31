# What got smaller, and what didn't

These are bytes read from actual local **release** outputs on Windows (Flutter 3.50.4, Dart 3.14.4). The baseline is the `5833b25` workspace; the second build includes the new tray, bulk selection, OCR and PNG integration in `ad06f75`. A debug APK is not a baseline. A different operating system, signing step, compiler or packaging version can change the bytes on GitHub.

| Artifact | Before, bytes | After, bytes | Change |
|:--|--:|--:|--:|
| Universal release APK | 52,378,698 | 22,695,158 | −56.67% |
| arm64-v8a release APK | 18,046,976 | 7,938,004 | −56.01% |
| armeabi-v7a release APK | 15,863,608 | 7,489,308 | −52.79% |
| x86_64 release APK | 19,364,650 | 8,161,710 | −57.85% |
| AAB, native symbols included | 51,979,488 | 49,264,956 | −5.22% |
| AAB, native symbols moved out of the new build | 51,979,488 | 22,940,349 | −55.87% |
| Windows runner EXE alone | 156,672 | 179,200 | **+14.38%** |
| Windows app including CRT and engine, extracted | 30,228,759 | 28,979,366 | −4.13% |
| Windows portable ZIP | 12,561,622 | 12,007,358 | −4.41% |
| Windows setup EXE | 11,110,897 | 10,631,149 | −4.32% |
| Web distribution, extracted | 42,910,355 | 17,765,998 | −58.60% |
| Web ZIP | 14,290,490 | 6,280,962 | −56.05% |
| Windows portable tar.xz | 9,433,396 | 9,058,188 | −3.98% |
| Web tar.xz | 5,673,908 | 3,401,528 | −40.05% |

**Smallest downloads.** The compact web archive is 76.20% smaller than the original ZIP, but that comparison combines two changes: payload selection and archive format. For the same new web content, XZ saves 45.84% compared with ZIP. The table compares like with like. XZ uses more CPU and memory during unpacking and may require a separate extractor; the app itself is identical. `python tools/compact.py dist/ClipVault-web.zip` (or the Windows portable ZIP) checks every decompressed file against its original bytes. Repeat on the two baseline ZIPs to reproduce the XZ rows.

## Interpretation

- **APK:** unsigned, before alignment and CI signing. Same ABI on both sides. R8 and resource shrinking are explicit; Dart debug info is split, unused icons tree-shaken and native libraries compressed for direct download. Android can extract native libraries during installation, so disk usage may grow. The single-ABI APKs avoid shipping two incompatible CPU targets. Going from a universal APK to ARM64 alone is not a like-for-like compression ratio.
- **AAB:** Flutter builds and checks the full bundle first. `tools/package.py android` moves only the optional native debug metadata to `build/symbols/android/native-symbols.zip` (26,114,686 bytes here), then compares every payload byte after repacking. Dart symbols and R8 mappings are separate. Keep matching symbols for crash diagnosis. The AAB is a distribution input; its size does not indicate how much Google Play would deliver to a device.
- **Windows:** the runner grew by 22,528 bytes with native features. The engine and application data must ship with it. MSVC optimizes for size with whole-program linking; Flutter debug info is separate. Both portable ZIPs use the same Deflate settings. Both installers include the same three CRT dependencies; the baseline uses Inno Setup 6.7.3 defaults and the new setup uses solid LZMA2. These figures include application changes, not just compressor differences.
- **Web:** both ZIPs use Deflate level 9. A JavaScript-only build doesn't load skwasm, wimp, web-paragraph variants or developer symbols. The distribution keeps both standard and Chromium CanvasKit, the fallback font, manifests and license notices. The loader uses local resources, not a CDN. The ZIP is not first-load network traffic: browsers choose one renderer. Serve JS and WASM with Brotli or gzip negotiation where available.
- **Runtime:** no packer, self-extracting executable wrapper, degraded image content, additional clip retention, or remotely downloaded OCR models. System OCR depends on the installed OS languages. No estimates for platforms without a paired baseline. A universal 50,000× ratio would mean fitting a 52 MB APK into about a kilobyte, not a viable target for an offline Flutter runtime.

## Reproduce

Keep the baseline in a separate checkout. With the same SDK run `flutter pub get`, `flutter build apk --release`, `flutter build apk --release --split-per-abi`, `flutter build appbundle --release`, `flutter build windows --release` and `flutter build web --release --no-web-resources-cdn` there. Preserve the APKs before overwriting outputs. Under the new checkout's `apps/clipvault/build/before/`, place the universal builds as `universal.apk` and `universal.aab`, the three `app-*-release.apk` files, the Windows release tree as `windows/`, and web output as `web/`. Use `tools/ci/windows.ps1` with `-Baseline` and `-Destination apps/clipvault/build/before/packages` as described in [Windows setup](windows-install.md), then `python tools/package.py baseline` from the root.

Build the new checkout with [the workflow commands](../.github/workflows/build.yml). For the extra universal comparison also build `flutter build apk --release --tree-shake-icons --split-debug-info=build/symbols/android` and save `build/app/outputs/flutter-apk/app-release.apk` as `build/universal.apk`. Run `python tools/compare.py` from the root. The comparison fails if required inputs are missing. Generated build directories do not belong in Git.
