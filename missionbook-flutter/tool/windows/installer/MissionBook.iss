#ifndef BuildDir
  #error BuildDir is required
#endif
#ifndef AppVersion
  #error AppVersion is required
#endif
#ifndef BuildNumber
  #error BuildNumber is required
#endif
#ifndef OutputDir
  #error OutputDir is required
#endif
#ifdef TestPackage
  #define ProductName "MissionBook Installer Test"
  #define ProductId "{{486B591C-B47A-4249-BC4B-F8ADAE8B72D9}"
  #define ProductFolder "MissionBook-InstallerTest"
  #define OutputName "MissionBook-InstallerTest-" + AppVersion + "+" + BuildNumber
#else
  #define ProductName "MissionBook"
  #define ProductId "{{90BECF43-3152-4F61-BDBA-8B77CB2F455A}"
  #define ProductFolder "MissionBook"
  #define OutputName "MissionBook-Setup-" + AppVersion + "+" + BuildNumber + "-Windows-x64"
#endif

[Setup]
AppId={#ProductId}
AppName={#ProductName}
AppVersion={#AppVersion}+{#BuildNumber}
VersionInfoVersion={#AppVersion}.{#BuildNumber}
AppPublisher=MissionBook
DefaultDirName={localappdata}\Programs\{#ProductFolder}
UsePreviousAppDir=yes
UseSetupLdr=yes
DefaultGroupName={#ProductName}
DisableProgramGroupPage=yes
DisableDirPage=no
PrivilegesRequired=lowest
MinVersion=10.0.19041
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
WizardStyle=modern
WizardResizable=yes
SetupIconFile=..\..\..\windows\runner\resources\app_icon.ico
UninstallDisplayName={#ProductName}
UninstallDisplayIcon={app}\mission_book.exe
#ifdef TestPackage
AppMutex=Local\MissionBook.InstallerSmoke
CloseApplications=no
#else
AppMutex=Local\MissionBook.SingleInstance
CloseApplications=yes
CloseApplicationsFilter=mission_book.exe
#endif
RestartApplications=no
OutputDir={#OutputDir}
OutputBaseFilename={#OutputName}
Compression=lzma2/normal
SolidCompression=yes
InfoBeforeFile=ReleaseNotes.zh-CN.txt

[Languages]
Name: "chinesesimplified"; MessagesFile: "ChineseSimplified.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[CustomMessages]
chinesesimplified.AdditionalTasks=附加选项：
chinesesimplified.CreateDesktopShortcut=创建桌面快捷方式
english.AdditionalTasks=Additional options:
english.CreateDesktopShortcut=Create a desktop shortcut

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopShortcut}"; GroupDescription: "{cm:AdditionalTasks}"; Flags: unchecked

[Files]
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#ProductName}"; Filename: "{app}\mission_book.exe"; WorkingDir: "{app}"
Name: "{autodesktop}\{#ProductName}"; Filename: "{app}\mission_book.exe"; WorkingDir: "{app}"; Tasks: desktopicon

#ifndef TestPackage
[Run]
Filename: "{app}\mission_book.exe"; Description: "{cm:LaunchProgram,MissionBook}"; WorkingDir: "{app}"; Flags: postinstall nowait skipifsilent
Filename: "{app}\mission_book.exe"; WorkingDir: "{app}"; Flags: nowait skipifnotsilent; Check: IsAppUpdate

[Code]
function IsAppUpdate: Boolean;
begin
  Result := ExpandConstant('{param:MISSIONUPDATE|0}') = '1';
end;

function InitializeSetup: Boolean;
var
  Attempts: Integer;
begin
  Result := True;
  if not IsAppUpdate then Exit;
  for Attempts := 1 to 150 do begin
    if not CheckForMutexes('Local\MissionBook.SingleInstance') then Exit;
    Sleep(200);
  end;
  Result := False;
  MsgBox('Please close MissionBook and retry the update.', mbError, MB_OK);
end;
#endif
