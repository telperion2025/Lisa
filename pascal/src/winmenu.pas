{ winmenu.pas - the window's own menu: the disks and the settings of the
  running Lisa, drawn over its screen (display.pas puts it on the window).

  It is drawn here, dot by dot, into an ARGB buffer, with an 8x8 font
  (font8x8.inc) doubled in height: SDL2 has no widgets and no file
  dialog, and this way it looks and works the same on every host.

  Pages:
    Disks     each floppy drive with its disk: insert (a file browser),
              eject (a Lisa 1 Twiggy drive's button, which asks the OS),
              pull out (as a paper clip in the eject hole: the Lisa 2's
              Sony drive has no button), write protect; new blank 400K and
              800K disks; the hard disk, which changes only while the Lisa
              is off.
    Settings  every setting of settings.pas, with its value. A choice
              steps to the next value (Return, a click or Right; Left
              goes back); a file opens the browser. Each change is saved
              to the settings file at once. Those marked "restart" take
              effect when the Lisa starts up again; the rest apply now.
    Browse    a folder's files and folders, for a disk image or a file
              setting.
  When the OS has turned the power off the menu stays open with "Start up
  again", which starts lisarun again with the saved settings.

  Keys while it is open: Up/Down choose, Return or a click acts,
  Left/Right step a setting, Tab changes page, Page Up/Down scroll, a
  letter or digit goes to the next item starting with it, Escape goes
  back or closes.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit winmenu;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

uses SysUtils, Classes, Math, crc, machine, sonydisk, settings, cops, hdinstall;

{$I font8x8.inc}

const
  ROW_H = 16;                 { a text line: the 8x8 font doubled in height }
  CHAR_W = 8;

  { actions }
  A_NONE = 0; A_TAB = 1; A_INSERT = 2; A_BUTTON = 3; A_PULL = 4; A_PROTECT = 5;
  A_BLANK = 6; A_HD = 7; A_SETTING = 8; A_RESET = 9; A_OPEN = 10; A_UP = 11;
  A_PICK = 12; A_NOFILE = 13; A_CANCEL = 14; A_STARTUP = 15; A_QUIT = 16;
  A_INSTALL = 17;

  { colours, ARGB }
  C_BACKDROP = $B0000000; C_PAPER = $FFFFFFFF; C_INK = $FF000000;
  C_GREY = $FF8C8C8C; C_ERROR = $FFC00000; C_LIGHT = $FFE4E4E4;

type
  TMenuPage = (mpDisks, mpSettings, mpBrowse);

  TMenuItem = record
    Text: string;
    Right: string;            { drawn right-aligned (a setting's value) }
    Action: Integer;
    Arg: Integer;
    Key: string;              { the setting, or the file for A_PICK/A_OPEN }
    Enabled: Boolean;
    Hint: string;             { shown at the foot while chosen }
  end;

  TLiveEvent = procedure(const Key: string) of object;
  TNotifyProc = procedure of object;

  TWinMenu = class
  private
    FItems: array of TMenuItem;
    FSel, FTop: Integer;
    FPage, FBack: TMenuPage;
    FBrowseDir: string;
    FBrowseFor: string;       { 'drive0', 'drive1' or a setting key }
    FMessage: string;
    FError: Boolean;
    FRomCrc, FIoCrc: string;
    FDirty: Boolean;
    procedure Add(const Text: string; Action: Integer = A_NONE; Arg: Integer = 0;
      Enabled: Boolean = True; const Hint: string = ''; const Key: string = ''; const Right: string = '');
    procedure Build;
    procedure BuildDisks;
    procedure BuildSettings;
    procedure BuildBrowse;
    procedure Act(Index: Integer; Step: Integer = 1);
    procedure SaveSettings;
    procedure StartBrowse(const ForWhat, Dir: string);
    procedure Picked(const Path: string);
    procedure Install(Which: Integer);
    function Rows: Integer;
    function ListTop: Integer;
    function ItemAt(X, Y: Integer): Integer;
    procedure Fill(X, Y, FW, FH: Integer; C: LongWord);
    procedure Text(X, Y: Integer; const S: string; C: LongWord);
    procedure MoveSel(D: Integer);
    procedure Visible;
  public
    W, H: Integer;
    Pixels: array of LongWord;
    IsOpen: Boolean;
    M: TLisaMachine;
    Cfg: TLisaSettings;
    SettingsPath: string;
    RomDir: string;
    { The OS has turned the power off: the menu offers to start up again. }
    PoweredOff: Boolean;
    { A setting that applies at once was changed. }
    OnLive: TLiveEvent;
    { "Start up again" and "Quit", when the Lisa is off. }
    OnStartUp, OnQuit: TNotifyProc;
    { An install chosen on the Disks page (as lisarun --install takes it)
      and the folder of its diskettes: lisarun starts again to run it. }
    InstallRequest, InstallDir: string;
    constructor Create(AW, AH: Integer);
    procedure Resize(AW, AH: Integer);
    procedure Show(Page: TMenuPage = mpDisks);
    procedure Hide;
    { Something changed (a disk went in or out): rebuild before drawing. }
    procedure Changed;
    { Redraws into Pixels if anything changed; True if it did. }
    function Draw: Boolean;
    procedure Click(X, Y: Integer; Right: Boolean);
    procedure Hover(X, Y: Integer);
    procedure Wheel(Dy: Integer);
    { SDL scancodes: Up 82, Down 81, Left 80, Right 79, Return 40, Escape
      41, Tab 43, Page Up 75, Page Down 78. }
    procedure Key(Scancode: Integer);
    { A message at the foot of the menu (and, when it is closed, the
      window's title shows it a while). Errors are red. }
    procedure Note(const S: string; IsError: Boolean = False);
    property Message: string read FMessage;
    property MessageIsError: Boolean read FError;
    { The disk actions, also used by the window's keys and drag and drop.
      Drive -1 is the default drive. }
    function InsertImage(const Path: string; Drive: Integer): Boolean;
    procedure Eject(Drive: Integer; Pull: Boolean);
    { Opens the file browser to insert a disk in a drive (F8); a note if
      the drive is full. }
    procedure InsertDialog(Drive: Integer);
    function DriveName(Drive: Integer): string;
    function DriveCount: Integer;
    { Index (0/1) of drive -1. }
    function RealDrive(Drive: Integer): Integer;
    function DiskFolder: string;
    { A new blank 400K (Sides 1) or 800K (2) disk in the disk folder,
      inserted if the drive is empty. }
    procedure NewBlank(Sides: Integer);
    { Sets a setting, saves the settings file and applies it if it can be
      (as choosing it on the Settings page does). }
    procedure ChangeSetting(const SettingKey, Value: string);
  end;

{ The CRC-32 of a file, as 8 hex digits ('missing' if it cannot be read). }
function FileCrc(const Path: string): string;

{ S cut to N characters, keeping its end (for file names). }
function Shorten(const S: string; N: Integer): string;

implementation

function FileCrc(const Path: string): string;
var f: TFileStream; b: array of Byte; c: LongWord;
begin
  Result := 'missing';
  if not FileExists(Path) then Exit;
  try
    f := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
    try
      SetLength(b, f.Size);
      if f.Size > 0 then f.ReadBuffer(b[0], f.Size);
    finally
      f.Free;
    end;
    c := crc32(0, nil, 0);
    if Length(b) > 0 then c := crc32(c, @b[0], Length(b));
    Result := IntToHex(c, 8);
  except
    Result := 'unreadable';
  end;
end;

function Shorten(const S: string; N: Integer): string;
begin
  if N < 4 then N := 4;
  if Length(S) <= N then Result := S
  else Result := '...' + Copy(S, Length(S) - N + 4, N - 3);
end;

constructor TWinMenu.Create(AW, AH: Integer);
begin
  inherited Create;
  Resize(AW, AH);
  FPage := mpDisks;
end;

procedure TWinMenu.Resize(AW, AH: Integer);
begin
  W := AW; H := AH;
  SetLength(Pixels, W * H);
  FDirty := True;
end;

procedure TWinMenu.Show(Page: TMenuPage);
begin
  IsOpen := True;
  FPage := Page;
  FSel := -1; FTop := 0;
  Build;
  MoveSel(1);
  FDirty := True;
end;

procedure TWinMenu.Hide;
begin
  if PoweredOff then Exit;      { stays open while the Lisa is off }
  IsOpen := False;
end;

procedure TWinMenu.Changed;
begin
  FDirty := True;
end;

procedure TWinMenu.Note(const S: string; IsError: Boolean);
begin
  FMessage := S;
  FError := IsError;
  FDirty := True;
end;

function TWinMenu.DriveCount: Integer;
begin
  if M.Bus.IO.Fdc.Twiggy then Result := 2 else Result := 1;
end;

function TWinMenu.RealDrive(Drive: Integer): Integer;
begin
  if (Drive < 0) or not M.Bus.IO.Fdc.Twiggy then Result := M.Bus.IO.Fdc.DefaultDrive
  else Result := Drive;
end;

function TWinMenu.DriveName(Drive: Integer): string;
begin
  if not M.Bus.IO.Fdc.Twiggy then
  begin
    if M.Bus.IO.Fdc.DoubleSided then Result := 'Floppy drive (800K Sony)'
    else Result := 'Floppy drive (400K Sony)';
  end
  else if RealDrive(Drive) = 0 then Result := 'Upper drive (Twiggy)'
  else Result := 'Lower drive (Twiggy)';
end;

function TWinMenu.DiskFolder: string;
var d: TSonyImage; i: Integer;
begin
  Result := Cfg['disk-folder'];
  if (Result <> '') and DirectoryExists(Result) then Exit;
  { else the folder of the disk in a drive, or of the last one inserted }
  for i := 0 to 1 do
  begin
    d := M.Bus.IO.Fdc.Drives[i];
    if (d <> nil) and (d.Path <> '') then Exit(ExtractFileDir(ExpandFileName(d.Path)));
  end;
  if Length(M.DiskPaths) > 0 then
    Exit(ExtractFileDir(ExpandFileName(M.DiskPaths[High(M.DiskPaths)])));
  { else beside the hard disk, else here }
  if Cfg['hd'] <> '' then Exit(ExtractFileDir(ExpandFileName(Cfg['hd'])));
  Result := GetCurrentDir;
end;

function TWinMenu.InsertImage(const Path: string; Drive: Integer): Boolean;
var d: Integer; err: string;
begin
  Result := False;
  d := RealDrive(Drive);
  if M.Bus.IO.Fdc.Drives[d] <> nil then
  begin
    Note(DriveName(d) + ' has a disk in it: eject it first', True);
    Exit;
  end;
  if not FileExists(Path) then
  begin
    Note('no such file: ' + Path, True);
    Exit;
  end;
  if not M.TryInsertDisk(Path, d, err) then
  begin
    Note(err, True);
    Exit;
  end;
  if M.Disk.Twiggy <> M.Bus.IO.Fdc.Twiggy then
    Note(Format('%s is a %s disk in a %s drive: the Lisa may not read it',
      [ExtractFileName(Path), BoolToStr(M.Disk.Twiggy, 'Twiggy', 'Sony'),
       BoolToStr(M.Bus.IO.Fdc.Twiggy, 'Twiggy', 'Sony')]), True)
  else if M.Disk.WriteProtected then
    Note('inserted ' + ExtractFileName(Path) + ' (write-protected)')
  else Note('inserted ' + ExtractFileName(Path));
  Result := True;
  FDirty := True;
end;

procedure TWinMenu.Eject(Drive: Integer; Pull: Boolean);
var d: Integer; name: string;
begin
  d := RealDrive(Drive);
  if M.Bus.IO.Fdc.Drives[d] = nil then
  begin
    Note(DriveName(d) + ' is empty', True);
    Exit;
  end;
  name := ExtractFileName(M.Bus.IO.Fdc.Drives[d].Path);
  M.DiskError := '';
  if not Pull and M.Bus.IO.Fdc.Twiggy then
  begin
    M.Bus.IO.Fdc.PressButton(d);
    Note('pressed the eject button: the Lisa puts the disk''s files away, then ejects it');
  end
  else
  begin
    M.Bus.IO.Fdc.ForceEject(d);
    if M.DiskError <> '' then Note(M.DiskError, True)
    else if M.Bus.IO.Fdc.Twiggy then Note('pulled ' + name + ' out')
    else Note('pulled ' + name + ' out (use Eject on the Lisa''s desktop to put a disk away first)');
  end;
  FDirty := True;
end;

procedure TWinMenu.InsertDialog(Drive: Integer);
var d: Integer;
begin
  d := RealDrive(Drive);
  if M.Bus.IO.Fdc.Drives[d] <> nil then
  begin
    { look for an empty drive on a Lisa 1 }
    if M.Bus.IO.Fdc.Twiggy and (Drive < 0) and (M.Bus.IO.Fdc.Drives[1 - d] = nil) then d := 1 - d
    else
    begin
      Note(DriveName(d) + ' has a disk in it: eject it first (F9)', True);
      Exit;
    end;
  end;
  IsOpen := True;
  StartBrowse('drive' + IntToStr(d), DiskFolder);
  FDirty := True;
end;

procedure TWinMenu.NewBlank(Sides: Integer);
var dir, path: string; n: Integer; img: TSonyImage; size: string;
begin
  if Sides = 2 then size := '800K' else size := '400K';
  dir := IncludeTrailingPathDelimiter(DiskFolder);
  n := 1;
  repeat
    path := dir + Format('blank-%s-%d.dc42', [size, n]);
    Inc(n);
  until not FileExists(path);
  img := TSonyImage.CreateBlank(Sides, 'blank ' + size);
  try
    try
      img.SaveToFile(path);
    except
      on E: Exception do
      begin
        Note('could not make ' + path + ': ' + E.Message, True);
        Exit;
      end;
    end;
  finally
    img.Free;
  end;
  if (M.Bus.IO.Fdc.Disk = nil) and not M.Bus.IO.Fdc.Twiggy then
  begin
    if InsertImage(path, -1) then
      Note('made and inserted ' + ExtractFileName(path) + ' in ' + ExtractFileDir(path) +
        ': the Lisa offers to initialize it');
  end
  else Note('made ' + path);
  FDirty := True;
end;

{ What is missing of each system's diskettes in Dir ('' if none). }
function MissingDisks(const What, Dir: string): string;
var first, rest, left, err, miss: string; disks: TDiskList;
begin
  Result := '';
  left := What;
  while left <> '' do
  begin
    { not SplitInstall(left, first, left, ...): an out string is cleared
      before the call reads it }
    if not SplitInstall(left, first, rest, err) then Exit(err);
    left := rest;
    if not FindInstallDisks(first, Dir, disks, miss) then
    begin
      if Result <> '' then Result := Result + '; ';
      Result := Result + miss;
    end;
  end;
end;

procedure TWinMenu.Install(Which: Integer);
{ 0-2 a new hard disk with both, the Office System, the Workshop; 3-4 the
  Workshop or the Office System added to this one. The diskettes come
  from the disk folder (or build/disks); lisarun then starts again with
  --install, and the window shows the installers at work. }
var what, dir, miss, v: string; i: Integer;
begin
  if not PoweredOff then
  begin
    Note('installs run only while the Lisa is off: shut it down first (F12)', True);
    Exit;
  end;
  if (Cfg['model'] = 'lisa1') or (Cfg['model'] = 'macxl') or (Cfg['boot-rom'] = '3A') then
  begin
    Note('the Office System 3.0 and the Workshop 3.0 install on a Lisa 2: set the model to 2/5 or 2/10', True);
    Exit;
  end;
  case Which of
    0: what := 'office+workshop';
    1, 4: what := 'office';
  else what := 'workshop';
  end;
  { every system's diskettes must be there before anything is changed:
    in the disk folder, else in build/disks (where the scripts put them) }
  dir := DiskFolder;
  miss := MissingDisks(what, dir);
  if (miss <> '') and (MissingDisks(what, 'build' + PathDelim + 'disks') = '') then
  begin
    dir := ExpandFileName('build' + PathDelim + 'disks');
    miss := '';
  end;
  if miss <> '' then
  begin
    Note(miss + ' (set the disk folder in Settings to where the diskettes are)', True);
    Exit;
  end;
  if Which <= 2 then
  begin
    i := 1;
    repeat
      v := IncludeTrailingPathDelimiter(DiskFolder) + Format('hard-disk-%d.img', [i]);
      Inc(i);
    until not FileExists(v);
    ChangeSetting('hd', v);
    if FError then Exit;
  end
  else if Cfg['hd'] = '' then
  begin
    Note('there is no hard disk to add to: choose one first', True);
    Exit;
  end;
  { start up from the hard disk once the installers have run }
  ChangeSetting('disk', '');
  InstallRequest := what;
  InstallDir := dir;
  Note('installing ' + StringReplace(what, '+', ' and ', []) + ' onto ' + Cfg['hd']);
  if Assigned(OnStartUp) then OnStartUp;
end;

procedure TWinMenu.Add(const Text: string; Action: Integer; Arg: Integer; Enabled: Boolean;
  const Hint: string; const Key: string; const Right: string);
var n: Integer;
begin
  n := Length(FItems);
  SetLength(FItems, n + 1);
  FItems[n].Text := Text;
  FItems[n].Action := Action;
  FItems[n].Arg := Arg;
  FItems[n].Enabled := Enabled and (Action <> A_NONE);
  FItems[n].Hint := Hint;
  FItems[n].Key := Key;
  FItems[n].Right := Right;
end;

procedure TWinMenu.BuildDisks;
var d, k: Integer; img: TSonyImage; s, hd: string; off: Boolean;
begin
  off := PoweredOff;
  if off then
  begin
    Add('The Lisa is off.');
    Add('  Start up again', A_STARTUP, 0, True,
      'Starts lisarun again with the saved settings (F12 does the same)');
    Add('  Quit', A_QUIT, 0, True, 'Closes the window (so does closing it)');
    Add('');
  end;
  for k := 0 to DriveCount - 1 do
  begin
    if DriveCount = 1 then d := -1 else d := k;
    img := M.Bus.IO.Fdc.Drives[RealDrive(d)];
    Add(DriveName(d));
    if img = nil then Add('  empty')
    else
    begin
      s := '  ' + ExtractFileName(img.Path);
      if img.WriteProtected then s := s + '  [write-protected]';
      if img.Dirty then s := s + '  [changed]';
      Add(s);
    end;
    Add('  Insert a disk...', A_INSERT, d, img = nil,
      'Choose a disk image (or drop one on the window; F8)');
    if M.Bus.IO.Fdc.Twiggy then
      Add('  Eject (the drive''s button)', A_BUTTON, d, img <> nil,
        'The Lisa puts the disk''s files away, then ejects it (F9; Shift-F9 the lower drive)');
    Add('  Pull the disk out', A_PULL, d, img <> nil,
      BoolToStr(M.Bus.IO.Fdc.Twiggy, 'Takes the disk out at once, without asking the Lisa',
        'The Sony drive has no eject button: eject on the Lisa''s desktop first (F9 pulls it out)'));
    if img <> nil then
      Add('  Write protect: ' + BoolToStr(img.WriteProtected, 'on', 'off'), A_PROTECT, d, True,
        'The write-protect tab: the Lisa cannot change a protected disk')
    else Add('  Write protect', A_PROTECT, d, False);
    Add('');
  end;
  if not M.Bus.IO.Fdc.Twiggy then
  begin
    Add('  New blank 400K disk', A_BLANK, 1, True,
      'Makes an empty disk image in ' + Shorten(DiskFolder, 50) + ' and inserts it');
    Add('  New blank 800K disk', A_BLANK, 2, True,
      'Makes an empty two-sided disk image (needs the 800K drive in Settings)');
    Add('');
  end;
  if M.Bus.IO.HardDisk <> nil then hd := M.Bus.IO.HardDisk.Path else hd := '';
  Add('Hard disk');
  if hd = '' then Add('  none') else Add('  ' + Shorten(hd, 70));
  if Cfg['hd'] <> hd then Add('  next start-up: ' + Shorten(BoolToStr(Cfg['hd'] = '', 'none', Cfg['hd']), 60));
  Add('  Choose another hard disk...', A_HD, 0, True,
    BoolToStr(off, 'Takes effect when the Lisa starts up again',
      'Only while the Lisa is off: shut it down first (F12)'));
  Add('  New blank hard disk', A_HD, 1, True,
    BoolToStr(off, 'A new, empty hard disk image when the Lisa starts up again (install a system on it)',
      'Only while the Lisa is off: shut it down first (F12)'));
  if not M.Bus.IO.Fdc.Twiggy then
  begin
    Add('  New hard disk: Office System and Workshop', A_INSTALL, 0, True,
      BoolToStr(off, 'Runs both installers onto a new hard disk; the Environments window then offers both',
        'Only while the Lisa is off: shut it down first (F12)'));
    Add('  New hard disk: Office System', A_INSTALL, 1, True,
      BoolToStr(off, 'Runs the Office System installer onto a new hard disk',
        'Only while the Lisa is off: shut it down first (F12)'));
    Add('  New hard disk: Workshop', A_INSTALL, 2, True,
      BoolToStr(off, 'Runs the Workshop installer onto a new hard disk',
        'Only while the Lisa is off: shut it down first (F12)'));
    Add('  Add the Workshop to this hard disk', A_INSTALL, 3, hd <> '',
      BoolToStr(off, 'The Workshop installer with Don''t Erase: the Office System stays, and you choose at start-up',
        'Only while the Lisa is off: shut it down first (F12)'));
    Add('  Add the Office System to this hard disk', A_INSTALL, 4, hd <> '',
      BoolToStr(off, 'The Office System installer with Don''t Erase: the Workshop stays, and you choose at start-up',
        'Only while the Lisa is off: shut it down first (F12)'));
  end;
  Add('');
  Add('Keys: F10 or right-click this menu, F8 insert, F9 eject, F12 power');
end;

procedure TWinMenu.BuildSettings;
var i: Integer; d: TSettingDef; v, right, hint: string;
begin
  for i := 0 to SETTING_COUNT - 1 do
  begin
    d := SETTING_DEFS[i];
    if (d.Key = 'disk2') and (Cfg['model'] <> 'lisa1') then Continue;
    v := Cfg[d.Key];
    if (d.Kind = skPath) and (v = '') then v := 'none'
    else if d.Kind = skPath then v := Shorten(v, 44);
    right := v;
    if d.Restart then right := right + ' *';
    case d.Kind of
      skChoice: hint := 'Return/Right next, Left back: ' +
                  StringReplace(d.Choices, '|', ' ', [rfReplaceAll]);
      skPath: hint := 'Choose a file (or none)';
      skText: if d.Key = 'clock' then hint := 'host or fixed here; a date can be put in the settings file'
              else if Copy(d.Key, 1, 5) = 'port-' then
                hint := 'Return: none, modem, pty, loop; tcp:, exec:, pty:LINK, file: in the settings file'
              else hint := 'Change it in the settings file';
    end;
    if d.Key = 'boot-rom' then hint := 'ROM file CRC-32: ' + FRomCrc
    else if d.Key = 'io-rom' then hint := 'Lisa 1 Twiggy ROM revision. ROM file CRC-32: ' + FIoCrc;
    if d.Restart then hint := hint + '. * = when the Lisa starts up again';
    Add('  ' + d.Title, A_SETTING, i, (d.Kind <> skText) or (d.Key = 'clock') or
      (Copy(d.Key, 1, 5) = 'port-'), hint, d.Key, right);
  end;
  Add('');
  Add('  Reset to defaults', A_RESET, 0, True,
    'Every setting back to its default, except the disk and file names');
  Add('Settings file: ' + Shorten(SettingsPath, 60));
  Add('* takes effect when the Lisa starts up again; the rest apply now');
end;

procedure TWinMenu.BuildBrowse;
var sr: TSearchRec; dirs, files: TStringList; i: Integer; title: string;
begin
  if Copy(FBrowseFor, 1, 5) = 'drive' then
    title := 'Insert in ' + DriveName(StrToInt(Copy(FBrowseFor, 6, 2)))
  else title := 'Choose: ' + SETTING_DEFS[TLisaSettings.IndexOf(FBrowseFor)].Title;
  Add(title + ' - ' + Shorten(FBrowseDir, 60));
  Add('  Cancel', A_CANCEL, 0, True, 'Back (Escape)');
  if FBrowseFor = 'disk-folder' then
    Add('  (use this folder)', A_NOFILE, 0, True, 'Insert a disk... starts here')
  else if Copy(FBrowseFor, 1, 5) <> 'drive' then
    Add('  (none)', A_NOFILE, 0, True, 'No file for this setting');
  Add('  .. (the folder above)', A_UP, 0, True, ExtractFileDir(ExcludeTrailingPathDelimiter(FBrowseDir)));
  dirs := TStringList.Create;
  files := TStringList.Create;
  try
    if FindFirst(IncludeTrailingPathDelimiter(FBrowseDir) + AllFilesMask, faAnyFile, sr) = 0 then
    begin
      repeat
        if (sr.Name = '') or (sr.Name[1] = '.') then Continue;
        if (sr.Attr and faDirectory) <> 0 then dirs.Add(sr.Name)
        else files.Add(sr.Name);
      until FindNext(sr) <> 0;
      FindClose(sr);
    end;
    dirs.Sort; files.Sort;
    for i := 0 to dirs.Count - 1 do
      Add('  ' + dirs[i] + PathDelim, A_OPEN, 0, True, 'Open the folder', dirs[i]);
    for i := 0 to files.Count - 1 do
      Add('  ' + files[i], A_PICK, 0, True, 'Choose this file', files[i]);
    if dirs.Count + files.Count = 0 then Add('  (empty folder)');
  finally
    dirs.Free; files.Free;
  end;
end;

procedure TWinMenu.Build;
var oldKey: string;
begin
  oldKey := '';
  SetLength(FItems, 0);
  case FPage of
    mpDisks: BuildDisks;
    mpSettings: BuildSettings;
    mpBrowse: BuildBrowse;
  end;
  if FSel >= Length(FItems) then FSel := Length(FItems) - 1;
  if oldKey = '' then ;
end;

procedure TWinMenu.StartBrowse(const ForWhat, Dir: string);
begin
  FBack := FPage;
  FBrowseFor := ForWhat;
  FBrowseDir := Dir;
  if not DirectoryExists(FBrowseDir) then FBrowseDir := GetCurrentDir;
  FPage := mpBrowse;
  FSel := -1; FTop := 0;
  Build;
  MoveSel(1);
end;

procedure TWinMenu.SaveSettings;
begin
  try
    Cfg.SaveToFile(SettingsPath);
  except
    on E: Exception do Note('could not save ' + SettingsPath + ': ' + E.Message, True);
  end;
end;

procedure TWinMenu.ChangeSetting(const SettingKey, Value: string);
var i: Integer;
begin
  i := TLisaSettings.IndexOf(SettingKey);
  Cfg.Errors.Clear;
  if not Cfg.Put(SettingKey, Value) then
  begin
    Note(Cfg.Errors.Text, True);
    Exit;
  end;
  SaveSettings;
  if FError then Exit;
  if SETTING_DEFS[i].Restart then
    Note(SETTING_DEFS[i].Title + ': ' + BoolToStr(Value = '', 'none', Value) +
      ' - saved; it takes effect when the Lisa starts up again')
  else
  begin
    Note(SETTING_DEFS[i].Title + ': ' + BoolToStr(Value = '', 'none', Value) + ' - saved');
    if Assigned(OnLive) then OnLive(SettingKey);
  end;
  if (SettingKey = 'boot-rom') or (SettingKey = 'io-rom') or (SettingKey = 'model') then FRomCrc := '';
end;

procedure TWinMenu.Picked(const Path: string);
var d: Integer;
begin
  FPage := FBack;
  if Copy(FBrowseFor, 1, 5) = 'drive' then
  begin
    d := StrToInt(Copy(FBrowseFor, 6, 2));
    { inserted: back to the Lisa, which is waiting for it; the browser
      starts in this folder next time }
    if InsertImage(Path, d) then
    begin
      IsOpen := PoweredOff;
      if Cfg['disk-folder'] <> ExtractFileDir(Path) then
      begin
        Cfg.Put('disk-folder', ExtractFileDir(Path));
        try Cfg.SaveToFile(SettingsPath); except end;
      end;
    end;
  end
  else if (FBrowseFor = 'hd') and not PoweredOff then
    Note('the hard disk changes only while the Lisa is off: shut it down first', True)
  else ChangeSetting(FBrowseFor, Path);
  FSel := -1;
  Build;
  MoveSel(1);
end;

procedure TWinMenu.Act(Index: Integer; Step: Integer);
var it: TMenuItem; d: TSonyImage; v, keep: string; i: Integer;
const KEEP_KEYS: array[0..6] of string = ('disk', 'disk2', 'hd', 'card-hd', 'pram', 'printer', 'disk-folder');
begin
  if (Index < 0) or (Index >= Length(FItems)) then Exit;
  it := FItems[Index];
  if not it.Enabled then
  begin
    if it.Hint <> '' then Note(it.Hint, True);
    Exit;
  end;
  case it.Action of
    A_INSERT: StartBrowse('drive' + IntToStr(RealDrive(it.Arg)), DiskFolder);
    A_BUTTON: Eject(it.Arg, False);
    A_PULL: Eject(it.Arg, True);
    A_PROTECT:
      begin
        d := M.Bus.IO.Fdc.Drives[RealDrive(it.Arg)];
        if d <> nil then
        begin
          d.WriteProtected := not d.WriteProtected;
          Note(ExtractFileName(d.Path) + ': write protect ' + BoolToStr(d.WriteProtected, 'on', 'off'));
        end;
      end;
    A_BLANK: NewBlank(it.Arg);
    A_INSTALL: Install(it.Arg);
    A_HD:
      if not PoweredOff then
        Note('the hard disk changes only while the Lisa is off: shut it down first (F12)', True)
      else if it.Arg = 1 then
      begin
        { lisarun makes the image, blank, when it attaches a missing file }
        i := 1;
        repeat
          v := IncludeTrailingPathDelimiter(DiskFolder) + Format('hard-disk-%d.img', [i]);
          Inc(i);
        until not FileExists(v);
        ChangeSetting('hd', v);
        if not FError then Note('the Lisa starts up again with a new blank hard disk: ' + v);
      end
      else StartBrowse('hd', ExtractFileDir(ExpandFileName(BoolToStr(Cfg['hd'] = '', DiskFolder + PathDelim + 'x', Cfg['hd']))));
    A_SETTING:
      case SETTING_DEFS[it.Arg].Kind of
        skChoice: ChangeSetting(it.Key, Cfg.NextChoice(it.Key, Step));
        skPath:
          begin
            v := Cfg[it.Key];
            if v = '' then v := DiskFolder
            else if it.Key = 'disk-folder' then v := ExpandFileName(v)
            else v := ExtractFileDir(ExpandFileName(v));
            StartBrowse(it.Key, v);
          end;
        skText:
          if it.Key = 'clock' then
            if Cfg['clock'] = 'host' then ChangeSetting('clock', 'fixed')
            else ChangeSetting('clock', 'host')
          else if Copy(it.Key, 1, 5) = 'port-' then
            { none -> modem -> pty -> loop -> none; anything longer
              (tcp:, exec:, file:) goes back to none. }
            if (Cfg[it.Key] = '') or (Cfg[it.Key] = 'off') then ChangeSetting(it.Key, 'modem')
            else if Cfg[it.Key] = 'modem' then ChangeSetting(it.Key, 'pty')
            else if Cfg[it.Key] = 'pty' then ChangeSetting(it.Key, 'loop')
            else ChangeSetting(it.Key, '');
      end;
    A_RESET:
      begin
        for i := 0 to SETTING_COUNT - 1 do
        begin
          keep := '';
          for v in KEEP_KEYS do if v = SETTING_DEFS[i].Key then keep := v;
          if keep = '' then Cfg.Put(SETTING_DEFS[i].Key, SETTING_DEFS[i].Default);
        end;
        SaveSettings;
        if not FError then
        begin
          Note('settings back to their defaults (disks kept); * ones when the Lisa starts up again');
          if Assigned(OnLive) then OnLive('');
        end;
      end;
    A_OPEN:
      begin
        FBrowseDir := IncludeTrailingPathDelimiter(FBrowseDir) + it.Key;
        FSel := -1; FTop := 0;
      end;
    A_UP:
      begin
        FBrowseDir := ExtractFileDir(ExcludeTrailingPathDelimiter(FBrowseDir));
        if FBrowseDir = '' then FBrowseDir := PathDelim;
        FSel := -1; FTop := 0;
      end;
    A_PICK:
      begin
        v := IncludeTrailingPathDelimiter(FBrowseDir) + it.Key;
        if FBrowseFor = 'disk-folder' then v := ExcludeTrailingPathDelimiter(FBrowseDir);
        Picked(v);
        FDirty := True;
        Exit;
      end;
    A_NOFILE:
      begin
        if FBrowseFor = 'disk-folder' then Picked(ExcludeTrailingPathDelimiter(FBrowseDir))
        else Picked('');
        FDirty := True;
        Exit;
      end;
    A_CANCEL:
      begin
        FPage := FBack;
        FSel := -1;
      end;
    A_STARTUP: if Assigned(OnStartUp) then OnStartUp;
    A_QUIT: if Assigned(OnQuit) then OnQuit;
  end;
  Build;
  if FSel < 0 then MoveSel(1);
  FDirty := True;
end;

{ layout: the panel is inset 12 dots; the tabs on its first line, then the
  list, then the hint and the message on the last two lines }

function TWinMenu.Rows: Integer;
begin
  Result := (H - 24) div ROW_H - 5;
  if Result < 3 then Result := 3;
end;

function TWinMenu.ListTop: Integer;
begin
  Result := 12 + 2 * ROW_H;
end;

function TWinMenu.ItemAt(X, Y: Integer): Integer;
var r: Integer;
begin
  Result := -1;
  if (X < 12) or (X >= W - 12) or (Y < ListTop) then Exit;
  r := (Y - ListTop) div ROW_H;
  if r >= Rows then Exit;
  if FTop + r < Length(FItems) then Result := FTop + r;
end;

procedure TWinMenu.Visible;
begin
  if FSel < FTop then FTop := FSel;
  if FSel >= FTop + Rows then FTop := FSel - Rows + 1;
  if FTop < 0 then FTop := 0;
end;

procedure TWinMenu.MoveSel(D: Integer);
var i, n: Integer;
begin
  n := Length(FItems);
  if n = 0 then Exit;
  i := FSel;
  repeat
    Inc(i, D);
    if (i < 0) or (i >= n) then Exit;
  until FItems[i].Enabled;
  FSel := i;
  Visible;
  FDirty := True;
end;

procedure TWinMenu.Click(X, Y: Integer; Right: Boolean);
var i: Integer;
begin
  { the tabs }
  if (Y >= 12) and (Y < 12 + ROW_H) then
  begin
    if (X >= 20) and (X < 20 + 7 * CHAR_W) then begin FPage := mpDisks; FSel := -1; FTop := 0; Build; MoveSel(1); end
    else if (X >= 20 + 8 * CHAR_W) and (X < 20 + 18 * CHAR_W) then
    begin
      FPage := mpSettings; FSel := -1; FTop := 0; Build; MoveSel(1);
    end
    else if X >= W - 12 - 10 * CHAR_W then Hide;
    FDirty := True;
    Exit;
  end;
  i := ItemAt(X, Y);
  if i < 0 then Exit;
  FSel := i;
  if Right then Act(i, -1) else Act(i, 1);
end;

procedure TWinMenu.Hover(X, Y: Integer);
var i: Integer;
begin
  i := ItemAt(X, Y);
  if (i >= 0) and (i <> FSel) and (FItems[i].Action <> A_NONE) then
  begin
    FSel := i;
    FDirty := True;
  end;
end;

procedure TWinMenu.Wheel(Dy: Integer);
begin
  FTop := EnsureRange(FTop - Dy * 3, 0, Max(0, Length(FItems) - Rows));
  FDirty := True;
end;

procedure TWinMenu.Key(Scancode: Integer);
var ch: Char; i, k: Integer;
begin
  { a letter or digit: the next item that starts with it }
  if Scancode in [4..39] then
  begin
    if Scancode <= 29 then ch := Chr(Ord('a') + Scancode - 4)
    else if Scancode = 39 then ch := '0'
    else ch := Chr(Ord('1') + Scancode - 30);
    for k := 1 to Length(FItems) do
    begin
      i := (FSel + k) mod Length(FItems);
      if FItems[i].Enabled and (LowerCase(Copy(Trim(FItems[i].Text), 1, 1)) = ch) then
      begin
        FSel := i;
        Visible;
        Break;
      end;
    end;
    FDirty := True;
    Exit;
  end;
  case Scancode of
    82: MoveSel(-1);
    81: MoveSel(1);
    75: begin MoveSel(-Rows); if FSel < 0 then MoveSel(1); end;
    78: MoveSel(Rows);
    40, 88: Act(FSel, 1);
    79: if (FSel >= 0) and (FItems[FSel].Action = A_SETTING) then Act(FSel, 1);
    80: if (FSel >= 0) and (FItems[FSel].Action = A_SETTING) then Act(FSel, -1)
        else if FPage = mpBrowse then Act(-1);
    43:
      begin
        if FPage = mpDisks then FPage := mpSettings else FPage := mpDisks;
        FSel := -1; FTop := 0; Build; MoveSel(1);
      end;
    41:
      if FPage = mpBrowse then
      begin
        FPage := FBack; FSel := -1; Build; MoveSel(1);
      end
      else Hide;
  end;
  FDirty := True;
end;

procedure TWinMenu.Fill(X, Y, FW, FH: Integer; C: LongWord);
var i, j: Integer;
begin
  for j := Max(Y, 0) to Min(Y + FH, H) - 1 do
    for i := Max(X, 0) to Min(X + FW, W) - 1 do
      Pixels[j * W + i] := C;
end;

procedure TWinMenu.Text(X, Y: Integer; const S: string; C: LongWord);
var k, r, b, px: Integer; ch: Integer; bits: Byte;
begin
  for k := 1 to Length(S) do
  begin
    px := X + (k - 1) * CHAR_W;
    if px + CHAR_W > W then Break;
    ch := Ord(S[k]);
    if (ch < 32) or (ch > 126) then ch := Ord('?');
    for r := 0 to 7 do
    begin
      bits := FONT8X8[ch, r];
      if bits = 0 then Continue;
      for b := 0 to 7 do
        if (bits and (1 shl b)) <> 0 then
        begin
          if (Y + 2 * r + 1 < H) and (px + b < W) and (Y >= 0) then
          begin
            Pixels[(Y + 2 * r) * W + px + b] := C;
            Pixels[(Y + 2 * r + 1) * W + px + b] := C;
          end;
        end;
    end;
  end;
end;

function TWinMenu.Draw: Boolean;
var i, r, y, cols, x0, x1: Integer; it: TMenuItem; fg, bg: LongWord; s, foot: string;
begin
  Result := FDirty;
  if not FDirty then Exit;
  FDirty := False;
  if FPage <> mpBrowse then
  begin
    Build;
    if (FSel < 0) or (FSel >= Length(FItems)) then begin FSel := -1; MoveSel(1); end;
  end;
  if (FPage = mpSettings) and (FRomCrc = '') and (RomDir <> '') then
  begin
    s := Cfg['boot-rom'];
    if s = 'model' then
      if Cfg['model'] = 'macxl' then s := '3A' else s := 'H';
    if s = '3A' then
      FRomCrc := FileCrc(IncludeTrailingPathDelimiter(RomDir) + 'macxl_boot_hi_A.bin') + ' ' +
                 FileCrc(IncludeTrailingPathDelimiter(RomDir) + 'macxl_boot_lo_A.bin')
    else if s[1] in ['B', 'C'] then
      FRomCrc := FileCrc(IncludeTrailingPathDelimiter(RomDir) + 'lisa1_boot_hi_' + s + '.bin') + ' ' +
                 FileCrc(IncludeTrailingPathDelimiter(RomDir) + 'lisa1_boot_lo_' + s + '.bin')
    else
      FRomCrc := FileCrc(IncludeTrailingPathDelimiter(RomDir) + 'lisa2_boot_hi_' + s + '.bin') + ' ' +
                 FileCrc(IncludeTrailingPathDelimiter(RomDir) + 'lisa2_boot_lo_' + s + '.bin');
    FRomCrc := s + ' hi/lo ' + FRomCrc;
    { the I/O board's floppy controller ROM: lisarun models the controller
      in code, so this is the file's, for comparison with a real board }
    if Cfg['model'] = 'lisa1' then
    begin
      s := Cfg['io-rom'];
      if s = 'model' then s := 'D';
      FIoCrc := '341-0138-' + s + ' ' + FileCrc(IncludeTrailingPathDelimiter(RomDir) + 'lisa1_io_rom_twiggy_0138' + s + '.bin');
    end
    else if Cfg['model'] = '2/5' then
      FIoCrc := '341-0290-B ' + FileCrc(IncludeTrailingPathDelimiter(RomDir) + 'lisa2_5_disk_rom_290B.bin')
    else
      FIoCrc := '341-0281-D ' + FileCrc(IncludeTrailingPathDelimiter(RomDir) + 'lisa2_10_disk_rom_281D.bin');
    Build;
  end;
  Fill(0, 0, W, H, C_BACKDROP);
  x0 := 12; x1 := W - 12;
  Fill(x0, 8, x1 - x0, H - 16, C_INK);
  Fill(x0 + 1, 9, x1 - x0 - 2, H - 18, C_PAPER);
  cols := (x1 - x0 - 24) div CHAR_W;
  { tabs }
  if FPage = mpDisks then
  begin
    Fill(20 - 2, 12, 7 * CHAR_W + 4, ROW_H, C_INK);
    Text(20, 12, ' Disks ', C_PAPER);
  end
  else Text(20, 12, ' Disks ', C_INK);
  if FPage = mpSettings then
  begin
    Fill(20 + 8 * CHAR_W - 2, 12, 10 * CHAR_W + 4, ROW_H, C_INK);
    Text(20 + 8 * CHAR_W, 12, ' Settings ', C_PAPER);
  end
  else Text(20 + 8 * CHAR_W, 12, ' Settings ', C_INK);
  if not PoweredOff then Text(x1 - 10 * CHAR_W, 12, 'Esc close', C_GREY);
  Fill(x0, 12 + ROW_H + 4, x1 - x0, 1, C_INK);
  { the list }
  for r := 0 to Rows - 1 do
  begin
    i := FTop + r;
    if i >= Length(FItems) then Break;
    it := FItems[i];
    y := ListTop + r * ROW_H;
    if it.Action = A_NONE then fg := C_INK
    else if it.Enabled then fg := C_INK
    else fg := C_GREY;
    bg := C_PAPER;
    if (i = FSel) and (it.Action <> A_NONE) then
    begin
      if it.Enabled then begin bg := C_INK; fg := C_PAPER; end
      else bg := C_LIGHT;
      Fill(x0 + 4, y, x1 - x0 - 8, ROW_H, bg);
    end;
    s := it.Text;
    if it.Right <> '' then
    begin
      Text(x0 + 8, y, Copy(s, 1, cols - Length(it.Right) - 2), fg);
      Text(x0 + 8 + (cols - Length(it.Right)) * CHAR_W, y, it.Right, fg);
    end
    else Text(x0 + 8, y, Copy(s, 1, cols), fg);
  end;
  if FTop > 0 then Text(x1 - 3 * CHAR_W, ListTop, '^', C_GREY);
  if FTop + Rows < Length(FItems) then Text(x1 - 3 * CHAR_W, ListTop + (Rows - 1) * ROW_H, 'v', C_GREY);
  { the foot: the chosen item's hint, then the last message }
  y := ListTop + Rows * ROW_H + 4;
  Fill(x0, y, x1 - x0, 1, C_INK);
  foot := '';
  if (FSel >= 0) and (FSel < Length(FItems)) then foot := FItems[FSel].Hint;
  Text(x0 + 8, y + 4, Copy(foot, 1, cols), C_GREY);
  s := StringReplace(Trim(FMessage), LineEnding, '; ', [rfReplaceAll]);
  if FError then fg := C_ERROR else fg := C_INK;
  Text(x0 + 8, y + 4 + ROW_H, Copy(s, 1, cols), fg);
end;

end.
