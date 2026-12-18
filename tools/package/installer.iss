; Battlespire Restored: the Windows installer (Inno Setup 6.6 or later). Built by tools/package_release.py:
;   ISCC.exe /DAppVersion=<version> /DDataVersion=<n> /DSourceDir=<release folder> /DOutputDir=<folder> installer.iss
; A per-user install (no administrator rights) into %LOCALAPPDATA%\Programs\Battlespire Restored, with a Start menu
; entry and an optional desktop shortcut (a box on the folder page). Nothing is downloaded at install time and nothing else is offered.
;
; The conversion is part of the install, and only of the install: the game never converts (without data it asks
; for this installer to be run again). The "Your Battlespire" page finds and checks the player's copy with the bundled
; converter (bsre.release detect / validate, run from {tmp}); Install needs one that checks out, unless up-to-date data
; from an earlier install is kept. After the files are copied the converter turns it into the game's data in the user
; folder (%APPDATA%\Battlespire Restored\converted) and the location file (data_location.cfg) is written as the game
; reads it.
;
; Command line (with /SILENT or /VERYSILENT, and on the wizard too):
;   /BATTLESPIRE="<folder>"  the Battlespire install to convert (the page starts on it)
;   /NOCONVERT               no conversion and no "Your Battlespire" page (tests: the game then asks for the installer)
;   a silent install without either converts when exactly one usable install is found, else it converts nothing
;   (converted data already there and up to date is kept).
; Uninstaller: the converted data stays unless the player says otherwise when asked (a silent uninstall keeps it);
;   /REMOVEDATA removes it without asking. Only the converted folder and the location file are ever removed: saves,
;   classes, settings, mods and logs in the user folder are never touched.

#ifndef AppVersion
  #error AppVersion is required: pass /DAppVersion=<version> (package_release.py reads it from project.godot)
#endif
#ifndef DataVersion
  #error DataVersion is required: pass /DDataVersion=<n> (package_release.py reads it from tools/bsre/release.py)
#endif
#ifndef SourceDir
  #error SourceDir is required: pass /DSourceDir=<the release folder>
#endif
#ifndef OutputDir
  #define OutputDir "."
#endif

#ifdef SmokeTest
  ; an install test's build: the same installer under its own identity (Installed apps entry,
  ; Start menu folder), so it can run beside a real install of the game without touching it
  #define AppName "Battlespire Restored smoke test"
  #define AppGuid "{{5D2C3F0A-7B41-4E8E-9C61-0B7E2A9F3C11}"
#else
  #define AppName "Battlespire Restored"
  #define AppGuid "{{30EA8163-EFE1-433F-B81D-4C2D4D534200}"
#endif
#define AppExe "BattlespireRestored.exe"
#define Legal "Battlespire Restored is an unofficial fan project. It needs your own copy of An Elder Scrolls Legend: Battlespire (GOG or Steam) and contains no data from it. Not affiliated with or endorsed by Bethesda Softworks or ZeniMax Media. The Elder Scrolls and Battlespire are trademarks of ZeniMax Media Inc."

