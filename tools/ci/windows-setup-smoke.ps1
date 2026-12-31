# Only run in a disposable hosted Windows VM. Never touch an existing installation.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
  throw 'Run this on a disposable GitHub-hosted Windows runner only.'
}
$target = Join-Path $env:RUNNER_TEMP 'cv-installer-smoke'
if ((Test-Path $target) -or (Test-Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\app.clipvault.ClipVault_is1')) {
  throw 'Expected a clean test VM'
}
$setup = (Resolve-Path 'dist/ClipVault-windows-x64-setup.exe').Path
$flags = @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART')
$install = Start-Process -FilePath $setup -ArgumentList ($flags + @('/DIR="' + $target + '"')) -PassThru -Wait
if ($install.ExitCode -ne 0) { throw 'Setup failed' }
$zip = [IO.Compression.ZipFile]::OpenRead((Resolve-Path 'dist/ClipVault-windows-x64.zip').Path)
try {
  foreach ($entry in $zip.Entries) {
    $file = Join-Path $target $entry.FullName
    $stream = $entry.Open()
    try {
      $expected = (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash
      if ($expected -ne (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash) { throw "Payload mismatch: $file" }
    } finally { $stream.Dispose() }
  }
} finally { $zip.Dispose() }
$remove = Start-Process -FilePath "$target\unins000.exe" -ArgumentList $flags -Wait -PassThru
if ($remove.ExitCode -ne 0 -or (Test-Path "$target\clipvault.exe")) { throw 'Uninstall failed' }
Write-Host 'Windows installer: installation, file hashes, uninstall passed.'
