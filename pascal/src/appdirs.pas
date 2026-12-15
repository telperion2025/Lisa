{ appdirs.pas - where the app keeps its machines and ROMs, and how lisarun
  starts when it is opened as an app (Lisa.app on a Mac, roadmap M10).

  Opened from the Finder (or with --app), lisarun has no arguments to go
  by. It then uses one folder for everything (SupportDir):

    macOS    ~/Library/Application Support/Lisa
    others   $XDG_DATA_HOME/lisa, else ~/.local/share/lisa
             (Windows: %APPDATA%\Lisa)

  and in it

    ROMs/                the boot, I/O and disk ROM images (not shipped
                         with the app: Apple's ROMs are copyrighted); the
                         app's own Resources/roms is looked in too, for a
                         build made with them (make app WITH_ROMS=1)
    Machines/<name>/     one folder per machine: settings (the plain text
                         settings file of docs/settings.md), hd.image, the
                         parameter memory (pram.bin) and the printer's
                         output (printout.pdf). Paths in its settings are
                         relative to this folder, so a machine folder can
                         be moved or copied whole.
    Disks/               the floppy images: the file browser and the
                         Insert Floppy dialog start here
    current              the name of the machine to open

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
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
{ The folder the ROMs are in: UserRomDir, else the app bundle's own
  Resources/roms, else images/roms/lisa (a source checkout); '' if none has
  KEY_ROM. }
function FindRomDir: string;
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
  the window, the current machine's settings and the ROM folder. It changes
  to the machine folder, so the settings' relative paths are found. False,
  with Err, if there are no ROMs (or the folder cannot be made). }
function AppArguments(out Args: TStringList; out Err: string): Boolean;
{ The recently used disk images (most recent first), kept in SupportDir. }
procedure RecentDisks(L: TStrings);
procedure AddRecentDisk(const Path: string);

implementation

const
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
  dirs[0] := UserRomDir;
  if BundleResources <> '' then dirs[1] := BundleResources + 'roms' + PathDelim else dirs[1] := '';
  dirs[2] := ExpandFileName('images/roms/lisa') + PathDelim;
  for i := 0 to High(dirs) do
    if (dirs[i] <> '') and FileExists(dirs[i] + KEY_ROM) then Exit(dirs[i]);
  Result := '';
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
  begin
    L := TStringList.Create;
    try
      L.LoadFromFile(SupportDir + 'current');
      if L.Count > 0 then Result := Trim(L[0]);
    finally
      L.Free;
    end;
  end;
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
  if (Name = '') or (Pos(PathDelim, Name) > 0) or (Name[1] = '.') then
  begin
    Err := 'a machine''s name cannot be empty, start with a dot or have ' + PathDelim + ' in it';
    Exit;
  end;
  dir := MachineDir(Name);
  if FileExists(dir + 'settings') then Exit(True);
  if not ForceDirectories(dir) then
  begin
    Err := 'cannot make ' + dir;
    Exit;
  end;
  L := TStringList.Create;
  try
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
  base := StringReplace(ModelTitle(Model), '/', '-', [rfReplaceAll]);
  Result := base;
  n := 2;
  while DirectoryExists(MachineDir(Result)) do
  begin
    Result := Format('%s (%d)', [base, n]);
    Inc(n);
  end;
end;

function AppArguments(out Args: TStringList; out Err: string): Boolean;
var name, rom, dir: string;
begin
  Result := False;
  Args := nil;
  rom := FindRomDir;
  if rom = '' then
  begin
    Err := 'The Lisa''s ROM images are not installed.' + LineEnding + LineEnding +
      'Put them in this folder, which opens now:' + LineEnding + UserRomDir + LineEnding + LineEnding +
      'They are the files named in docs/mac-app.md, among them ' + KEY_ROM +
      ' (images/roms/lisa in the source has them). Then open Lisa again.';
    Exit;
  end;
  name := CurrentMachine;
  if not MakeMachine(name, '2/5', Err) then Exit;
  dir := MachineDir(name);
  if not SetCurrentDir(dir) then
  begin
    Err := 'cannot open the machine folder ' + dir;
    Exit;
  end;
  SetCurrentMachine(name);
  Args := TStringList.Create;
  Args.Add('--window');
  Args.Add('--settings'); Args.Add(dir + 'settings');
  Args.Add('--rom-dir'); Args.Add(ExcludeTrailingPathDelimiter(rom));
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
  full := ExpandFileName(Path);
  L := TStringList.Create;
  try
    RecentDisks(L);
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