[Setup]
AppId={#AppGuid}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=drudgewytch
AppVerName={#AppName} {#AppVersion}
VersionInfoVersion={#AppVersion}
VersionInfoProductName={#AppName}
VersionInfoDescription={#AppName} installer
PrivilegesRequired=lowest
DefaultDirName={userpf}\Battlespire Restored
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
DisableWelcomePage=no
; no Ready page: the Battlespire page says what happens, and its button is Install
DisableReadyPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputDir}
#ifdef SmokeTest
OutputBaseFilename=BattlespireRestored-SmokeSetup-{#AppVersion}
#else
OutputBaseFilename=BattlespireRestored-Setup-{#AppVersion}
#endif
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; no pictures (the installer stays plain; the project ships no logo art)
WizardImageFile=
WizardSmallImageFile=
UninstallDisplayName={#AppName}
UninstallDisplayIcon={app}\{#AppExe}
; Explorer refreshes its icons when Setup ends (the exes get the gold icon after copying)
ChangesAssociations=yes
CloseApplications=yes

[Files]
; The converter's Python and bsre.release for the "Your Battlespire" page, extracted into {tmp} before anything is
; installed (ExtractTemporaryFiles). Listed first, so the solid archive reaches them without unpacking the game; the
; same source files are stored once for both entries. The page needs neither Pillow nor numpy.
Source: "{#SourceDir}\converter\python\python.exe"; DestDir: "{app}\probe\python"; Flags: dontcopy noencryption
Source: "{#SourceDir}\converter\python\python3.dll"; DestDir: "{app}\probe\python"; Flags: dontcopy noencryption
Source: "{#SourceDir}\converter\python\python312.dll"; DestDir: "{app}\probe\python"; Flags: dontcopy noencryption
Source: "{#SourceDir}\converter\python\python312.zip"; DestDir: "{app}\probe\python"; Flags: dontcopy noencryption
Source: "{#SourceDir}\converter\python\python312._pth"; DestDir: "{app}\probe\python"; Flags: dontcopy noencryption
Source: "{#SourceDir}\converter\python\vcruntime140.dll"; DestDir: "{app}\probe\python"; Flags: dontcopy noencryption
Source: "{#SourceDir}\converter\python\vcruntime140_1.dll"; DestDir: "{app}\probe\python"; Flags: dontcopy noencryption
Source: "{#SourceDir}\converter\app\bsre\__init__.py"; DestDir: "{app}\probe\app\bsre"; Flags: dontcopy noencryption
Source: "{#SourceDir}\converter\app\bsre\release.py"; DestDir: "{app}\probe\app\bsre"; Flags: dontcopy noencryption
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
; the uninstall shortcut only: the game's own shortcuts are made by MakeShortcuts at the very end, after SetGameIcon
; has turned the exe gold (made here, before it, Windows cached the exe's old icon for them)
Name: "{group}\{cm:UninstallProgram,{#AppName}}"; Filename: "{uninstallexe}"

[Run]
; offered only when the game has its data (converted now, or kept from before): otherwise it would only ask for setup
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent; Check: DataReady

[UninstallDelete]
; the shortcuts MakeShortcuts made (not [Icons] entries, so the uninstaller doesn't know them otherwise)
Type: files; Name: "{group}\{#AppName}.lnk"
Type: files; Name: "{autodesktop}\{#AppName}.lnk"
; the converter folder is entirely this installer's; the embedded Python writes bytecode caches into it when it runs
Type: filesandordirs; Name: "{app}\converter"

[Code]
#include "installer_helpers.iss"

const
  DATA_VERSION = {#DataVersion};    // tools/bsre/release.py DATA_VERSION: older converted data is converted again
  NEED_MB = 800;                    // free space the conversion needs
  GOOD_COLOR = $00207A20;           // dark green (TColor is $00BBGGRR)
  BAD_COLOR = $002020B4;            // dark red
  SYNCHRONIZE = $00100000;
  PROCESS_TERMINATE = $0001;
  PROCESS_QUERY_LIMITED_INFORMATION = $1000;
  WAIT_OBJECT_0 = 0;
  START_TIMEOUT_MS = 30000;         // the converter's first line (its PID) comes at once; none in this long: failed

function OpenProcess(Access: Cardinal; Inherit: Integer; Pid: Cardinal): Cardinal;
  external 'OpenProcess@kernel32.dll stdcall';
function TerminateProcess(Handle: Cardinal; ExitCode: Cardinal): Integer;
  external 'TerminateProcess@kernel32.dll stdcall';
function WaitForSingleObject(Handle: Cardinal; Ms: Cardinal): Cardinal;
  external 'WaitForSingleObject@kernel32.dll stdcall';
function GetExitCodeProcess(Handle: Cardinal; var ExitCode: Cardinal): Integer;
  external 'GetExitCodeProcess@kernel32.dll stdcall';
function WinCloseHandle(Handle: Cardinal): Integer;
  external 'CloseHandle@kernel32.dll stdcall';
function GetTickCount: Cardinal;
  external 'GetTickCount@kernel32.dll stdcall';

var
  BsPage: TWizardPage;
  IntroLabel, FoundLabel, FolderLabel, StatusLabel, NoteLabel: TNewStaticText;
  FoundCombo: TNewComboBox;
  FolderEdit: TNewEdit;
  BrowseButton: TNewButton;
  LaterCheck: TNewCheckBox;
  DesktopCheck: TNewCheckBox;
  FoundPaths: TArrayOfString;
  ProbeReady, Detected: Boolean;
  CheckedOk: Boolean;              // the folder in FolderEdit is a usable install (and there is room for the data)
  InstallRoot: String;             // validate's "root": the folder that holds GAME.EXE
  HaveData: Boolean;               // up-to-date converted data already there (an earlier install)
  ConvertedOk: Boolean;
  ProgressPage: TOutputProgressWizardPage;
  CancelConvertButton: TNewButton;
  CancelRequested: Boolean;
  RemoveDataChosen: Boolean;

// ---------- the user folder (the game's: Godot reads %APPDATA% from the environment) ----------

function UserFolder: String;
begin
  Result := GetEnv('APPDATA');
  if Result <> '' then
    Result := AddBackslash(Result) + 'Battlespire Restored';
end;

function DefaultDataDir: String;
begin
  Result := UserFolder + '\converted';
end;

function LocationFile: String;
begin
  Result := UserFolder + '\data_location.cfg';
end;

function ConvertLog: String;
begin
  Result := UserFolder + '\logs\convert.log';
end;

// The converted folder named in the location file ('' when there is none), with Windows slashes.
function LocationDir: String;
var
  S: AnsiString;
begin
  Result := '';
  if (UserFolder <> '') and LoadStringFromFile(LocationFile, S) then
    Result := LocationCfgDir(Utf8Decode(S));
  StringChangeEx(Result, '/', '\', True);
end;

// A folder that holds converted data and nothing of the player's (never the user folder itself, never a drive).
// The converted data has a classes folder of its own; the player's classes are in the user folder, refused here.
function IsConvertedDataDir(const Dir: String): Boolean;
var
  D: String;
begin
  D := RemoveBackslashUnlessRoot(Dir);
  Result := (Length(D) > 3) and DirExists(D)
    and (FileExists(D + '\manifest.json') or FileExists(D + '\levels\index.json'))
    and (CompareText(D, RemoveBackslashUnlessRoot(UserFolder)) <> 0)
    and not FileExists(D + '\settings.cfg') and not FileExists(D + '\data_location.cfg') and not DirExists(D + '\saves')
    and not DirExists(D + '\characters') and not DirExists(D + '\mods') and not DirExists(D + '\logs');
end;

// Where this install converts to: the folder in use (the location file's) when it holds converted data; else
// %APPDATA%\Battlespire Restored\converted.
function TargetDataDir: String;
begin
  Result := LocationDir;
  if (Result = '') or not IsConvertedDataDir(Result) then
    Result := DefaultDataDir;
end;

function DataUpToDate(const Dir: String): Boolean;
var
  S: AnsiString;
begin
  Result := FileExists(Dir + '\levels\index.json') and LoadStringFromFile(Dir + '\manifest.json', S)
    and (ManifestDataVersion(String(S)) >= DATA_VERSION);
end;

function HasParam(const Name: String): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 1 to ParamCount do
    if CompareText(ParamStr(I), Name) = 0 then
      Result := True;
end;

function NoConvert: Boolean;
begin
  Result := HasParam('/NOCONVERT') or (UserFolder = '');
end;

function GivenInstall: String;
begin
  Result := RemoveBackslashUnlessRoot(Trim(ExpandConstant('{param:BATTLESPIRE|}')));
end;

// the player keeps the data an earlier install set up (the box exists only when there is some)
function KeepData: Boolean;
begin
  Result := (LaterCheck <> nil) and LaterCheck.Checked;
end;

function DataReady: Boolean;
begin
  Result := ConvertedOk or HaveData;
end;

// ---------- running the converter ----------

function InstalledConverter: String;
begin
  Result := ExpandConstant('{app}\converter');
end;

// The page's converter: python.exe and bsre.release unpacked into {tmp} (Setup removes them when it ends).
function ProbePython: String;
begin
  if not ProbeReady then
  begin
    ExtractTemporaryFiles('{app}\probe\*');
    ProbeReady := True;
  end;
  Result := ExpandConstant('{tmp}') + '\{app}\probe\python\python.exe';
end;

// Runs `python -I -B -m bsre.release <Args>` hidden and waits; Text gets its JSON output. False when it could not run.
function RunConverterJson(const Python, Args: String; var Text: String): Boolean;
var
  Code: Integer;
  Output: TExecOutput;
begin
  Text := '';
  try
    Result := ExecAndCaptureOutput(Python, '-I -B -m bsre.release ' + Args, ExtractFileDir(Python), SW_SHOWNORMAL,
      ewWaitUntilTerminated, Code, Output);
  except
    Result := False;
    Log('converter: ' + GetExceptionMessage);
  end;
  if Result then
    Text := JoinLines(Output.StdOut);
  Log('converter ' + Args + ': ' + Copy(Text, 1, 600));
end;

// The installs detect finds, as JSON objects.
function DetectInstalls(const Python: String): TArrayOfString;
var
  Text: String;
begin
  SetArrayLength(Result, 0);
  if RunConverterJson(Python, 'detect', Text) then
    Result := JsonObjects(Text);
end;

// ---------- the "Your Battlespire" page ----------

procedure UpdateNext;
begin
  if (BsPage <> nil) and (WizardForm.CurPageID = BsPage.ID) then
    WizardForm.NextButton.Enabled := KeepData or CheckedOk;
end;

procedure LayoutPage;
var
  Y: Integer;
begin
  IntroLabel.AdjustHeight;
  Y := IntroLabel.Top + IntroLabel.Height + ScaleY(12);
  FoundLabel.Top := Y;
  FoundLabel.AdjustHeight;
  Y := FoundLabel.Top + FoundLabel.Height + ScaleY(4);
  FoundCombo.Top := Y;
  if FoundCombo.Visible then
    Y := FoundCombo.Top + FoundCombo.Height + ScaleY(12)
  else
    Y := Y + ScaleY(8);
  FolderLabel.Top := Y;
  FolderLabel.AdjustHeight;
  Y := FolderLabel.Top + FolderLabel.Height + ScaleY(4);
  FolderEdit.Top := Y;
  BrowseButton.Top := Y - ScaleY(1);
  Y := FolderEdit.Top + FolderEdit.Height + ScaleY(10);
  StatusLabel.Top := Y;
  StatusLabel.AdjustHeight;
  NoteLabel.Top := StatusLabel.Top + StatusLabel.Height + ScaleY(4);
  NoteLabel.AdjustHeight;
  // the "don't convert now" box follows the result directly (not pinned to the bottom of an empty page)
  if NoteLabel.Caption <> '' then
    Y := NoteLabel.Top + NoteLabel.Height
  else
    Y := StatusLabel.Top + StatusLabel.Height;
  if LaterCheck <> nil then
    LaterCheck.Top := Y + ScaleY(18);
end;

procedure SetStatus(const Text: String; const Color: TColor; const Note: String);
begin
  StatusLabel.Caption := Text;
  StatusLabel.Font.Color := Color;
  NoteLabel.Caption := Note;
  LayoutPage;
end;

// Checks a folder with `bsre.release validate` and shows the converter's verdict.
procedure CheckFolder(const Path: String);
var
  Text, Note: String;
  FreeMB, TotalMB: Cardinal;
begin
  CheckedOk := False;
  InstallRoot := '';
  if Trim(Path) = '' then
    SetStatus('Choose the folder of your Battlespire.', clWindowText, '')
  else if not DirExists(Path) then
    SetStatus('There is no such folder.', BAD_COLOR, '')
  else if not RunConverterJson(ProbePython, 'validate ' + QuoteArg(RemoveBackslashUnlessRoot(Path)), Text)
      or not JsonHas(Text, 'result') then
    SetStatus('Setup could not check this folder. The setup log has the details.',
      BAD_COLOR, '')
  else if JsonTrue(Text, 'ok') then
  begin
    InstallRoot := JsonStr(Text, 'root');
    Note := '';
    if JsonNull(Text, 'cd_image') then
      Note := 'No CD image was found, so the videos and voices will be missing. To add them, put GOG''s game.gog ' +
        'or a CD image (.iso, .bin or .img) in the game folder.';
    if GetSpaceOnDisk(ExtractFileDrive(UserFolder) + '\', True, FreeMB, TotalMB) and (FreeMB < NEED_MB) then
    begin
      SetStatus(Format('Not enough free space. The converted data needs 800 MB, and %s has %d MB free.', [
        ExtractFileDrive(UserFolder), FreeMB]), BAD_COLOR, Note);
    end
    else
    begin
      CheckedOk := True;
      SetStatus(JsonStr(Text, 'message'), GOOD_COLOR, Note);
    end;
  end
  else if JsonStr(Text, 'message') <> '' then
    SetStatus(JsonStr(Text, 'message'), BAD_COLOR, '')
  else
    SetStatus('This folder can''t be used.', BAD_COLOR, '');
  UpdateNext;
end;

procedure FolderEditChange(Sender: TObject);
begin
  CheckFolder(FolderEdit.Text);
end;

procedure FoundComboChange(Sender: TObject);
begin
  if (FoundCombo.ItemIndex >= 0) and (FoundCombo.ItemIndex < GetArrayLength(FoundPaths)) then
    FolderEdit.Text := FoundPaths[FoundCombo.ItemIndex];
end;

procedure BrowseButtonClick(Sender: TObject);
var
  Dir: String;
begin
  Dir := FolderEdit.Text;
  if BrowseForFolder('Choose your Battlespire folder (the one with GAME.EXE in it).', Dir, False) then
    FolderEdit.Text := Dir;
end;

procedure LaterCheckClick(Sender: TObject);
begin
  UpdateNext;
end;

// detect, once: the combo lists what it found, and the first usable install (or /BATTLESPIRE=) is checked.
procedure DetectForPage;
var
  Objs: TArrayOfString;
  I, Pick: Integer;
  Tail: String;
begin
  if Detected then
    Exit;
  Detected := True;
  Objs := DetectInstalls(ProbePython);
  SetArrayLength(FoundPaths, GetArrayLength(Objs));
  FoundCombo.Items.Clear;
  Pick := -1;
  for I := 0 to GetArrayLength(Objs) - 1 do
  begin
    FoundPaths[I] := JsonStr(Objs[I], 'path');
    Tail := '';
    if not JsonTrue(Objs[I], 'valid') then
      Tail := '   (not usable)'
    else if Pick < 0 then
      Pick := I;
    FoundCombo.Items.Add(Uppercase(JsonStr(Objs[I], 'source')) + ':  ' + FoundPaths[I] + Tail);
  end;
  FoundCombo.Visible := GetArrayLength(Objs) > 0;
  if GetArrayLength(Objs) = 0 then
    FoundLabel.Caption := 'Battlespire was not found on this computer. Click Browse and choose the folder with GAME.EXE in it.'
  else if GetArrayLength(Objs) = 1 then
    FoundLabel.Caption := 'Battlespire found on this computer:'
  else
    FoundLabel.Caption := 'Battlespire was found in more than one place. Choose one:';
  if (Pick < 0) and (GetArrayLength(Objs) > 0) then
    Pick := 0;
  LayoutPage;
  if GivenInstall <> '' then
    FolderEdit.Text := GivenInstall
  else if Pick >= 0 then
  begin
    FoundCombo.ItemIndex := Pick;
    FolderEdit.Text := FoundPaths[Pick];
  end
  else
    CheckFolder('');
end;

procedure CreateBattlespirePage;
var
  W: Integer;
  Intro: String;
begin
  BsPage := CreateCustomPage(wpSelectTasks, '', '');
  W := BsPage.SurfaceWidth;

  Intro := 'Battlespire Restored needs your own copy of An Elder Scrolls Legend: Battlespire (GOG or Steam). ' +
    'After installing, Setup converts your game files. This usually takes 2 to 10 minutes and uses about ' +
    '0.7 GB in your user folder. Your copy of the game is never changed.';
  if HaveData then
    Intro := Intro + #13#10#13#10 + 'Your converted data is already up to date in ' + TargetDataDir + '. ' +
      'Setup will keep it unless you choose to convert again.';

  IntroLabel := TNewStaticText.Create(BsPage);
  IntroLabel.Parent := BsPage.Surface;
  IntroLabel.WordWrap := True;
  IntroLabel.Width := W;
  IntroLabel.Caption := Intro;

  FoundLabel := TNewStaticText.Create(BsPage);
  FoundLabel.Parent := BsPage.Surface;
  FoundLabel.WordWrap := True;
  FoundLabel.Width := W;
  FoundLabel.Caption := 'Looking for Battlespire on this computer...';

  FoundCombo := TNewComboBox.Create(BsPage);
  FoundCombo.Parent := BsPage.Surface;
  FoundCombo.Style := csDropDownList;
  FoundCombo.Width := W;
  FoundCombo.Visible := False;
  FoundCombo.OnChange := @FoundComboChange;

  FolderLabel := TNewStaticText.Create(BsPage);
  FolderLabel.Parent := BsPage.Surface;
  FolderLabel.WordWrap := True;
  FolderLabel.Width := W;
  FolderLabel.Caption := 'Battlespire folder (the one with GAME.EXE in it, or the folder above it):';

  BrowseButton := TNewButton.Create(BsPage);
  BrowseButton.Parent := BsPage.Surface;
  BrowseButton.Width := ScaleX(75);
  BrowseButton.Height := WizardForm.NextButton.Height;
  BrowseButton.Left := W - BrowseButton.Width;
  BrowseButton.Caption := SetupMessage(msgButtonWizardBrowse);
  BrowseButton.OnClick := @BrowseButtonClick;

  FolderEdit := TNewEdit.Create(BsPage);
  FolderEdit.Parent := BsPage.Surface;
  FolderEdit.Width := W - BrowseButton.Width - ScaleX(10);
  FolderEdit.OnChange := @FolderEditChange;

  StatusLabel := TNewStaticText.Create(BsPage);
  StatusLabel.Parent := BsPage.Surface;
  StatusLabel.WordWrap := True;
  StatusLabel.Width := W;
  StatusLabel.Font.Style := [fsBold];
  StatusLabel.Caption := '';

  NoteLabel := TNewStaticText.Create(BsPage);
  NoteLabel.Parent := BsPage.Surface;
  NoteLabel.WordWrap := True;
  NoteLabel.Width := W;
  NoteLabel.Caption := '';

  if HaveData then
  begin
    // the only choice on this page: data already set up by an earlier install is kept (the game never converts:
    // without data there is nothing to choose, Install needs a Battlespire that checks out)
    LaterCheck := TNewCheckBox.Create(BsPage);
    LaterCheck.Parent := BsPage.Surface;
    LaterCheck.Width := W;
    LaterCheck.Height := ScaleY(17);
    LaterCheck.Caption := 'Keep my converted data (don''t convert again)';
    LaterCheck.Checked := True;
    LaterCheck.OnClick := @LaterCheckClick;
  end;
  LayoutPage;
end;

// ---------- the conversion, after the files are copied ----------

procedure CancelConvertClick(Sender: TObject);
begin
  if MsgBox('Stop converting? Nothing will be kept, and you can convert later from the game''s INFO screen.',
      mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
    CancelRequested := True;
end;

// The conversion's lines, bar and cancel button as one block in the middle of the page (not at the top of an empty
// page). No wizard pictures (WizardImageFile is blank): the Welcome and Finish pages keep the picture's empty column,
// so their text is moved over it and runs the page's full width. Every page then shares one left margin (the Welcome
// title's), and a heading always has the same space under it (uniform pages).
var
  Margin, TitleGap, HeadGap, InnerBottom: Integer;

procedure WidenNoPicturePages;
var
  Gap, Shift, W, D: Integer;
begin
  WizardForm.WizardBitmapImage.Visible := False;
  WizardForm.WizardBitmapImage2.Visible := False;
  WizardForm.WizardSmallBitmapImage.Visible := False;
  Gap := WizardForm.WelcomeLabel2.Left - WizardForm.WizardBitmapImage.Left - WizardForm.WizardBitmapImage.Width;
  Shift := WizardForm.WelcomeLabel1.Left - Gap;
  Margin := Gap;
  WizardForm.WelcomeLabel1.Left := Gap;
  WizardForm.WelcomeLabel1.Width := WizardForm.WelcomeLabel1.Width + Shift;
  WizardForm.WelcomeLabel2.Left := Gap;
  WizardForm.WelcomeLabel2.Width := WizardForm.WelcomeLabel2.Width + Shift;
  TitleGap := WizardForm.WelcomeLabel2.Top - WizardForm.WelcomeLabel1.Top - WizardForm.WelcomeLabel1.Height;
  WizardForm.WelcomeLabel1.AdjustHeight;
  WizardForm.WelcomeLabel2.Top := WizardForm.WelcomeLabel1.Top + WizardForm.WelcomeLabel1.Height + TitleGap;
  // the Finish page: the Welcome page's left edge and title spacing
  WizardForm.FinishedHeadingLabel.Left := Gap;
  WizardForm.FinishedHeadingLabel.Width := WizardForm.WelcomeLabel1.Width;
  WizardForm.FinishedHeadingLabel.Top := WizardForm.WelcomeLabel1.Top;
  WizardForm.FinishedHeadingLabel.AdjustHeight;
  D := WizardForm.FinishedHeadingLabel.Top + WizardForm.FinishedHeadingLabel.Height + TitleGap - WizardForm.FinishedLabel.Top;
  WizardForm.FinishedLabel.Left := Gap;
  WizardForm.FinishedLabel.Width := WizardForm.WelcomeLabel2.Width;
  WizardForm.FinishedLabel.Top := WizardForm.FinishedLabel.Top + D;
  WizardForm.RunList.Left := Gap - ScaleX(5);   // the list draws its check boxes 5 pixels in
  WizardForm.RunList.Width := WizardForm.WelcomeLabel2.Width;
  WizardForm.RunList.Top := WizardForm.RunList.Top + D;
  WizardForm.YesRadio.Left := Gap;
  WizardForm.YesRadio.Width := WizardForm.WelcomeLabel2.Width;
  WizardForm.YesRadio.Top := WizardForm.YesRadio.Top + D;
  WizardForm.NoRadio.Left := Gap;
  WizardForm.NoRadio.Width := WizardForm.WelcomeLabel2.Width;
  WizardForm.NoRadio.Top := WizardForm.NoRadio.Top + D;
  // the inner pages: heading, description and the page itself on the same margin, full width
  W := WizardForm.InnerPage.ClientWidth - 2 * Margin;
  WizardForm.PageNameLabel.Left := Margin;
  WizardForm.PageNameLabel.Width := W;
  WizardForm.PageDescriptionLabel.Left := Margin;
  WizardForm.PageDescriptionLabel.Width := W;
  WizardForm.InnerNotebook.Left := Margin;
  WizardForm.InnerNotebook.Width := W;
  InnerBottom := WizardForm.InnerNotebook.Top + WizardForm.InnerNotebook.Height;
  HeadGap := ScaleY(10);
end;

// An inner page's top: heading, a space, its description, a space, the page. A page with no heading (the
// Battlespire page) starts where a heading would.
procedure LayoutInnerTop(NoHeading: Boolean);
var
  Top: Integer;
begin
  WizardForm.MainPanel.Visible := not NoHeading;
  WizardForm.Bevel1.Visible := not NoHeading;
  if NoHeading then
    Top := WizardForm.MainPanel.Top + WizardForm.PageNameLabel.Top
  else
  begin
    WizardForm.PageDescriptionLabel.Top := WizardForm.PageNameLabel.Top + WizardForm.PageNameLabel.Height + HeadGap;
    WizardForm.PageDescriptionLabel.AdjustHeight;
    WizardForm.MainPanel.Height := WizardForm.PageDescriptionLabel.Top + WizardForm.PageDescriptionLabel.Height +
      WizardForm.PageNameLabel.Top;
    WizardForm.Bevel1.Top := WizardForm.MainPanel.Top + WizardForm.MainPanel.Height;
    Top := WizardForm.Bevel1.Top + WizardForm.Bevel1.Height + 2 * HeadGap;
  end;
  WizardForm.InnerNotebook.Top := Top;
  WizardForm.InnerNotebook.Height := InnerBottom - Top;
end;

procedure CreateProgressPage;
begin
  ProgressPage := CreateOutputProgressPage('Converting your Battlespire',
    'Setup is turning your Battlespire game files into the format this game uses. This usually takes 2 to 10 minutes.');
  CancelConvertButton := TNewButton.Create(ProgressPage);
  CancelConvertButton.Parent := ProgressPage.Surface;
  CancelConvertButton.Caption := 'Cancel conversion';
  CancelConvertButton.Width := ScaleX(130);
  CancelConvertButton.Height := WizardForm.NextButton.Height;
  CancelConvertButton.Left := ProgressPage.SurfaceWidth - CancelConvertButton.Width;
  CancelConvertButton.Top := ProgressPage.ProgressBar.Top + ProgressPage.ProgressBar.Height + ScaleY(16);
  CancelConvertButton.OnClick := @CancelConvertClick;   // the block stays at the top, as on the Installing page
end;

// One run of `bsre.release --out <file> convert <install> <data> --log <log>` with pythonw.exe (no window), its lines
// read from the file as they come. 0: converted; 1: failed (Msg says why); 2: cancelled. Cancel ends only this
// converter's own process (by the PID it reports first); its staging folder <data>.new is removed, and <data> stays
// as it was (the converter swaps its output in only at the very end).
function RunConvert(const Install, Data: String; var Msg: String): Integer;
var
  OutFile, Params, Line: String;
  Lines: TArrayOfString;
  Seen, I, Code: Integer;
  H, ExitCode, Started: Cardinal;
  Done, Exited: Boolean;
begin
  Result := 1;
  Msg := '';
  OutFile := ExpandConstant('{tmp}\convert-progress.jsonl');
  DeleteFile(OutFile);
  ForceDirectories(ExtractFileDir(ConvertLog));
  Params := '-I -B -m bsre.release --out ' + QuoteArg(OutFile) + ' convert ' + QuoteArg(Install) + ' ' +
    QuoteArg(Data) + ' --log ' + QuoteArg(ConvertLog);
  Log('convert: ' + InstalledConverter + '\python\pythonw.exe ' + Params);
  CancelRequested := False;
  CancelConvertButton.Enabled := True;
  ProgressPage.SetText('Starting...', 'Saving to ' + Data);
  ProgressPage.SetProgress(0, 1000);
  if not Exec(InstalledConverter + '\python\pythonw.exe', Params, InstalledConverter, SW_HIDE, ewNoWait, Code) then
  begin
    Msg := 'The converter could not be started: ' + SysErrorMessage(Code);
    Exit;
  end;
  H := 0;
  Seen := 0;
  Done := False;
  Exited := False;
  Started := GetTickCount;
  while not Done do
  begin
    if LoadStringsFromLockedFile(OutFile, Lines) then
      for I := Seen to GetArrayLength(Lines) - 1 do
      begin
        Line := Trim(Lines[I]);
        if (Line = '') or (Line[Length(Line)] <> '}') then
          Break;                                  // a line still being written: read again next time
        Seen := I + 1;
        if JsonHas(Line, 'pid') then
        begin
          if H = 0 then
            H := OpenProcess(SYNCHRONIZE or PROCESS_TERMINATE or PROCESS_QUERY_LIMITED_INFORMATION, 0,
              JsonInt(Line, 'pid', 0));
        end
        else if JsonHas(Line, 'result') then
        begin
          Done := True;
          if JsonStr(Line, 'result') = 'ok' then
            Result := 0
          else
            Msg := JsonStr(Line, 'message');
          Log('convert: ' + Line);
        end
        else if JsonHas(Line, 'step') then
        begin
          ProgressPage.SetText(StepCaption(JsonStr(Line, 'label'), JsonInt(Line, 'step', 0), JsonInt(Line, 'of', 0)),
            'Saving to ' + Data);
          ProgressPage.SetProgress(JsonPermille(Line, 'done'), 1000);
        end;
      end;
    if Done then
      Break;
    if CancelRequested then
    begin
      CancelConvertButton.Enabled := False;
      ProgressPage.SetText('Stopping the conversion...', '');
      if H <> 0 then
      begin
        TerminateProcess(H, 1);
        WaitForSingleObject(H, 15000);
      end;
      DelTree(Data + '.new', True, True, True);
      Msg := 'Your Battlespire was not converted. Nothing was kept.';
      Result := 2;
      Break;
    end;
    if Exited then
    begin
      ExitCode := 0;
      GetExitCodeProcess(H, ExitCode);
      Msg := 'The converter stopped before it finished (exit code ' + IntToStr(ExitCode) + ').';
      Break;
    end;
    if (H <> 0) and (WaitForSingleObject(H, 0) = WAIT_OBJECT_0) then
      Exited := True                              // read its last lines once more before giving up
    else if (H = 0) and (GetTickCount - Started > START_TIMEOUT_MS) then
    begin
      Msg := 'The converter did not start.';
      Break;
    end
    else
    begin
      ProgressPage.SetProgress(ProgressPage.ProgressBar.Position, 1000);   // lets the page answer clicks
      Sleep(100);
    end;
  end;
  if H <> 0 then
    WinCloseHandle(H);
  CancelConvertButton.Enabled := False;
end;

procedure WriteLocationFile(const Data, Install: String);
begin
  ForceDirectories(UserFolder);
  if SaveStringToFile(LocationFile, Utf8Encode(LocationCfgText(Data, Install)), False) then
    Log('location file written: ' + LocationFile)
  else
    Log('the location file could not be written: ' + LocationFile);
end;

// The installed exes get the game's icon: the original's own, in gold, which the conversion made from the player's
// copy (converted\branding\icon.ico; bsre.release icon, tools/bsre/branding.py). Without it they keep the built-in one.
procedure SetGameIcon;
var
  Data, Params: String;
  Code: Integer;
begin
  Data := TargetDataDir;
  if not DirExists(Data) then
  begin
    Log('icon: no converted data in ' + Data);
    Exit;
  end;
  // data kept from before the icon was part of the conversion: the converter makes just the icon, from the folder
  // this page checked or the one the location file names
  Params := '-I -B -m bsre.release icon ' + QuoteArg(Data) + ' ' + QuoteArg(ExpandConstant('{app}\{#AppExe}')) + ' ' +
    QuoteArg(ExpandConstant('{app}\BattlespireRestored.console.exe')) + ' --install ' + QuoteArg(InstallRoot) +
    ' --location ' + QuoteArg(LocationFile);
  if Exec(InstalledConverter + '\python\pythonw.exe', Params, InstalledConverter, SW_HIDE, ewWaitUntilTerminated, Code) then
    Log('icon: ' + IntToStr(Code))
  else
    Log('icon: the converter could not run');
end;

// Converts, with Retry / Skip on a failure; the location file is written on success.
procedure ConvertWithRetry(const Install: String);
var
  Data, Msg, Instruction: String;
  Outcome, Answer: Integer;
begin
  Data := TargetDataDir;
  ProgressPage.Show;
  LayoutInnerTop(False);   // a progress page shown from code gets no CurPageChanged
  try
    repeat
      Outcome := RunConvert(Install, Data, Msg);
      if Outcome = 0 then
      begin
        ConvertedOk := True;
        WriteLocationFile(Data, Install);
        Break;
      end;
      Log('convert: not done: ' + Msg);
      if WizardSilent then
        Break;                                    // a silent install never asks: running it again sets the data up
      if Outcome = 2 then
        Instruction := 'The conversion was cancelled.'
      else
        Instruction := 'Your Battlespire could not be converted.';
      Answer := SuppressibleTaskDialogMsgBox(Instruction,
        Msg + #13#10#13#10 + 'The converter''s log: ' + ConvertLog + #13#10#13#10 +
        'If you skip, the game can''t start until you run this installer again.',
        mbError, MB_RETRYCANCEL, ['Retry', 'Skip'], 0, IDCANCEL);
    until Answer <> IDRETRY;
  finally
    ProgressPage.Hide;
  end;
end;

// A silent install: /BATTLESPIRE=, else the one usable install detect finds; nothing when that is not clear.
function SilentInstall: String;
var
  Objs: TArrayOfString;
  Text, Python, Given: String;
  I, Valid: Integer;
begin
  Result := '';
  Python := InstalledConverter + '\python\python.exe';
  Given := GivenInstall;
  if Given = '' then
  begin
    if HaveData then
    begin
      Log('silent: up-to-date converted data is already there: kept');
      Exit;
    end;
    Objs := DetectInstalls(Python);
    Valid := 0;
    for I := 0 to GetArrayLength(Objs) - 1 do
      if JsonTrue(Objs[I], 'valid') then
      begin
        Valid := Valid + 1;
        Given := JsonStr(Objs[I], 'path');
      end;
    if Valid <> 1 then
    begin
      Log(Format('silent: %d usable installs found: no conversion (the game asks for the installer to be run again)', [Valid]));
      Exit;
    end;
  end;
  if RunConverterJson(Python, 'validate ' + QuoteArg(Given), Text) and JsonTrue(Text, 'ok') then
    Result := JsonStr(Text, 'root')
  else
    Log('silent: ' + Given + ' can''t be converted: ' + JsonStr(Text, 'message'));
end;

// ---------- Setup's events ----------

function InitializeSetup: Boolean;
begin
  HaveData := (UserFolder <> '') and DataUpToDate(TargetDataDir);
  Log('user folder: ' + UserFolder + '; data: ' + TargetDataDir + '; up to date: ' + IntToStr(Ord(HaveData)));
  Result := True;
end;

function DesktopWanted: Boolean;
begin
  Result := (DesktopCheck <> nil) and DesktopCheck.Checked;
end;

procedure CreateDesktopCheck;
begin
  DesktopCheck := TNewCheckBox.Create(WizardForm);
  DesktopCheck.Parent := WizardForm.SelectDirPage;
  DesktopCheck.Caption := 'Create a desktop shortcut';
  DesktopCheck.Left := WizardForm.DirEdit.Left;
  DesktopCheck.Top := WizardForm.DirEdit.Top + WizardForm.DirEdit.Height + ScaleY(16);
  DesktopCheck.Width := WizardForm.SelectDirPage.Width - DesktopCheck.Left;
  DesktopCheck.Checked := False;
end;

procedure InitializeWizard;
begin
  WidenNoPicturePages;
  CreateOutputMsgPage(wpWelcome, 'About this game', 'Please read before installing.',
    '{#Legal}' + #13#10 + #13#10 +
    'After installing, Setup converts your own copy of Battlespire into the files this game uses. Your ' +
    'settings, saves, mods and converted data are kept in your user folder (%APPDATA%\Battlespire Restored). ' +
    'Uninstalling keeps them, and only offers to remove the converted data.');
  CreateDesktopCheck;
  CreateBattlespirePage;
  CreateProgressPage;
end;

function ShouldSkipPage(PageID: Integer): Boolean;
begin
  Result := (BsPage <> nil) and (PageID = BsPage.ID) and NoConvert;
end;

procedure CurPageChanged(CurPageID: Integer);
begin
  if (CurPageID <> wpWelcome) and (CurPageID <> wpFinished) then
    LayoutInnerTop(CurPageID = BsPage.ID);
  if CurPageID = BsPage.ID then
  begin
    DetectForPage;
    UpdateNext;
    WizardForm.NextButton.Caption := SetupMessage(msgButtonInstall);   // the last page before installing (no Ready page)
  end
  else if (CurPageID = wpFinished) and not DataReady then
  begin
    WizardForm.FinishedLabel.Caption := Trim(WizardForm.FinishedLabel.Caption) + #13#10#13#10 +
      'Your Battlespire is not set up yet. Run this installer again before playing.';
    WizardForm.FinishedLabel.AdjustHeight;
  end;
  if CurPageID = wpFinished then
  begin
    WizardForm.FinishedLabel.AdjustHeight;
    WizardForm.RunList.Top := WizardForm.FinishedLabel.Top + WizardForm.FinishedLabel.Height + TitleGap;
    WizardForm.YesRadio.Top := WizardForm.RunList.Top;
    WizardForm.NoRadio.Top := WizardForm.YesRadio.Top + WizardForm.YesRadio.Height + ScaleY(8);
  end;
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  Result := True;
  if CurPageID = BsPage.ID then
    Result := KeepData or CheckedOk;
end;

// The game's Start menu shortcut (and the desktop one when its box is ticked), made last: Windows reads the exe's
// icon when a shortcut is made and keeps it, so they are made after SetGameIcon.
procedure MakeShortcuts;
var
  Exe: String;
begin
  Exe := ExpandConstant('{app}\{#AppExe}');
  ForceDirectories(ExpandConstant('{group}'));
  try
    CreateShellLink(ExpandConstant('{group}\{#AppName}.lnk'), '', Exe, '', ExpandConstant('{app}'), '', 0, SW_SHOWNORMAL);
    if DesktopWanted then
      CreateShellLink(ExpandConstant('{autodesktop}\{#AppName}.lnk'), '', Exe, '', ExpandConstant('{app}'), '', 0,
        SW_SHOWNORMAL);
  except
    Log('shortcuts: ' + GetExceptionMessage);
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  Install: String;
begin
  if CurStep <> ssPostInstall then
    Exit;
  if NoConvert then
  begin
    Log('no conversion (/NOCONVERT)');
    SetGameIcon;
    MakeShortcuts;
    Exit;
  end;
  if WizardSilent then
    Install := SilentInstall
  else if not KeepData and CheckedOk then
    Install := InstallRoot
  else
    Install := '';
  if Install <> '' then
    ConvertWithRetry(Install);
  SetGameIcon;
  MakeShortcuts;
end;

// ---------- the uninstaller ----------

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Loc, Def: String;
begin
  if UserFolder = '' then
    Exit;
  Loc := LocationDir;
  Def := DefaultDataDir;
  if CurUninstallStep = usUninstall then
  begin
    if not IsConvertedDataDir(Loc) and not IsConvertedDataDir(Def) then
      Exit;
    RemoveDataChosen := HasParam('/REMOVEDATA');
#ifndef SmokeTest
    // the smoke build never offers it: outside the smoke test's own %APPDATA% its user folder is the real game's (a
    // leftover smoke install, uninstalled from Settings with Yes, removed the real converted data)
    if not RemoveDataChosen and not UninstallSilent then
      RemoveDataChosen := MsgBox('Also remove the converted game data (about 0.7 GB)?' + #13#10#13#10 +
        'Only the converted data is removed. Your saves, classes, settings, mods and logs stay in ' + UserFolder +
        '.', mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES;
#endif
    Log('remove the converted data: ' + IntToStr(Ord(RemoveDataChosen)));
  end
  else if (CurUninstallStep = usPostUninstall) and RemoveDataChosen then
  begin
    if IsConvertedDataDir(Loc) then
    begin
      DelTree(Loc, True, True, True);
      DelTree(Loc + '.new', True, True, True);
      DelTree(Loc + '.old', True, True, True);
      Log('removed ' + Loc);
    end;
    if IsConvertedDataDir(Def) then
    begin
      DelTree(Def, True, True, True);
      DelTree(Def + '.new', True, True, True);
      DelTree(Def + '.old', True, True, True);
      Log('removed ' + Def);
    end;
    DeleteFile(LocationFile);
  end;
end;
