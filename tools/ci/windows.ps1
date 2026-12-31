# Run from the repository root after flutter build windows --release.
[CmdletBinding()]
param(
    [string] $Source = 'apps/clipvault/build/windows/x64/runner/Release',
    [string] $Destination = 'dist',
    [switch] $Baseline
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem

function Find-InnoCompiler {
    foreach ($root in @("$env:LOCALAPPDATA\Programs", ${env:ProgramFiles(x86)}, $env:ProgramFiles)) {
        $compiler = Join-Path $root 'Inno Setup 6\ISCC.exe'
        if (Test-Path -LiteralPath $compiler -PathType Leaf) { return $compiler }
    }
    $command = Get-Command ISCC.exe -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    throw 'Install Inno Setup 6 (tested with 6.7.3).'
}

function Find-VisualCRuntime {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    $vs = & $vswhere -latest -products '*' -version '[17.0,18.0)' `
        -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if (!$vs) { throw 'Visual Studio 2022 with the x64 C++ tools is required.' }
    $versions = Get-ChildItem -LiteralPath "$vs\VC\Redist\MSVC" -Directory |
        Where-Object { $_.Name -match '^\d+\.\d+\.\d+(\.\d+)?$' } |
        Sort-Object { [version]$_.Name } -Descending
    foreach ($version in $versions) {
        $crt = Join-Path $version.FullName 'x64\Microsoft.VC143.CRT'
        if (Test-Path -LiteralPath $crt -PathType Container) { return $crt }
    }
    throw 'Missing the VS 2022 x64 VC143 redistributable CRT.'
}

function Write-PortableZip($Stage, $Path) {
    # Same compression, entry order and timestamps for both comparisons.
    $zip = [IO.Compression.ZipFile]::Open($Path, [IO.Compression.ZipArchiveMode]::Create)
    try {
        $files = Get-ChildItem -LiteralPath $Stage -File -Force -Recurse | Sort-Object FullName
        foreach ($file in $files) {
            $name = $file.FullName.Substring($Stage.Length + 1).Replace('\', '/')
            $entry = $zip.CreateEntry($name, [IO.Compression.CompressionLevel]::Optimal)
            $entry.LastWriteTime = [DateTimeOffset]'2000-01-01T00:00:00Z'
            $stream = $entry.Open()
            try {
                $reader = $file.OpenRead()
                try { $reader.CopyTo($stream) } finally { $reader.Dispose() }
            } finally {
                $stream.Dispose()
            }
        }
    } finally {
        $zip.Dispose()
    }
}

function Test-RunnerWindow($Directory) {
    $start = [Diagnostics.ProcessStartInfo]::new((Join-Path $Directory 'clipvault.exe'))
    $start.UseShellExecute = $false
    $start.WorkingDirectory = $Directory
    $runner = [Diagnostics.Process]::Start($start)
    try {
        # MainWindowHandle identifies a visible, unowned window in this process.
        $timer = [Diagnostics.Stopwatch]::StartNew()
        while ($true) {
            $runner.Refresh()
            if ($runner.HasExited) { throw "Runner exited before showing ClipVault: $($runner.ExitCode)" }
            if ($runner.MainWindowHandle -ne [IntPtr]::Zero -and $runner.MainWindowTitle -eq 'ClipVault') { break }
            if ($timer.Elapsed.TotalSeconds -ge 30) { throw 'No visible ClipVault main window within 30s.' }
            Start-Sleep -Milliseconds 100
        }
        if (!$runner.CloseMainWindow() -or !$runner.WaitForExit(10000) -or $runner.ExitCode -ne 0) {
            throw 'ClipVault did not close normally.'
        }
        Write-Host "Smoke passed: opened and closed ClipVault (PID $($runner.Id))."
    } finally {
        if (!$runner.HasExited) {
            $runner.Kill()
            $runner.WaitForExit()
        }
        $runner.Dispose()
    }
}

$sourceDir = (Resolve-Path -LiteralPath $Source).Path
$compiler = Find-InnoCompiler
$crt = Find-VisualCRuntime
Write-Host "Inno Setup: $compiler; Baseline: $Baseline"
Write-Host "CRT: $crt"

# Keep temporary and published files outside the payload, even on repeated runs.
$work = Join-Path $PSScriptRoot "..\..\apps\clipvault\build\wincheck\$([guid]::NewGuid())"
$stage = (New-Item -ItemType Directory -Path "$work\payload" -Force).FullName
try {
    # ClipVault has no native plugins. Don't inherit symbols, stale DLLs or tools.
    foreach ($file in 'clipvault.exe', 'flutter_windows.dll') {
        Copy-Item -LiteralPath "$sourceDir\$file" -Destination $stage
    }
    $data = (New-Item -ItemType Directory -Path "$stage\data").FullName
    foreach ($file in 'app.so', 'icudtl.dat', 'flutter_assets') {
        Copy-Item -LiteralPath "$sourceDir\data\$file" -Destination $data -Recurse -Force
    }
    # dumpbin /DEPENDENTS on the release runner, engine and MSVCP140.dll.
    foreach ($dll in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
        Copy-Item -LiteralPath "$crt\$dll" -Destination $stage
    }
    $payload = Get-ChildItem -LiteralPath $stage -File -Recurse -Force | Measure-Object Length -Sum
    Write-Host "Payload: $($payload.Count) files, $($payload.Sum) bytes"

    $zip = Join-Path $work 'ClipVault-windows-x64.zip'
    $setup = Join-Path $work 'ClipVault-windows-x64-setup.exe'
    Write-PortableZip $stage $zip
    [IO.Compression.ZipFile]::ExtractToDirectory($zip, "$work\unpacked")
    Test-RunnerWindow "$work\unpacked"

    $options = @("/O$work", "/DStageDir=$stage")
    if ($Baseline) { $options += '/DBaseline' }
    & $compiler @options "$PSScriptRoot\..\clipvault.iss"
    if ($LASTEXITCODE -ne 0) { throw "Inno Setup failed: $LASTEXITCODE" }

    $outDir = (New-Item -ItemType Directory -Path $Destination -Force).FullName
    foreach ($package in $setup, $zip) {
        $target = Join-Path $outDir (Split-Path $package -Leaf)
        Copy-Item -LiteralPath $package -Destination $target -Force
        Write-Host "$target : $((Get-Item -LiteralPath $target).Length) bytes"
    }
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force
}
