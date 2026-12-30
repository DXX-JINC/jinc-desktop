#include "product.g.iss"
#ifndef InstallSource
#define InstallSource "Vitro"
#endif
#ifndef IdentitySource
#define IdentitySource "notification-identity"
#endif

[Setup]
AppId={#ProductInstallerId}
AppName={#ProductDisplayName}
AppVersion={#AppVersion}
#if Copy(AppVersion, 1, 2) == "0."
AppVerName={#ProductDisplayName} {#AppVersion} Preview
#endif
VersionInfoVersion={#AppVersion}.0
AppPublisher={#ProductPublisher}
VersionInfoCompany={#ProductCompany}
DefaultDirName={localappdata}\Programs\{#ProductDisplayName}
#ifdef UnifiedSetup
DisableDirPage=yes
UsePreviousAppDir=no
#else
DisableDirPage=no
#endif
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.19041
SetupIconFile=..\..\assets\jinc.ico
UninstallDisplayIcon={app}\{#ProductCoreExecutable}
WizardStyle=modern
OutputDir=..\..\dist
OutputBaseFilename={#ProductProductName}-{#AppVersion}-win-x64-Setup
Compression=lzma2/fast
SolidCompression=yes
RestartApplications=no

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "zh"; MessagesFile: "compiler:Default.isl,zh.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked

[Files]
Source: "NotificationIdentity.ps1"; DestDir: "{app}"; Flags: ignoreversion
Source: "TrustNotifications.ps1"; Flags: dontcopy
Source: "..\..\dist\{#IdentitySource}\Notifications.cer"; Flags: dontcopy
Source: "..\..\dist\{#IdentitySource}\Notifications.msix"; Flags: dontcopy
#ifdef SharedFileList
#include SharedFileList
#else
Source: "..\..\dist\{#InstallSource}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs
#endif

[Registry]
Root: HKCU; Subkey: "Software\jinc桌面"; ValueType: string; ValueName: "InstallDir"; ValueData: "{app}"; Flags: uninsdeletevalue uninsdeletekeyifempty

[Icons]
Name: "{userprograms}\jinc桌面"; Filename: "{app}\{#ProductCoreExecutable}"; AppUserModelID: "{#ProductAppId}"; Flags: uninsneveruninstall
Name: "{userdesktop}\jinc桌面"; Filename: "{app}\{#ProductCoreExecutable}"; Tasks: desktopicon; Check: CanCreateDesktopLink; AppUserModelID: "{#ProductAppId}"; Flags: uninsneveruninstall

[Run]
Filename: "{app}\{#ProductCoreExecutable}"; Description: "{cm:LaunchProgram,jinc桌面}"; Flags: nowait postinstall skipifsilent; Check: ShouldOfferLaunch

[CustomMessages]
zh.TrustTitle=实时 Windows 通知（可选）
zh.TrustNote=选择是否让 jinc桌面 在任务栏显示 Windows 通知。
zh.TrustDetails=勾选后将请求管理员许可，临时将自签名证书加入本机“受信任人”，对本机所有用户生效。仅用于注册当前用户的通知身份包，注册结束即移除本次信任。不会加入根证书库。%n%nWindows 仍会单独控制通知访问权限。授权后，jinc桌面 在本机处理已启用来源的通知和角标。跳过此项可使用其他功能，升级时跳过将停用原有集成。%n%n仅在你信任安装包来源时勾选。
zh.TrustCheck=我同意临时信任该证书并启用实时通知(&N)
zh.RuntimeCompression=正在压缩并校验设置运行库…
en.RuntimeCompression=Compressing and checking runtime files...
zh.TrustFailed=实时通知未能配置。请检查管理员授权和包注册状态。其他功能仍可使用。
en.TrustTitle=Real-time Windows notifications (optional)
en.TrustNote=Choose whether jinc should show Windows notifications in the bar.
en.TrustDetails=With your approval, Setup requests administrator access to temporarily trust this self-signed certificate in Trusted People for all users. Setup removes this temporary trust after registering the notification package for your account. It does not add a trusted root.%n%nWindows controls notification access separately. jinc processes notifications and badges locally for enabled sources. Skipping this step disables the integration, including on upgrade. Other features still work.%n%nOnly proceed if you trust the source of this installer.
en.TrustCheck=I agree to temporarily trust this certificate and enable notifications (&N)
en.TrustFailed=Notification setup failed. Check administrator approval and package registration. Other features are still available.
zh.TermsTitle=用户协议
zh.TermsCheck=我已阅读并同意《jinc桌面使用与许可说明》(&A)
zh.PrivacyTitle=隐私政策
zh.PrivacyCheck=我已阅读并知悉《jinc桌面数据与隐私说明》(&P)
zh.Review=请阅读下方全文，勾选确认后继续。你也可以取消安装。
en.TermsTitle=User Agreement
en.TermsCheck=I have read and agree to the jinc Desktop Use and Licensing Notice (&A)
en.PrivacyTitle=Privacy Policy
en.PrivacyCheck=I have read and acknowledge the jinc Desktop Data and Privacy Notice (&P)
en.Review=Read the full text below. Check the box to proceed or cancel setup.
en.CleanupFailed=Could not clean up Windows integration. Close jinc桌面 and retry.
zh.CleanupFailed=卸载未完成，请关闭 jinc 后重试。可在 %TEMP% 查看 jinc-uninstall- 开头的日志。

[Code]
var
  TrustWarning: Boolean;
  TrustCheck: TNewCheckBox;
  TrustPage: TOutputMsgMemoWizardPage;

function CanCreateDesktopLink(): Boolean;
var
  Desktop, LinkPath, Target, Id: String;
  Explorer, Folder, Item, Shell, Link: Variant;
begin
  Result := False;
  Desktop := ExpandConstant('{userdesktop}');
  LinkPath := AddBackslash(Desktop) + 'jinc桌面.lnk';
  if not FileExists(LinkPath) then
  begin
    Result := not FileExists(ExpandConstant('{commondesktop}\jinc桌面.lnk'));
    Exit;
  end;
  try
    Explorer := CreateOleObject('Shell.Application');
    Folder := Explorer.NameSpace(Desktop);
    Item := Folder.ParseName('jinc桌面.lnk');
    Id := Item.ExtendedProperty('System.AppUserModel.ID');
    if CompareText(Id, '{#ProductAppId}') <> 0 then Exit;
    Shell := CreateOleObject('WScript.Shell');
    Link := Shell.CreateShortcut(LinkPath);
    Target := Link.TargetPath;
    Result := (Link.Arguments = '') and
      (CompareText(ExtractFileName(Target), '{#ProductCoreExecutable}') = 0);
  except
    Log('Cannot identify existing shortcut. Leaving it untouched.');
  end;
end;

function ShouldOfferLaunch(): Boolean;
begin
  Result := ExpandConstant('{param:LAUNCH|1}') <> '0';
end;

procedure InitializeWizard();
begin
  TrustPage := CreateOutputMsgMemoPage(wpWelcome, CustomMessage('TrustTitle'),
    CustomMessage('TrustNote'), '', '');
  TrustPage.RichEditViewer.Lines.Text := CustomMessage('TrustDetails') + #13#10#13#10 +
    'CN=Jinc Desktop Notifications' + #13#10 + 'SHA-256' + #13#10 + '{#CertificateHash}';
  TrustPage.RichEditViewer.Height := TrustPage.SurfaceHeight - ScaleY(38);
  TrustCheck := TNewCheckBox.Create(TrustPage);
  TrustCheck.Parent := TrustPage.Surface;
  TrustCheck.Top := TrustPage.SurfaceHeight - ScaleY(32);
  TrustCheck.Width := TrustPage.SurfaceWidth;
  TrustCheck.Height := ScaleY(30);
  TrustCheck.Caption := CustomMessage('TrustCheck');
  TrustCheck.Checked := not WizardSilent;
end;

function ConfigureNotifications(Enable: Boolean): Boolean;
var
  Code: Integer;
  Params: String;
begin
  if Enable then
  begin
    ExtractTemporaryFile('NotificationIdentity.ps1');
    ExtractTemporaryFile('TrustNotifications.ps1');
    ExtractTemporaryFile('Notifications.cer');
    ExtractTemporaryFile('Notifications.msix');
    Params := ExpandConstant('-File "{tmp}\NotificationIdentity.ps1" -Action Enable -InstallDir "{app}"') +
      ' -CertificateHash {#CertificateHash} -PackageHash {#PackageHash}';
  end
  else
    Params := ExpandConstant('-File "{app}\NotificationIdentity.ps1" -Action Remove -InstallDir "{app}"');
  Result := Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
    '-NoProfile -NonInteractive -ExecutionPolicy Bypass ' + Params,
    '', SW_HIDE, ewWaitUntilTerminated, Code) and (Code = 0);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  DataPath, AppPath: String;
begin
  Result := '';
  DataPath := Lowercase(AddBackslash(GetEnv('JINC_SETUP_DATA')));
  AppPath := Lowercase(AddBackslash(ExpandConstant('{app}')));
  if (GetEnv('JINC_SETUP_DATA') <> '') and ((Pos(DataPath, AppPath) = 1) or (Pos(AppPath, DataPath) = 1)) then
  begin
    Result := '请将个人数据和程序安装在两个独立目录中。';
    exit;
  end;
#ifdef UnifiedSetup
  if FileExists(ExpandConstant('{app}\Vitro.exe')) or
     FileExists(ExpandConstant('{app}\Jinc.exe')) or
     FileExists(ExpandConstant('{app}\package-manifest.json')) then
    Result := 'An existing installation was found in this folder. Cancel Setup and resolve its installation registration before upgrading.';
#else
  if FileExists(ExpandConstant('{app}\Vitro.exe')) then
    Result := 'Legacy version detected. Please update using jinc-{#AppVersion}-win-x64-Update.exe first to preserve the existing installation.';
#endif
end;

var
  LastReported: Integer;

procedure ReportFresh(Percent: Integer);
begin
  if WizardSilent and (GetEnv('JINC_FRESH_UI') = '1') and (Percent > LastReported) then
  begin
    LastReported := Percent;
    SaveStringToFile(ExpandConstant('{src}\fresh-progress.txt'), IntToStr(Percent), False);
  end;
end;

procedure CurInstallProgressChanged(CurProgress, MaxProgress: Integer);
begin
  if MaxProgress > 0 then
    ReportFresh(22 + CurProgress div ((MaxProgress div 54) + 1));
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  Code: Integer;
  DataRoot: String;
begin
  if CurStep = ssPostInstall then
  begin
    ReportFresh(77);
    if (GetEnv('JINC_SETUP_COMPACT') = '1') and FileExists(ExpandConstant('{app}\Settings\Maintenance\CompactRuntime.ps1')) then
    begin
      WizardForm.StatusLabel.Caption := CustomMessage('RuntimeCompression');
      if not Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
        '-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "' + ExpandConstant('{app}\Settings\Maintenance\CompactRuntime.ps1') +
        '" -ProgramFolder "' + ExpandConstant('{app}') + '"', '', SW_HIDE, ewWaitUntilTerminated, Code) then
        Log('Optional runtime compression not available')
      else if Code <> 0 then
        Log('Optional runtime compression failed: ' + IntToStr(Code));
    end;
    ReportFresh(86);
    DataRoot := GetEnv('JINC_SETUP_DATA');
    if (DataRoot <> '') and FileExists(ExpandConstant('{app}\Settings\Maintenance\Storage.ps1')) then
    begin
      if (Pos('"', DataRoot) > 0) or not Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
        '-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "' + ExpandConstant('{app}\Settings\Maintenance\Storage.ps1') +
        '" -Destination "' + DataRoot + '" -ProgramFolder "' + ExpandConstant('{app}') + '"',
        '', SW_HIDE, ewWaitUntilTerminated, Code) or (Code <> 0) then
        RaiseException('无法准备个人数据目录，请检查权限、可用空间及目标路径。原数据仍保留。');
    end;
    ReportFresh(94);
    if WizardSilent and (GetEnv('JINC_FRESH_UI') = '1') then Exit;
    if not ConfigureNotifications(TrustCheck.Checked) then
    begin
      TrustWarning := True;
      if WizardSilent then SaveStringToFile(ExpandConstant('{src}\fresh-warning.txt'), '1', False);
    end;
  end;
end;

procedure CurPageChanged(CurPageID: Integer);
begin
  if CurPageID <> wpFinished then Exit;
  with WizardForm.ProgressGauge do
  begin
    Parent := WizardForm.FinishedPage;
    Left := WizardForm.FinishedLabel.Left;
    Width := WizardForm.FinishedLabel.Width;
    Top := Parent.ClientHeight - Height - ScaleY(12);
    Position := Max;
    Visible := True;
  end;
  if TrustWarning then
    WizardForm.FinishedLabel.Caption := CustomMessage('TrustFailed');
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Code: Integer;
  DataOption: String;
begin
  if CurUninstallStep = usUninstall then
  begin
    DataOption := ' -KeepData';
    if not UninstallSilent then
    begin
      if MsgBox('是否保留 jinc 个人数据？' + #13#10 + #13#10 +
        '是：保留个人设置、账号、插件和备份。' + #13#10 +
        '否：查看清单，再确认删除。', mbConfirmation, MB_YESNO) = IDNO then
        DataOption := ' -ReviewData';
    end;
    UninstallProgressForm.StatusLabel.Caption := '正在注销 jinc 通知服务…';
    UninstallProgressForm.ProgressBar.Position := UninstallProgressForm.ProgressBar.Max div 10;
    if not ConfigureNotifications(False) then
    begin
      SuppressibleMsgBox(CustomMessage('CleanupFailed'), mbError, MB_OK, IDOK);
      Abort;
    end;
    UninstallProgressForm.StatusLabel.Caption := '正在退出 jinc 并校验程序文件，请留意数据确认窗口…';
    UninstallProgressForm.ProgressBar.Position := UninstallProgressForm.ProgressBar.Max div 4;
    if not Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
      ExpandConstant('-NoProfile -STA -NonInteractive -ExecutionPolicy Bypass -File "{app}\Uninstall.ps1" -Confirmed -Quiet -IntegrationOnly') + DataOption,
      '', SW_HIDE, ewWaitUntilTerminated, Code) or (Code <> 0) then
    begin
      SuppressibleMsgBox(CustomMessage('CleanupFailed'), mbError, MB_OK, IDOK);
      Abort;
    end;
  end;
end;
