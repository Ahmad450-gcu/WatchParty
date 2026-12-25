; Makes the Windows installer with Inno Setup 6:
;   iscc /DVersion=1.0.0 "/DRuntime=<folder with vcruntime140.dll>" installer.iss
; It installs for the current user only, so no administrator is needed.
#ifndef Version
  #define Version "0.1.0"
#endif

[Setup]
AppId={{8C1B5B0E-6E0C-4E0B-9B0C-2D4F6B6B7A51}
AppName=WatchParty
AppVersion={#Version}
AppPublisher=WatchParty
AppPublisherURL=https://github.com/Ahmad450-gcu/WatchParty
DefaultDirName={localappdata}\Programs\WatchParty
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
OutputDir=..\build\installer
OutputBaseFilename=WatchParty-{#Version}-windows-setup
SetupIconFile=runner\resources\app_icon.ico
UninstallDisplayIcon={app}\watchparty.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes

[Tasks]
Name: desktopicon; Description: "Put an icon on the desktop"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs
#ifdef Runtime
Source: "{#Runtime}\msvcp140*.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Runtime}\vcruntime140*.dll"; DestDir: "{app}"; Flags: ignoreversion
#endif

[Icons]
Name: "{autoprograms}\WatchParty"; Filename: "{app}\watchparty.exe"
Name: "{autodesktop}\WatchParty"; Filename: "{app}\watchparty.exe"; Tasks: desktopicon

[Registry]
; The app adds its invitation links itself. This removes them again.
Root: HKCU; Subkey: "Software\Classes\watchparty"; Flags: dontcreatekey uninsdeletekey

[Run]
Filename: "{app}\watchparty.exe"; Description: "Open WatchParty"; Flags: nowait postinstall skipifsilent
