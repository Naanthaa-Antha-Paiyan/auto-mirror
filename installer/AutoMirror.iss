#ifndef MyAppVersion
  #define MyAppVersion "1.0.0"
#endif

#ifndef StageDir
  #define StageDir "..\build\stage"
#endif

[Setup]
AppId={{7E4B2F8A-3C91-4D56-9B0A-8F2E1D4C6A35}
AppName=Auto Mirror
AppVersion={#MyAppVersion}
AppVerName=Auto Mirror {#MyAppVersion}
AppPublisher=Auto Mirror
AppPublisherURL=https://github.com/Naanthaa-Antha-Paiyan/auto-mirror
AppSupportURL=https://github.com/Naanthaa-Antha-Paiyan/auto-mirror/issues
AppUpdatesURL=https://github.com/Naanthaa-Antha-Paiyan/auto-mirror/releases/latest
DefaultDirName={localappdata}\Programs\AutoMirror
DefaultGroupName=Auto Mirror
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\dist
OutputBaseFilename=AutoMirror-Setup-{#MyAppVersion}
SetupIconFile=..\assets\automirror.ico
UninstallDisplayIcon={app}\assets\automirror.ico
UninstallDisplayName=Auto Mirror
WizardImageFile=..\assets\wizard-side.bmp
WizardSmallImageFile=..\assets\wizard-small.bmp
WizardImageStretch=yes
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "autostart"; Description: "Start Auto Mirror automatically at logon"; GroupDescription: "Startup:"

[Files]
Source: "{#StageDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
; When autostart is unchecked, provide a direct Start Menu shortcut to the watcher.
; When autostart is checked, Install.ps1 creates the Start Menu shortcut pointing at the scheduled task.
Name: "{autoprograms}\Auto Mirror"; Filename: "{sys}\conhost.exe"; Parameters: "--headless powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File ""{app}\AutoMirror.ps1"""; IconFilename: "{app}\assets\automirror.ico"; Comment: "Start the Auto Mirror watcher"; Tasks: not autostart

[Run]
; Register logon scheduled task (and Start Menu shortcut) when autostart is checked.
Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\Install.ps1"" -SkipPair -NoStart"; Tasks: autostart; Flags: runhidden waituntilterminated; StatusMsg: "Registering startup task..."
; Post-install optional actions
Filename: "{sys}\conhost.exe"; Parameters: "--headless powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File ""{app}\AutoMirror.ps1"""; Description: "Launch Auto Mirror now"; Flags: nowait postinstall skipifsilent
Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -NoExit -File ""{app}\Add-Phone.ps1"""; Description: "Pair an Android phone now (plug in via USB)"; Flags: nowait postinstall skipifsilent unchecked

[UninstallRun]
Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\Uninstall.ps1"" -Quiet"; Flags: runhidden waituntilterminated; RunOnceId: "AutoMirrorUninstall"

[Code]
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  UninstallScript: String;
  ResultCode: Integer;
begin
  Result := '';
  UninstallScript := ExpandConstant('{app}\Uninstall.ps1');
  if FileExists(UninstallScript) then
  begin
    Exec(
      'powershell.exe',
      '-NoProfile -ExecutionPolicy Bypass -File "' + UninstallScript + '" -Quiet',
      '',
      SW_HIDE,
      ewWaitUntilTerminated,
      ResultCode
    );
  end;
end;
