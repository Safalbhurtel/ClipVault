; tools/ci/windows.ps1 provides the clean payload and output directories.
#define AppVersion GetVersionNumbersString(StageDir + "\clipvault.exe")

[Setup]
AppId=app.clipvault.ClipVault
AppName=ClipVault
AppVersion={#AppVersion}
VersionInfoVersion={#AppVersion}
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
DefaultDirName={localappdata}\Programs\ClipVault
DisableProgramGroupPage=yes
UninstallDisplayIcon={app}\clipvault.exe
CloseApplications=no
OutputBaseFilename=ClipVault-windows-x64-setup
#ifndef Baseline
Compression=lzma2/ultra64
SolidCompression=yes
#endif

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#StageDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs

[Icons]
Name: "{userprograms}\ClipVault"; Filename: "{app}\clipvault.exe"; WorkingDir: "{app}"
Name: "{userdesktop}\ClipVault"; Filename: "{app}\clipvault.exe"; WorkingDir: "{app}"; Tasks: desktopicon
