#define AppName "Airloom"
#define AppVersion "0.4.6"
#define AppPublisher "Airloom contributors"
#define AppURL "https://github.com/chummumm/airloom"

[Setup]
AppId={{932A385B-F82E-4F87-986A-4D33FF37C5D1}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppURL}
AppSupportURL={#AppURL}/issues
DefaultDirName={autopf}\Airloom
DefaultGroupName=Airloom
PrivilegesRequired=admin
PrivilegesRequiredOverridesAllowed=commandline
UsePreviousPrivileges=yes
AllowNetworkDrive=no
AllowUNCPath=no
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.22000
OutputDir=..\dist
OutputBaseFilename=Airloom-{#AppVersion}-setup-x64
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
UninstallDisplayIcon={app}\Airloom.exe
CloseApplications=yes
RestartApplications=no
LicenseFile=..\LICENSE

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked
Name: "startup"; Description: "Start Airloom when I sign in"; Flags: unchecked

[Files]
Source: "..\native\Airloom\bin\x64\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
; This copy is available before replacing any installed files, including on an
; upgrade from a release which does not understand the graceful-exit protocol.
Source: "..\native\Airloom\bin\x64\Release\Airloom.Update.exe"; Flags: dontcopy

[Icons]
Name: "{group}\Airloom"; Filename: "{app}\Airloom.exe"
Name: "{autodesktop}\Airloom"; Filename: "{app}\Airloom.exe"; Tasks: desktopicon; Check: IsNewInstall

[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "Airloom"; ValueData: """{app}\Airloom.exe"" --background"; Tasks: startup; Check: IsNewUserInstall

[Run]
Filename: "{sys}\reg.exe"; Parameters: "{code:StartupParameters}"; Flags: runhidden runasoriginaluser; Tasks: startup; Check: IsNewMachineInstall
Filename: "{app}\Airloom.exe"; Description: "Open Airloom"; Flags: nowait postinstall skipifsilent runasoriginaluser

[Code]
var
  InstalledDir, InstalledVersion: String;

function GetDriveType(RootPath: String): LongWord;
  external 'GetDriveTypeW@kernel32.dll stdcall';
function GetPathAttributes(Path: String): LongWord;
  external 'GetFileAttributesW@kernel32.dll stdcall';

procedure InitializeWizard;
var
  Key: String;
begin
  Key := 'Software\Microsoft\Windows\CurrentVersion\Uninstall\' +
    ExpandConstant('{#SetupSetting("AppId")}') + '_is1';
  if RegQueryStringValue(HKA, Key, 'Inno Setup: App Path', InstalledDir) then
    RegQueryStringValue(HKA, Key, 'DisplayVersion', InstalledVersion);
end;

function IsNewInstall: Boolean;
begin
  Result := InstalledDir = '';
end;

function IsNewUserInstall: Boolean;
begin
  Result := IsNewInstall and not IsAdminInstallMode;
end;

function IsNewMachineInstall: Boolean;
begin
  Result := IsNewInstall and IsAdminInstallMode;
end;

function StartupParameters(Param: String): String;
begin
  Result := 'add HKCU\Software\Microsoft\Windows\CurrentVersion\Run /v Airloom /t REG_SZ /d ' +
    '"\"' + ExpandConstant('{app}\Airloom.exe') + '\" --background" /f';
end;

function MachinePathError(Path: String): String;
var
  Root, Parent: String;
  Attributes: LongWord;
begin
  Root := AddBackslash(ExtractFileDrive(Path));
  if (GetDriveType(Root) <> 3) or (CompareText(AddBackslash(Path), Root) = 0) then
  begin
    Result := 'Choose an application folder on a local fixed drive.';
    Exit;
  end;

  while CompareText(AddBackslash(Path), Root) <> 0 do
  begin
    Attributes := GetPathAttributes(Path);
    if (Attributes <> $FFFFFFFF) and
        (((Attributes and $10) = 0) or ((Attributes and $400) <> 0)) then
    begin
      Result := 'The installation path contains a file, link, or junction: ' + Path;
      Exit;
    end;
    Parent := ExtractFileDir(Path);
    if (Parent = '') or (Parent = Path) then
    begin
      Result := 'Choose an application folder on a local fixed drive.';
      Exit;
    end;
    Path := Parent;
  end;
  Result := '';
end;

function ShouldSkipPage(PageID: Integer): Boolean;
begin
  case PageID of
    wpWelcome, wpLicense, wpSelectDir, wpSelectProgramGroup, wpSelectTasks:
      Result := not IsNewInstall;
  else
    Result := False;
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  StartupCommand, Helper, ApplicationPath: String;
  ExitCode: Integer;
begin
  if CurUninstallStep = usUninstall then
  begin
    Helper := ExpandConstant('{app}\Airloom.Update.exe');
    ApplicationPath := ExpandConstant('{app}\Airloom.exe');
    if FileExists(Helper) and FileExists(ApplicationPath) then
      if Exec(Helper, '--request-exit "' + ApplicationPath + '"',
          '', SW_HIDE, ewWaitUntilTerminated, ExitCode) then
      begin
        Log('Airloom uninstall exit check: ' + IntToStr(ExitCode));
        { Another running copy owns different files. }
        if (ExitCode <> 0) and (ExitCode <> 11) then
          RaiseException('Exit Airloom from its tray menu, then run Uninstall again.');
      end;
  end;
  if CurUninstallStep = usPostUninstall then
    if RegQueryStringValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run',
        'Airloom', StartupCommand) then
      if CompareText(StartupCommand, '"' + ExpandConstant('{app}\Airloom.exe') +
          '" --background') = 0 then
        RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', 'Airloom');
end;

procedure CurPageChanged(CurPageID: Integer);
begin
  if (CurPageID = wpReady) and (not IsNewInstall) then
  begin
    WizardForm.PageNameLabel.Caption := 'Update Airloom';
    WizardForm.PageDescriptionLabel.Caption := 'Update the existing installation.';
    WizardForm.ReadyLabel.Caption := 'Click Update to continue.';
    WizardForm.ReadyMemo.Lines.Text :=
      'Installed version: ' + InstalledVersion + #13#10 +
      'Package version: {#AppVersion}' + #13#10#13#10 +
      'Installation folder:' + #13#10 + InstalledDir;
    WizardForm.ReadyMemo.Visible := True;
    WizardForm.NextButton.Caption := '&Update';
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Helper, Destination: String;
  ExitCode: Integer;
begin
  Result := '';
  Destination := RemoveBackslashUnlessRoot(ExpandFileName(ExpandConstant('{app}')));
  if (not IsNewInstall) and
      (CompareText(RemoveBackslashUnlessRoot(ExpandFileName(InstalledDir)),
       Destination) <> 0) then
  begin
    Result := 'Airloom is already installed in ' + InstalledDir +
      '. Run Setup for that folder to update it.';
    Exit;
  end;
  if IsAdminInstallMode then
  begin
    Result := MachinePathError(Destination);
    if Result <> '' then
      Exit;
  end;
  ExtractTemporaryFile('Airloom.Update.exe');
  Helper := ExpandConstant('{tmp}\Airloom.Update.exe');
  if not Exec(Helper, '--request-exit "' + ExpandConstant('{app}\Airloom.exe') + '"',
      '', SW_HIDE, ewWaitUntilTerminated, ExitCode) then
  begin
    Result := 'Cannot check whether Airloom has exited. Please exit Airloom from its tray menu and retry.';
    Exit;
  end;
  Log('Airloom graceful exit result: ' + IntToStr(ExitCode));
  case ExitCode of
    0: Result := '';
    10: Result := 'Airloom is still running. This older version cannot be closed automatically for an update. '
      + 'Right-click the Airloom icon in the taskbar notification area and choose "Exit Airloom", then retry. '
      + 'Closing its main window only hides it to the tray. No program files have been replaced.';
    11: Result := 'Another copy of Airloom is running from a different folder. Exit that copy from its tray menu, then retry.';
    12: Result := 'Airloom did not finish exiting within 15 seconds. No program files have been replaced. '
      + 'Wait for audio to stop, choose "Exit Airloom" from the tray, then retry.';
  else
    Result := 'Airloom may still be starting or exiting. Exit it from the tray, then retry. '
      + 'Setup will not replace files while its running state is uncertain.';
  end;
end;

