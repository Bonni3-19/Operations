; EGI MFG desktop app installer (EGI-MFG-Setup.exe). Built by ..\..\build.ps1 (output goes to the Client folder).
; Silent install for IT:  EGI-MFG-Setup.exe /VERYSILENT [/SERVER=egi-mfg] [/TASKS="desktop,tvstartup"]

#define AppVersion "2.0"

[Setup]
AppId={{6F1E2D7A-4C3B-4E8A-9B1D-EC1A0A6B2F10}
AppName=EGI MFG
AppVersion={#AppVersion}
AppVerName=EGI MFG {#AppVersion}
AppPublisher=EGI
DefaultDirName={autopf}\EGI MFG
DefaultGroupName=EGI MFG
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=admin
OutputDir=..
OutputBaseFilename=EGI-MFG-Setup
SetupIconFile=egi.ico
UninstallDisplayIcon={app}\EGI-MFG.exe
UninstallDisplayName=EGI MFG
WizardStyle=modern
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

[Messages]
WelcomeLabel2=This installs the EGI MFG app: the Priority Queue, Floor TV and Production Calendar in their own window, with Start menu icons.%n%nSetup finds the EGI MFG server on your network and sets up a secure connection to it.

[Tasks]
Name: "desktop"; Description: "Put an EGI MFG icon on the desktop"
Name: "tvstartup"; Description: "Start the Floor TV full screen when Windows starts (for a PC that drives a shop TV)"; Flags: unchecked

[Files]
Source: "..\..\build\client\EGI-MFG.exe"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\EGI MFG"; Filename: "{app}\EGI-MFG.exe"; Comment: "Priority Queue"
Name: "{group}\EGI MFG Floor TV"; Filename: "{app}\EGI-MFG.exe"; Parameters: "--page tv"
Name: "{group}\EGI MFG Calendar"; Filename: "{app}\EGI-MFG.exe"; Parameters: "--page calendar"
Name: "{group}\EGI MFG Guide"; Filename: "{app}\EGI-MFG.exe"; Parameters: "--page guide"
Name: "{autodesktop}\EGI MFG"; Filename: "{app}\EGI-MFG.exe"; Tasks: desktop
Name: "{commonstartup}\EGI MFG Floor TV"; Filename: "{app}\EGI-MFG.exe"; Parameters: "--page tv --kiosk"; Tasks: tvstartup

[Run]
Filename: "{app}\EGI-MFG.exe"; Description: "Open EGI MFG now"; Flags: postinstall nowait skipifsilent runasoriginaluser

[UninstallRun]
Filename: "{app}\EGI-MFG.exe"; Parameters: "--unconfigure"; Flags: runhidden waituntilterminated; RunOnceId: "Unconfigure"

[Code]
var
  ServerPage: TWizardPage;
  ServerList: TNewListBox;
  AddrEdit: TNewEdit;
  StatusText: TNewStaticText;
  RescanButton: TNewButton;
  Found: TStringList;
  ServerAddr: String;
  Scanned: Boolean;

function Field(S: String; N: Integer): String;
var I, P: Integer;
begin
  for I := 1 to N - 1 do begin
    P := Pos('|', S);
    if P = 0 then begin Result := ''; exit; end;
    S := Copy(S, P + 1, Length(S));
  end;
  P := Pos('|', S);
  if P > 0 then Result := Copy(S, 1, P - 1) else Result := S;
end;

function Helper(Params, OutName: String; var Lines: TArrayOfString): Boolean;
var Code: Integer; OutFile: String;
begin
  ExtractTemporaryFile('EGI-MFG.exe');
  OutFile := ExpandConstant('{tmp}\') + OutName;
  DeleteFile(OutFile);
  Exec(ExpandConstant('{tmp}\EGI-MFG.exe'), Params + ' --out "' + OutFile + '"', '', SW_HIDE, ewWaitUntilTerminated, Code);
  Result := LoadStringsFromFile(OutFile, Lines);
end;

procedure Scan;
var Lines: TArrayOfString; I: Integer;
begin
  StatusText.Caption := 'Searching the network...';
  WizardForm.Refresh;
  ServerList.Items.Clear;
  Found.Clear;
  if Helper('--discover', 'found.txt', Lines) then
    for I := 0 to GetArrayLength(Lines) - 1 do
      if Trim(Lines[I]) <> '' then begin
        Found.Add(Field(Lines[I], 2));
        ServerList.Items.Add(Field(Lines[I], 1) + '   (' + Field(Lines[I], 2) + ', version ' + Field(Lines[I], 4) + ')');
      end;
  if Found.Count > 0 then begin
    ServerList.ItemIndex := 0;
    AddrEdit.Text := Found[0];
    StatusText.Caption := 'Found ' + IntToStr(Found.Count) + ' server(s). Select one, then click Next.';
  end else
    StatusText.Caption := 'No server answered. Type the server''s name or IP address (IT can read it on the server''s Admin page).';
  Scanned := True;
end;

procedure ListClick(Sender: TObject);
begin
  if ServerList.ItemIndex >= 0 then AddrEdit.Text := Found[ServerList.ItemIndex];
end;

procedure RescanClick(Sender: TObject);
begin
  Scan;
end;

procedure InitializeWizard;
var L: TNewStaticText;
begin
  Found := TStringList.Create;
  ServerPage := CreateCustomPage(wpWelcome, 'Connect to the EGI MFG server',
    'Setup looks for the server on your network.');

  ServerList := TNewListBox.Create(ServerPage);
  ServerList.Parent := ServerPage.Surface;
  ServerList.SetBounds(0, 0, ServerPage.SurfaceWidth, ScaleY(90));
  ServerList.OnClick := @ListClick;

  StatusText := TNewStaticText.Create(ServerPage);
  StatusText.Parent := ServerPage.Surface;
  StatusText.AutoSize := False;
  StatusText.WordWrap := True;
  StatusText.SetBounds(0, ScaleY(96), ServerPage.SurfaceWidth, ScaleY(32));

  L := TNewStaticText.Create(ServerPage);
  L.Parent := ServerPage.Surface;
  L.Caption := 'Server name or address:';
  L.Top := ScaleY(136);

  AddrEdit := TNewEdit.Create(ServerPage);
  AddrEdit.Parent := ServerPage.Surface;
  AddrEdit.SetBounds(0, ScaleY(154), ServerPage.SurfaceWidth - ScaleX(110), ScaleY(23));

  RescanButton := TNewButton.Create(ServerPage);
  RescanButton.Parent := ServerPage.Surface;
  RescanButton.Caption := 'Search again';
  RescanButton.SetBounds(ServerPage.SurfaceWidth - ScaleX(100), ScaleY(153), ScaleX(100), ScaleY(25));
  RescanButton.OnClick := @RescanClick;
end;

procedure CurPageChanged(CurPageID: Integer);
begin
  if (CurPageID = ServerPage.ID) and not Scanned then Scan;
end;

function CheckServer(Addr: String): Boolean;
var Lines: TArrayOfString;
begin
  Result := False;
  if not Helper('--probe "' + Addr + '"', 'probe.txt', Lines) or (GetArrayLength(Lines) = 0) then begin
    MsgBox('Couldn''t check ' + Addr + '.', mbError, MB_OK);
    exit;
  end;
  if Field(Lines[0], 1) = 'OK' then begin
    ServerAddr := Field(Lines[0], 3);
    Result := True;
  end else
    MsgBox(Field(Lines[0], 2), mbError, MB_OK);
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  Result := True;
  if CurPageID = ServerPage.ID then begin
    if Trim(AddrEdit.Text) = '' then begin
      MsgBox('Select a server or type its name or IP address.', mbError, MB_OK);
      Result := False;
    end else
      Result := CheckServer(Trim(AddrEdit.Text));
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
var Code: Integer; Lines: TArrayOfString; OutFile: String;
begin
  if CurStep <> ssPostInstall then exit;
  if ServerAddr = '' then begin                       { silent install }
    ServerAddr := ExpandConstant('{param:SERVER|}');
    if ServerAddr = '' then begin
      Scan;
      if Found.Count > 0 then ServerAddr := Found[0];
    end;
  end;
  if ServerAddr = '' then begin
    SuppressibleMsgBox('No EGI MFG server was found. Run EGI MFG Setup again once the server is reachable.', mbError, MB_OK, IDOK);
    exit;
  end;
  WizardForm.StatusLabel.Caption := 'Connecting to the server and adding its certificate...';
  OutFile := ExpandConstant('{tmp}\configure.txt');
  Exec(ExpandConstant('{app}\EGI-MFG.exe'), '--configure "' + ServerAddr + '" --out "' + OutFile + '"', '',
       SW_HIDE, ewWaitUntilTerminated, Code);
  if Code <> 0 then begin
    if LoadStringsFromFile(OutFile, Lines) and (GetArrayLength(Lines) > 0) then
      SuppressibleMsgBox('Couldn''t connect to the server: ' + Field(Lines[0], 2), mbError, MB_OK, IDOK)
    else
      SuppressibleMsgBox('Couldn''t connect to the server (error ' + IntToStr(Code) + ').', mbError, MB_OK, IDOK);
  end;
end;
