; EGI MFG Server installer (EGI-MFG-Server-Setup.exe). Built by ..\..\build.ps1 (output goes to the Server folder).
; Install it on the PC that will host the board. It bundles the client installer,
; which PCs download from http://<server>/setup.

#define AppVersion "2.1"
#define OldTask "EGI Priority Queue"

[Setup]
AppId={{2C8B5E41-7A9F-4D36-8E2B-5F0C9A1D7E32}
AppName=EGI MFG Server
AppVersion={#AppVersion}
AppVerName=EGI MFG Server {#AppVersion}
AppPublisher=EGI
DefaultDirName={autopf}\EGI MFG Server
DefaultGroupName=EGI MFG Server
DisableProgramGroupPage=yes
PrivilegesRequired=admin
OutputDir=..
OutputBaseFilename=EGI-MFG-Server-Setup
SetupIconFile=app\egi.ico
UninstallDisplayIcon={app}\EGI-MFG-Server.exe
UninstallDisplayName=EGI MFG Server
WizardStyle=modern
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=no

[Messages]
WelcomeLabel2=This installs the EGI MFG Server on this PC. It reads open work orders from AIMS and serves the Priority Queue, Services & Rentals board, Floor TV and Production Calendar to the network.%n%nThe server runs in the background from boot, announces its name on the network, and offers the EGI MFG app to other PCs.

[Files]
Source: "..\..\build\server\EGI-MFG-Server\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "server-setup.ps1"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\..\Client\EGI-MFG-Setup.exe"; DestDir: "{app}\_internal\downloads"; Flags: ignoreversion

[Icons]
Name: "{group}\EGI MFG"; Filename: "{app}\EGI-MFG-Server.exe"; Comment: "Open the Priority Queue"
Name: "{group}\EGI MFG Server Admin"; Filename: "{app}\EGI-MFG-Server.exe"; Parameters: "--admin"; Comment: "Network name, HTTPS, AIMS connection, restart"
Name: "{group}\EGI MFG Floor TV"; Filename: "{app}\EGI-MFG-Server.exe"; Parameters: "--page /tv"
Name: "{group}\EGI MFG Services & Rentals"; Filename: "{app}\EGI-MFG-Server.exe"; Parameters: "--page /services"
Name: "{group}\EGI MFG Calendar"; Filename: "{app}\EGI-MFG-Server.exe"; Parameters: "--page /calendar"
Name: "{group}\EGI MFG Server Data"; Filename: "{commonappdata}\EGI-MFG"
Name: "{autodesktop}\EGI MFG"; Filename: "{app}\EGI-MFG-Server.exe"; Tasks: desktop

[Tasks]
Name: "desktop"; Description: "Put an EGI MFG icon on the desktop"

[Run]
Filename: "{app}\EGI-MFG-Server.exe"; Parameters: "--admin"; Description: "Open the Server Admin page"; Flags: postinstall nowait skipifsilent runasoriginaluser

[UninstallRun]
Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\server-setup.ps1"" -Uninstall"; Flags: runhidden waituntilterminated; RunOnceId: "RemoveServer"

[Code]
var
  NetPage: TInputQueryWizardPage;
  ImportPage: TInputQueryWizardPage;
  BrowseButton: TNewButton;
  ReplaceOld: Boolean;

function TaskExists(Name: String): Boolean;
var Code: Integer;
begin
  Result := Exec(ExpandConstant('{sys}\schtasks.exe'), '/Query /TN "' + Name + '"', '', SW_HIDE, ewWaitUntilTerminated, Code) and (Code = 0);
end;

function HasOdbcDriver: Boolean;
begin
  Result := RegKeyExists(HKLM64, 'SOFTWARE\ODBC\ODBCINST.INI\ODBC Driver 18 for SQL Server') or
            RegKeyExists(HKLM64, 'SOFTWARE\ODBC\ODBCINST.INI\ODBC Driver 17 for SQL Server');
end;

procedure BrowseClick(Sender: TObject);
var Dir: String;
begin
  Dir := ImportPage.Values[0];
  if BrowseForFolder('Folder with the old board data (state.json, events.json):', Dir, False) then
    ImportPage.Values[0] := Dir;
end;

procedure InitializeWizard;
begin
  ReplaceOld := TaskExists('{#OldTask}');

  NetPage := CreateInputQueryPage(wpSelectDir, 'Network',
    'How people reach the board',
    'The server announces this name on the network, so PCs open https://<name> with no router or DNS setup. ' +
    'You can change all of this later on the Admin page.');
  NetPage.Add('Network name (letters, digits, dashes):', False);
  NetPage.Add('HTTP port:', False);
  NetPage.Add('HTTPS port:', False);
  NetPage.Values[0] := GetPreviousData('Name', 'egi-mfg');
  NetPage.Values[1] := GetPreviousData('HttpPort', '80');
  NetPage.Values[2] := GetPreviousData('HttpsPort', '443');

  ImportPage := CreateInputQueryPage(NetPage.ID, 'Bring over existing data',
    'Run order, statuses, calendar and AIMS connection from an earlier server',
    'Moving from another PC? Copy its data folder here (C:\EGI-Manboard\queue on the old NUC, or ' +
    'C:\ProgramData\EGI-MFG from an EGI MFG Server) and select it. Leave blank to start fresh or keep this PC''s current data.');
  ImportPage.Add('Folder to import from (optional):', False);
  if ReplaceOld and DirExists('C:\EGI-Manboard\queue') then
    ImportPage.Values[0] := 'C:\EGI-Manboard\queue';

  BrowseButton := TNewButton.Create(ImportPage);
  BrowseButton.Parent := ImportPage.Surface;
  BrowseButton.Caption := 'Browse...';
  BrowseButton.SetBounds(ImportPage.SurfaceWidth - ScaleX(90), ImportPage.Edits[0].Top + ImportPage.Edits[0].Height + ScaleY(8), ScaleX(90), ScaleY(25));
  BrowseButton.OnClick := @BrowseClick;
end;

procedure RegisterPreviousData(PreviousDataKey: Integer);
begin
  SetPreviousData(PreviousDataKey, 'Name', NetPage.Values[0]);
  SetPreviousData(PreviousDataKey, 'HttpPort', NetPage.Values[1]);
  SetPreviousData(PreviousDataKey, 'HttpsPort', NetPage.Values[2]);
end;

function ValidName(S: String): Boolean;
var I: Integer; C: Char;
begin
  Result := (Length(S) > 0) and (Length(S) <= 63) and (S[1] <> '-') and (S[Length(S)] <> '-');
  for I := 1 to Length(S) do begin
    C := S[I];
    if not (((C >= 'a') and (C <= 'z')) or ((C >= '0') and (C <= '9')) or (C = '-')) then Result := False;
  end;
end;

function ValidPort(S: String): Boolean;
var N: Integer;
begin
  N := StrToIntDef(S, 0);
  Result := (N >= 1) and (N <= 65535);
end;

function NextButtonClick(CurPageID: Integer): Boolean;
var Code: Integer;
begin
  Result := True;
  if CurPageID = wpWelcome then begin
    if not HasOdbcDriver then
      if MsgBox('The Microsoft ODBC Driver for SQL Server isn''t installed on this PC. The server needs it to read AIMS.' + #13#10#13#10 +
                'Open the Microsoft download page now? (Install "ODBC Driver 18 for SQL Server" x64, then continue here.)',
                mbConfirmation, MB_YESNO) = IDYES then
        ShellExec('open', 'https://learn.microsoft.com/sql/connect/odbc/download-odbc-driver-for-sql-server', '', '', SW_SHOWNORMAL, ewNoWait, Code);
  end else if CurPageID = NetPage.ID then begin
    NetPage.Values[0] := Lowercase(Trim(NetPage.Values[0]));
    if not ValidName(NetPage.Values[0]) then begin
      MsgBox('The network name can only use letters, digits and dashes (like egi-mfg).', mbError, MB_OK); Result := False;
    end else if not ValidPort(NetPage.Values[1]) or not ValidPort(NetPage.Values[2]) or (NetPage.Values[1] = NetPage.Values[2]) then begin
      MsgBox('Enter two different port numbers between 1 and 65535.', mbError, MB_OK); Result := False;
    end;
  end else if CurPageID = ImportPage.ID then begin
    ImportPage.Values[0] := Trim(ImportPage.Values[0]);
    if (ImportPage.Values[0] <> '') and not DirExists(ImportPage.Values[0]) then begin
      MsgBox('That folder doesn''t exist.', mbError, MB_OK); Result := False;
    end;
  end;
end;

function UpdateReadyMemo(Space, NewLine, MemoUserInfoInfo, MemoDirInfo, MemoTypeInfo, MemoComponentsInfo, MemoGroupInfo, MemoTasksInfo: String): String;
begin
  Result := MemoDirInfo + NewLine + NewLine +
    'Network name:' + NewLine + Space + NetPage.Values[0] + '  (https://' + NetPage.Values[0] + ')' + NewLine +
    'Ports:' + NewLine + Space + 'HTTP ' + NetPage.Values[1] + ', HTTPS ' + NetPage.Values[2] + NewLine;
  if ImportPage.Values[0] <> '' then
    Result := Result + 'Import data from:' + NewLine + Space + ImportPage.Values[0] + NewLine;
  if ReplaceOld then
    Result := Result + 'Replaces:' + NewLine + Space + 'the old "{#OldTask}" server on this PC' + NewLine;
  if MemoTasksInfo <> '' then Result := Result + NewLine + MemoTasksInfo;
end;

procedure CurStepChanged(CurStep: TSetupStep);
var Code: Integer; Params: String;
begin
  if CurStep = ssInstall then begin                   { upgrading: let go of the running files }
    Exec(ExpandConstant('{sys}\schtasks.exe'), '/End /TN "EGI MFG Server"', '', SW_HIDE, ewWaitUntilTerminated, Code);
    Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM EGI-MFG-Server.exe', '', SW_HIDE, ewWaitUntilTerminated, Code);
  end;
  if CurStep <> ssPostInstall then exit;

  WizardForm.StatusLabel.Caption := 'Setting up data and certificates...';
  Params := '--init --name ' + NetPage.Values[0] + ' --http ' + NetPage.Values[1] + ' --https ' + NetPage.Values[2];
  if ImportPage.Values[0] <> '' then
    Params := Params + ' --import-dir "' + ImportPage.Values[0] + '"';
  if not Exec(ExpandConstant('{app}\EGI-MFG-Server.exe'), Params, '', SW_HIDE, ewWaitUntilTerminated, Code) or (Code <> 0) then
    SuppressibleMsgBox('Setting up the data folder failed (error ' + IntToStr(Code) + '). See C:\ProgramData\EGI-MFG\setup.log.', mbError, MB_OK, IDOK);

  WizardForm.StatusLabel.Caption := 'Starting the server...';
  Params := '-NoProfile -ExecutionPolicy Bypass -File "' + ExpandConstant('{app}\server-setup.ps1') + '" -Install';
  if ReplaceOld then Params := Params + ' -ReplaceOld';
  if not Exec('powershell.exe', Params, '', SW_HIDE, ewWaitUntilTerminated, Code) or (Code <> 0) then
    SuppressibleMsgBox('Starting the server failed (error ' + IntToStr(Code) + '). See C:\ProgramData\EGI-MFG\setup.log.', mbError, MB_OK, IDOK);
end;
