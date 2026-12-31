# ClipVault for Windows x64

Choose **one** download for 64-bit Windows 10 or 11. Both include the Flutter engine, app data and the required Visual C++ runtime DLLs. You don't need Flutter or Visual Studio to run ClipVault.

These builds are **unsigned**. Windows may show an unknown or unverified publisher or a SmartScreen warning. Only use a release you trust. If a trusted release provides SHA-256 checksums, compare the download with `Get-FileHash .\ClipVault-windows-x64-setup.exe -Algorithm SHA256` (or use the ZIP filename). If you cannot verify the source, stop rather than disabling Windows protection.

- **Installer — `ClipVault-windows-x64-setup.exe`:** Close ClipVault first, then run Setup as your usual user. The default location is `%LOCALAPPDATA%\Programs\ClipVault`. Setup creates a Start menu shortcut and offers a desktop shortcut. Launch from Start. To update, close ClipVault and run the new installer. To remove it, open **Settings → Apps**, select **ClipVault**, then **Uninstall**.
- **Portable — `ClipVault-windows-x64.zip`:** Use **Extract All** into a new folder and run `clipvault.exe` there. Keep `data` and the DLLs alongside the executable. Don't run it from inside the ZIP. To update, extract the replacement into a fresh folder. To remove it, close the app and delete its extracted folder.

## Package a release

Use a Windows desktop session with PowerShell 5.1 or later, Visual Studio 2022 with Desktop development with C++ (including the x64 tools and redistributables), and Inno Setup 6 (tested with 6.7.3). Check the applicable Inno Setup and Microsoft redistribution licenses before publishing. The packaging script looks for `ISCC.exe` in the per-user installation, both Program Files locations, then `PATH`.

Build in `apps/clipvault` with `flutter build windows --release`. From the **repository root**, run:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File tools/ci/windows.ps1
```

This reads `apps/clipvault/build/windows/x64/runner/Release` and writes `dist/ClipVault-windows-x64-setup.exe` and `dist/ClipVault-windows-x64.zip`. No signing credentials are used. `-Source` selects another trusted release folder (the script runs its executable); `-Destination` changes the output directory. Use separate destinations to keep comparison runs from overwriting each other.

Both formats use the same clean staging directory under `apps/clipvault/build/wincheck`. It contains the app, engine, release AOT and ICU data, Flutter assets, and only `msvcp140.dll`, `vcruntime140.dll` and `vcruntime140_1.dll` from the VS 2022 x64 `Microsoft.VC143.CRT` redistributable. Windows supplies the Universal CRT. If adding native plugins or changing toolchains, recheck `dumpbin /DEPENDENTS` on the runner, engine and dependent DLLs and update the explicit file list.

The script extracts the ZIP and starts its native runner. It checks for a visible **ClipVault** main window within 30 seconds and requests a normal close, allowing 10 seconds for exit. It only controls the process it launched, never uses the clipboard and does not install the app. A failed smoke check or compiler error stops publication. For a separate installer check, use a clean Windows account, install normally, start from the shortcut, close the window and uninstall via Settings.

## Compare sizes

`-Baseline` leaves compression and solid mode at the installed Inno compiler's defaults. Without it, Setup uses solid `lzma2/ultra64`. The ZIP always uses .NET Optimal Deflate, sorted entries and fixed entry timestamps. Compare **bytes** from the script output, not rounded Explorer sizes. Use the same PowerShell/.NET, Inno Setup and CRT versions. For a compression-only comparison, package the **same** release directory twice:

```powershell
.\tools\ci\windows.ps1 -Source apps/clipvault/build/before/windows -Destination apps/clipvault/build/before/packages -Baseline
.\tools\ci\windows.ps1 -Source apps/clipvault/build/before/windows -Destination apps/clipvault/build/wincheck/optimized
```

Comparing the first command to a newly built default release instead measures **both** app changes and installer compression. ZIP differences in that case reflect the payload, not the Inno settings. The comparison targets file sizes, not byte-identical installer binaries.
