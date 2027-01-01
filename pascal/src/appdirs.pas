{ appdirs.pas - where the app keeps its machines and ROMs, and how lisarun
  starts when it is opened as an app (Lisa.app on a Mac, roadmap M10).

  Opened from the Finder (or with --app), lisarun has no arguments to go
  by. It then uses one folder for everything (SupportDir):

    macOS    ~/Library/Application Support/Lisa
    others   $XDG_DATA_HOME/lisa, else ~/.local/share/lisa
             (Windows: %APPDATA%\Lisa)

  and in it

    ROMs/                Apple's ROM images, if you have them (not
                         shipped with the app: they are Apple's). The app
                         does not need them: it runs on its own ROM S
                         (docs/synthetic-roms.md), built into it as
                         Resources/roms-synth. Machine, ROMs chooses.
                         The app's Resources/roms is looked in too, for a
                         build made with Apple's (make app WITH_ROMS=1)
    Machines/<name>/     one folder per machine: settings (the plain text
                         settings file of docs/settings.md), hd.image, the
                         parameter memory (pram.bin) and the printer's
                         output (printout.pdf). Paths in its settings are
                         relative to this folder, so a machine folder can
                         be moved or copied whole.
    Disks/               the floppy images: the file browser and the
                         Insert Floppy dialog start here
    current              the name of the machine to open
    rom-set              synthetic (the default) or apple

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit appdirs;

{$mode objfpc}{$H+}

interface

uses SysUtils, Classes;

const
  DEFAULT_MACHINE = 'Lisa 2-5';
  { A boot ROM every model can start from (ROM H). }
  KEY_ROM = 'lisa2_boot_hi_H.bin';

{ The app's folder (made if it is not there). }
function SupportDir: string;
function MachinesDir: string;
function DisksDir: string;
function UserRomDir: string;
{ The folder Apple's ROMs are in: UserRomDir, else the app bundle's own
  Resources/roms, else images/roms/lisa (a source checkout); '' if none has
  KEY_ROM. }
function FindRomDir: string;
{ The folder the replacement ROM S is in: the bundle's Resources/roms-synth,
  else build/synth beside a source checkout's build/lisarun; '' if neither
  has it ($LISA_SYNTH_DIR overrides both). }
function FindSynthDir: string;
{ The ROMs the app runs on: 'synthetic' (ROM S, the default) or 'apple'. }
function AppRomSet: string;
procedure SetAppRomSet(const RomSet: string);
{ Apple's boot ROM files Model needs that are not in Dir ('' if none is
  missing). }
function MissingAppleRoms(const Dir, Model: string): string;
{ The machine folder for Name. }
function MachineDir(const Name: string): string;
{ The machine last opened (current), else DEFAULT_MACHINE. }
function CurrentMachine: string;
procedure SetCurrentMachine(const Name: string);
{ Makes a machine folder with its settings for Model (lisa1, 2/5, 2/10 or
  macxl), if there is none. False, with Err, if it cannot. }
function MakeMachine(const Name, Model: string; out Err: string): Boolean;
{ The machines there are, by name. }
procedure ListMachines(L: TStrings);
{ A name for a model's machine that is not taken yet: 'Lisa 2-10',
  'Lisa 2-10 (2)'. }
function FreeMachineName(const Model: string): string;
function ModelTitle(const Model: string): string;
{ True when lisarun runs from inside an app bundle (…/Foo.app/Contents/MacOS). }
function InAppBundle: Boolean;
{ The bundle's Contents/Resources folder, or ''. }
function BundleResources: string;
{ The arguments lisarun runs with when opened as an app with no others:
  the window, the current machine's settings and the ROMs: the built-in
  ROM S unless Apple's are chosen (AppRomSet) and there. It changes to the
  machine folder, so the settings' relative paths are found. Note, if not
  '', is to be shown (Apple's ROMs chosen but missing: ROM S instead).
  False, with Err, if the machine folder cannot be made or there is no ROM
  to run on. }
function AppArguments(out Args: TStringList; out Err: string; out Note: string): Boolean;
{ The recently used disk images (most recent first), kept in SupportDir. }
procedure RecentDisks(L: TStrings);
procedure AddRecentDisk(const Path: string);

implementation

const
  { How many disk images the recent list keeps. }
  RECENT_MAX = 10;

function SupportDir: string;
var base: string;
begin
  {$if defined(darwin)}
  base := GetUserDir + 'Library/Application Support/Lisa';
  {$elseif defined(windows)}
  base := GetEnvironmentVariable('APPDATA');
  if base = '' then base := GetUserDir;
  base := IncludeTrailingPathDelimiter(base) + 'Lisa';
  {$else}
  base := GetEnvironmentVariable('XDG_DATA_HOME');
  if base = '' then base := GetUserDir + '.local/share';
  base := IncludeTrailingPathDelimiter(base) + 'lisa';
  {$endif}
  { LISA_APP_DIR puts it all somewhere else, for the tests. }
  if GetEnvironmentVariable('LISA_APP_DIR') <> '' then base := GetEnvironmentVariable('LISA_APP_DIR');
  ForceDirectories(base);
  Result := IncludeTrailingPathDelimiter(base);
end;

function MachinesDir: string;
begin
  Result := SupportDir + 'Machines' + PathDelim;
  ForceDirectories(Result);
end;

function DisksDir: string;
begin
  Result := SupportDir + 'Disks' + PathDelim;
  ForceDirectories(Result);
end;

function UserRomDir: string;
begin
  Result := SupportDir + 'ROMs' + PathDelim;
  ForceDirectories(Result);
end;

function InAppBundle: Boolean;
begin
  { Judged by the program's own path. }
  Result := Pos('.app' + PathDelim + 'Contents' + PathDelim + 'MacOS' + PathDelim,
    ExpandFileName(ParamStr(0))) > 0;
end;

function BundleResources: string;
var exe: string;
begin
  Result := '';
  if not InAppBundle then Exit;
  exe := ExtractFileDir(ExpandFileName(ParamStr(0)));          { …/Contents/MacOS }
  Result := IncludeTrailingPathDelimiter(ExtractFileDir(exe)) + 'Resources' + PathDelim;
end;

function FindRomDir: string;
var dirs: array[0..2] of string; i: Integer;
begin
  { LISA_APPLE_ROMS=none: look only in UserRomDir (scripts/check-app.sh) }
  if GetEnvironmentVariable('LISA_APPLE_ROMS') = 'none' then
  begin
    if FileExists(UserRomDir + KEY_ROM) then Exit(UserRomDir);
    Exit('');
  end;
  { The places in order; the first that has the key ROM is taken. }
  dirs[0] := UserRomDir;
  if BundleResources <> '' then dirs[1] := BundleResources + 'roms' + PathDelim else dirs[1] := '';
  { beside a source checkout's build/lisarun }
  dirs[2] := ExpandFileName(ExtractFileDir(ExpandFileName(ParamStr(0))) + '/../images/roms/lisa') + PathDelim;
  for i := 0 to High(dirs) do
    if (dirs[i] <> '') and FileExists(dirs[i] + KEY_ROM) then Exit(dirs[i]);
  Result := '';
end;

function FindSynthDir: string;
var dirs: array[0..1] of string; i: Integer; env: string;
begin
  { LISA_SYNTH_DIR: another folder ('none': as if there were none) }
  env := GetEnvironmentVariable('LISA_SYNTH_DIR');
  if env = 'none' then Exit('');
  if env <> '' then
  begin
    if FileExists(IncludeTrailingPathDelimiter(env) + 'synth_boot_hi.bin') then
      Exit(IncludeTrailingPathDelimiter(ExpandFileName(env)));
    Exit('');
  end;
  if BundleResources <> '' then dirs[0] := BundleResources + 'roms-synth' + PathDelim else dirs[0] := '';
  { a source checkout: build/synth beside build/lisarun }
  dirs[1] := ExtractFileDir(ExpandFileName(ParamStr(0))) + PathDelim + 'synth' + PathDelim;
  for i := 0 to High(dirs) do
    if (dirs[i] <> '') and FileExists(dirs[i] + 'synth_boot_hi.bin') then Exit(dirs[i]);
  Result := '';
end;

function AppRomSet: string;
var L: TStringList;
begin
  Result := 'synthetic';
  { No file, or one that cannot be read, means the default. }
  if not FileExists(SupportDir + 'rom-set') then Exit;
  L := TStringList.Create;
  try
    try
      L.LoadFromFile(SupportDir + 'rom-set');
      if (L.Count > 0) and (Trim(L[0]) = 'apple') then Result := 'apple';
    except
    end;
  finally
    L.Free;
  end;
end;

procedure SetAppRomSet(const RomSet: string);
var L: TStringList;
begin
  L := TStringList.Create;
  try
    L.Add(RomSet);
    try
      L.SaveToFile(SupportDir + 'rom-set');
    except
    end;
  finally
    L.Free;
  end;
end;

function MissingAppleRoms(const Dir, Model: string): string;
var need: array of string; f: string;
begin
  { the boot ROM is all lisarun must have: without the I/O ROM file the
    floppy controller's built-in tables stand in }
  if Model = 'macxl' then need := ['macxl_boot_hi_A.bin', 'macxl_boot_lo_A.bin']
  else need := ['lisa2_boot_hi_H.bin', 'lisa2_boot_lo_H.bin'];
  Result := '';
  { Collect the missing names, with commas between them. }
  for f in need do
    if (Dir = '') or not FileExists(IncludeTrailingPathDelimiter(Dir) + f) then
    begin
      if Result <> '' then Result := Result + ', ';
      Result := Result + f;
    end;
end;

function MachineDir(const Name: string): string;
begin
  Result := MachinesDir + Name + PathDelim;
end;

function CurrentMachine: string;
var L: TStringList;
begin
  Result := '';
  if FileExists(SupportDir + 'current') then
  { The file holds the name on its first line. }
  begin
    L := TStringList.Create;
    try
      L.LoadFromFile(SupportDir + 'current');
      if L.Count > 0 then Result := Trim(L[0]);
    finally
      L.Free;
    end;
  end;
  { The named machine has gone: take the first there is. }
  if (Result = '') or not DirectoryExists(MachineDir(Result)) then
  begin
    L := TStringList.Create;
    try
      ListMachines(L);
      if L.Count > 0 then Result := L[0] else Result := DEFAULT_MACHINE;
    finally
      L.Free;
    end;
  end;
end;

procedure SetCurrentMachine(const Name: string);
var L: TStringList;
begin
  L := TStringList.Create;
  try
    L.Add(Name);
    L.SaveToFile(SupportDir + 'current');
  finally
    L.Free;
  end;
end;

function ModelTitle(const Model: string): string;
begin
  if Model = 'lisa1' then Result := 'Lisa 1'
  else if Model = '2/10' then Result := 'Lisa 2/10'
  else if Model = 'macxl' then Result := 'Macintosh XL'
  else Result := 'Lisa 2/5';
end;

function MakeMachine(const Name, Model: string; out Err: string): Boolean;
var dir: string; L: TStringList;
begin
  Result := False;
  Err := '';
  { The name becomes a folder's name, so it must be a safe one. }
  if (Name = '') or (Pos(PathDelim, Name) > 0) or (Name[1] = '.') then
  begin
    Err := 'a machine''s name cannot be empty, start with a dot or have ' + PathDelim + ' in it';
    Exit;
  end;
  dir := MachineDir(Name);
  { An existing machine is left as it is. }
  if FileExists(dir + 'settings') then Exit(True);
  if not ForceDirectories(dir) then
  begin
    Err := 'cannot make ' + dir;
    Exit;
  end;
  L := TStringList.Create;
  try
    { The first settings: only what differs from the defaults. }
    L.Add('# ' + ModelTitle(Model) + ', made by the Lisa app. Paths are relative to this folder.');
    L.Add('model = ' + Model);
    L.Add('hd = hd.image');
    L.Add('pram = pram.bin');
    L.Add('printer = printout.pdf');
    L.Add('disk-folder = ' + ExcludeTrailingPathDelimiter(DisksDir));
    try
      L.SaveToFile(dir + 'settings');
    except
      on E: Exception do
      begin
        Err := E.Message;
        Exit;
      end;
    end;
  finally
    L.Free;
  end;
  Result := True;
end;

procedure ListMachines(L: TStrings);
var sr: TSearchRec;
begin
  L.Clear;
  if FindFirst(MachinesDir + '*', faDirectory, sr) = 0 then
  begin
    { A machine is a folder that has a settings file in it. }
    repeat
      if ((sr.Attr and faDirectory) <> 0) and (sr.Name[1] <> '.') and
         FileExists(MachinesDir + sr.Name + PathDelim + 'settings') then
        L.Add(sr.Name);
    until FindNext(sr) <> 0;
    FindClose(sr);
  end;
  TStringList(L).Sort;
end;

function FreeMachineName(const Model: string): string;
var base: string; n: Integer;
begin
  { The slash of "Lisa 2/5" cannot be in a file name. }
  base := StringReplace(ModelTitle(Model), '/', '-', [rfReplaceAll]);
  Result := base;
  n := 2;
  { Add (2), (3) and so on until the name is free. }
  while DirectoryExists(MachineDir(Result)) do
  begin
    Result := Format('%s (%d)', [base, n]);
    Inc(n);
  end;
end;

function MachineModel(const Dir: string): string;
{ the model line of a machine's settings }
var L: TStringList; i: Integer; line: string;
begin
  Result := '2/5';
  L := TStringList.Create;
  try
    try
      L.LoadFromFile(Dir + 'settings');
    except
      Exit;
    end;
    for i := 0 to L.Count - 1 do
    begin
      line := Trim(L[i]);
      if Copy(line, 1, 5) = 'model' then
      begin
        line := Trim(Copy(line, Pos('=', line) + 1, MaxInt));
        if line <> '' then Result := line;
      end;
    end;
  finally
    L.Free;
  end;
end;

function AppArguments(out Args: TStringList; out Err: string; out Note: string): Boolean;
var name, rom, synth, dir, romSet, missing, model: string;
begin
  Result := False;
  Args := nil;
  Note := '';
  { Open the current machine, making it at the first start. }
  name := CurrentMachine;
  if not MakeMachine(name, '2/5', Err) then Exit;
  dir := MachineDir(name);
  if not SetCurrentDir(dir) then
  begin
    Err := 'cannot open the machine folder ' + dir;
    Exit;
  end;
  SetCurrentMachine(name);
  model := MachineModel(dir);
  synth := FindSynthDir;
  rom := FindRomDir;
  if rom = '' then rom := UserRomDir;
  { Which ROMs: Apple's only if they were chosen and are all there. }
  romSet := AppRomSet;
  if romSet = 'apple' then
  begin
    missing := MissingAppleRoms(rom, model);
    if missing <> '' then
    begin
      if synth = '' then
      begin
        Err := 'Apple''s ROMs for the ' + ModelTitle(model) + ' are not in ' + UserRomDir +
          ' (missing: ' + missing + '), and this copy of the app has no built-in ROM.';
        Exit;
      end;
      Note := 'Apple''s ROMs for the ' + ModelTitle(model) + ' are not in the ROM folder (missing: ' +
        missing + '), so this Lisa starts on the built-in ROM S. Put them in ' + UserRomDir +
        ' and choose Machine, Apple''s ROMs again to use them.';
      romSet := 'synthetic';
      SetAppRomSet(romSet);
    end;
  end;
  if (romSet = 'synthetic') and (synth = '') then
  begin
    Err := 'This copy of the app has no built-in ROM (Resources/roms-synth); ' +
      'build it with make synth-rom, then make app.';
    Exit;
  end;
  { The rest is passed to lisarun as if typed on its command line. }
  Args := TStringList.Create;
  Args.Add('--window');
  Args.Add('--settings'); Args.Add(dir + 'settings');
  Args.Add('--rom-dir'); Args.Add(ExcludeTrailingPathDelimiter(rom));
  if synth <> '' then
  begin
    Args.Add('--synth-rom-dir'); Args.Add(ExcludeTrailingPathDelimiter(synth));
  end;
  Args.Add('--rom-set'); Args.Add(romSet);
  Args.Add('--app-machine'); Args.Add(name);
  Result := True;
end;

procedure RecentDisks(L: TStrings);
begin
  L.Clear;
  if FileExists(SupportDir + 'recent-disks') then
    try
      L.LoadFromFile(SupportDir + 'recent-disks');
    except
      L.Clear;
    end;
end;

procedure AddRecentDisk(const Path: string);
var L: TStringList; i: Integer; full: string;
begin
  { Full paths, so that the list works from any folder. }
  full := ExpandFileName(Path);
  L := TStringList.Create;
  try
    RecentDisks(L);
    { A disk already in the list moves to the top. }
    i := L.IndexOf(full);
    if i >= 0 then L.Delete(i);
    L.Insert(0, full);
    while L.Count > RECENT_MAX do L.Delete(L.Count - 1);
    try
      L.SaveToFile(SupportDir + 'recent-disks');
    except
    end;
  finally
    L.Free;
  end;
end;

end.
