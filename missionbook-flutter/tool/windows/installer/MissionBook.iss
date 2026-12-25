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
  #define UserDataProductFolder "Mission Book Installer Test"
  #define UserDataUsageFolder "MissionBook-InstallerTest"
  #define UserDataRegistryKey "Software\MissionBook-InstallerTest"
#else
  #define ProductName "MissionBook"
  #define ProductId "{{90BECF43-3152-4F61-BDBA-8B77CB2F455A}"
  #define ProductFolder "MissionBook"
  #define OutputName "MissionBook-Setup-" + AppVersion + "+" + BuildNumber + "-Windows-x64"
  #define UserDataProductFolder "Mission Book"
  #define UserDataUsageFolder "MissionBook"
  #define UserDataRegistryKey "Software\MissionBook"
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
chinesesimplified.UninstallDeleteUserDataPrompt=是否同时删除本机的 MissionBook 历史数据？%n%n点击“是”将永久删除数据库、附件、资料库、对话与开发运行环境、登录凭据、偏好设置、诊断日志、使用记录以及相关注册表和缓存目录，删除后无法恢复。%n%n点击“否”仅移除程序文件，保留以上历史数据，重新安装后仍可使用。
chinesesimplified.UninstallDeleteUserDataFailed=部分历史数据未能删除，请关闭 MissionBook 后手动删除以下位置：%n%1
english.AdditionalTasks=Additional options:
english.CreateDesktopShortcut=Create a desktop shortcut
english.UninstallDeleteUserDataPrompt=Also delete MissionBook historical data on this device?%n%nYes: permanently delete the database, attachments, library, conversations, runtime, sign-in credentials, preferences, diagnostic logs, usage records, and related registry and cache folders. This cannot be undone.%n%nNo: remove only the program files and keep the data for a future reinstall.
english.UninstallDeleteUserDataFailed=Some historical data could not be deleted. Close MissionBook and delete these locations manually:%n%1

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
#endif

[Code]
#ifndef TestPackage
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

function UserDataMainDirectory: String;
begin
  Result := ExpandConstant('{userappdata}\chat.liuxin\{#UserDataProductFolder}');
end;

function UserDataUsageDirectory: String;
begin
  Result := ExpandConstant('{userappdata}\{#UserDataUsageFolder}');
end;

function UserDataLocalDirectory: String;
begin
  Result := ExpandConstant('{localappdata}\{#UserDataUsageFolder}');
end;

function HasUserData: Boolean;
begin
  Result :=
    DirExists(UserDataMainDirectory) or
    DirExists(UserDataUsageDirectory) or
    DirExists(UserDataLocalDirectory) or
    RegKeyExists(HKEY_CURRENT_USER, '{#UserDataRegistryKey}');
end;

function ShouldDeleteUserData: Boolean;
var
  Choice: String;
begin
  // 显式参数优先：/DELETEDATA=1 删除，/DELETEDATA=0 保留；静默卸载默认保留。
  Choice := ExpandConstant('{param:DELETEDATA|}');
  if Choice = '1' then
  begin
    Result := True;
    Exit;
  end;
  if Choice = '0' then
  begin
    Result := False;
    Exit;
  end;
  if UninstallSilent or (not HasUserData) then
  begin
    Result := False;
    Exit;
  end;
  Result := MsgBox(
    CustomMessage('UninstallDeleteUserDataPrompt'),
    mbConfirmation,
    MB_YESNO or MB_DEFBUTTON2) = IDYES;
end;

function DeleteUserDataDirectory(const Target: String): Boolean;
begin
  Result := True;
  if not DirExists(Target) then Exit;
  Log('Deleting MissionBook user data: ' + Target);
  DelTree(Target, True, True, True);
  Result := not DirExists(Target);
end;

procedure DeleteUserData;
var
  Failed: String;
  ParentDir: String;
begin
  Failed := '';
  if not DeleteUserDataDirectory(UserDataMainDirectory) then
    Failed := Failed + #13#10 + UserDataMainDirectory;
  if not DeleteUserDataDirectory(UserDataUsageDirectory) then
    Failed := Failed + #13#10 + UserDataUsageDirectory;
  if not DeleteUserDataDirectory(UserDataLocalDirectory) then
    Failed := Failed + #13#10 + UserDataLocalDirectory;
  // 仅移除空的父目录，不触碰用户放在同级的备份等其他内容。
  ParentDir := ExpandConstant('{userappdata}\chat.liuxin');
  if RemoveDir(ParentDir) then
    Log('Removed empty data parent directory: ' + ParentDir);
  if RegKeyExists(HKEY_CURRENT_USER, '{#UserDataRegistryKey}') then
  begin
    Log('Deleting MissionBook user registry key: HKEY_CURRENT_USER\{#UserDataRegistryKey}');
    if not RegDeleteKeyIncludingSubkeys(HKEY_CURRENT_USER, '{#UserDataRegistryKey}') then
      Failed := Failed + #13#10 + 'HKEY_CURRENT_USER\{#UserDataRegistryKey}';
  end;
  if Failed = '' then
  begin
    Log('MissionBook user data deleted.');
    Exit;
  end;
  Log('MissionBook user data deletion incomplete: ' + Failed);
  if not UninstallSilent then
    MsgBox(
      FmtMessage(CustomMessage('UninstallDeleteUserDataFailed'), [Failed]),
      mbError,
      MB_OK);
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
    if ShouldDeleteUserData then
      DeleteUserData;
end;
