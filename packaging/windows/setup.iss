; Inno Setup 6: makes dist\EECaS-<version>-setup.exe of dist\EECaS.
;   iscc /DVersion=0.9.0 packaging\windows\setup.iss
[Setup]
AppId={{72C70D00-DB82-49B9-BD1F-433269F6C495}
AppName=EECaS
AppVersion={#Version}
AppPublisher=Sooraj Nhaloor
AppPublisherURL=https://github.com/nhaloorsooraj/EECaS
DefaultDirName={autopf}\EECaS
DefaultGroupName=EECaS
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
LicenseFile=..\..\LICENSE
SetupIconFile=..\..\app\icons\app.ico
UninstallDisplayIcon={app}\EECaS.exe
OutputDir=..\..\dist
OutputBaseFilename=EECaS-{#Version}-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Tasks]
Name: desktopicon; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked

[Files]
Source: "..\..\dist\EECaS\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\EECaS"; Filename: "{app}\EECaS.exe"
Name: "{autodesktop}\EECaS"; Filename: "{app}\EECaS.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\EECaS.exe"; Description: "{cm:LaunchProgram,EECaS}"; Flags: nowait postinstall skipifsilent
