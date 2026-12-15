#ifndef AppVersion
  #define AppVersion "0.5.0"
#endif
#ifndef AppArchitecture
  #define AppArchitecture "amd64"
#endif
#ifndef ReleaseRoot
  #define ReleaseRoot "..\build\windows\x64\runner\Release"
#endif
#ifndef OutputRoot
  #define OutputRoot "..\dist"
#endif
[Setup]
SetupArchitecture=x64
AppId={{B8C34FA9-4E29-4F68-A979-EE813B3A1977}
AppName=Gullix
AppVersion={#AppVersion}
AppPublisher=Gullix
AppPublisherURL=https://2t2t.top
DefaultDirName={autopf}\Gullix
DefaultGroupName=Gullix
DisableProgramGroupPage=yes
PrivilegesRequired=admin
PrivilegesRequiredOverridesAllowed=dialog
UsePreviousPrivileges=yes
UsePreviousAppDir=yes
#if AppArchitecture == "arm64"
ArchitecturesAllowed=arm64
ArchitecturesInstallIn64BitMode=arm64
#else
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
#endif
MinVersion=10.0
OutputDir={#OutputRoot}
OutputBaseFilename=Gullix-Windows-{#AppArchitecture}-Setup
SetupIconFile=..\assets\branding\gullix.ico
UninstallDisplayIcon={app}\gullix_desktop.exe
LicenseFile=..\LICENSE
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no
[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional shortcuts:"; Flags: unchecked
[Files]
Source: "{#ReleaseRoot}\*"; DestDir: "{app}"; Excludes: "*.pdb,*.ilk,*.lib,*.exp"; Flags: ignoreversion recursesubdirs createallsubdirs
[Icons]
Name: "{group}\Gullix"; Filename: "{app}\gullix_desktop.exe"
Name: "{autodesktop}\Gullix"; Filename: "{app}\gullix_desktop.exe"; Tasks: desktopicon
[Run]
Filename: "{app}\gullix_desktop.exe"; WorkingDir: "{app}"; Description: "Launch Gullix"; Flags: shellexec nowait postinstall runasoriginaluser skipifsilent
[Code]
const
  RunKey = 'Software\Microsoft\Windows\CurrentVersion\Run';

procedure CurStepChanged(CurStep: TSetupStep);
var
  StartupCommand, LegacyPrefix: String;
begin
  if (CurStep <> ssPostInstall) or IsAdminInstallMode then
    Exit;

  { Keep Windows' startup approval when upgrading a per-user installation. }
  LegacyPrefix := ExpandConstant('"{win}\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -WindowStyle Hidden -EncodedCommand ');
  if RegQueryStringValue(HKCU, RunKey, 'Gullix', StartupCommand) and
     ((CompareText(StartupCommand, ExpandConstant('"{app}\gullix_desktop.exe"')) = 0) or
      (CompareText(Copy(StartupCommand, 1, Length(LegacyPrefix)), LegacyPrefix) = 0)) then
    RegWriteStringValue(HKCU, RunKey, 'Gullix', ExpandConstant('"{app}\gullix_startup.exe"'));
end;
