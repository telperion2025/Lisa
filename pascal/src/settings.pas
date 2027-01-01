{ settings.pas - a machine's settings file: what lisarun builds and how
  the window shows it, kept in plain text so it can be read and edited by
  hand. docs/settings.md describes the format and every key.

  The file is one setting a line, "key = value"; blank lines and lines
  starting with # are ignored, and so is space around the key and the
  value. Keys are lower case. A value may be empty (no hard disk, no
  printer). Unknown keys and bad values are reported (Errors) and the
  setting keeps its default; the rest of the file still loads.

  Each key has a definition (SETTING_DEFS): its default, its choices (a
  value outside them is an error), whether a change needs the Lisa to
  start up again, and the title the window shows. The window's settings
  page is built from the same table.

  lisarun reads the file first and then the command line, so a flag
  overrides the file (lisarun.pas). The window saves the settings it is
  running with, flags included, back to the file.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit settings;

{$mode objfpc}{$H+}

interface

uses SysUtils, Classes;

type
  { One of a list of choices, a file name, or free text. }
  TSettingKind = (skChoice, skPath, skText);

  TSettingDef = record
    Key: string;
    Title: string;
    Default: string;
    { skChoice: the values allowed, separated by '|' }
    Choices: string;
    Kind: TSettingKind;
    { A change takes effect only when the Lisa starts up again. }
    Restart: Boolean;
  end;

const
  SETTING_COUNT = 26;
  { The order here is the order in the file and on the settings page. }
  SETTING_DEFS: array[0..SETTING_COUNT - 1] of TSettingDef = (
    (Key: 'model'; Title: 'Model'; Default: 'default';
     Choices: 'default|lisa1|2/5|2/10|macxl'; Kind: skChoice; Restart: True),
    (Key: 'ram'; Title: 'Memory'; Default: '1M';
     Choices: '512K|1M|1.5M|2M'; Kind: skChoice; Restart: True),
    (Key: 'boot-rom'; Title: 'Boot ROM'; Default: 'model';
     Choices: 'model|B|C|D|F|H|3A|S|SXL'; Kind: skChoice; Restart: True),
    (Key: 'io-rom'; Title: 'I/O ROM'; Default: 'model';
     Choices: 'model|D|E|F'; Kind: skChoice; Restart: True),
    (Key: 'floppy'; Title: 'Floppy drive'; Default: '400K';
     Choices: '400K|800K'; Kind: skChoice; Restart: True),
    (Key: 'disk'; Title: 'Floppy disk'; Default: '';
     Choices: ''; Kind: skPath; Restart: True),
    (Key: 'disk2'; Title: 'Lower Twiggy disk'; Default: '';
     Choices: ''; Kind: skPath; Restart: True),
    (Key: 'hd'; Title: 'Hard disk'; Default: '';
     Choices: ''; Kind: skPath; Restart: True),
    (Key: 'card-hd'; Title: 'Card hard disk'; Default: '';
     Choices: ''; Kind: skPath; Restart: True),
    (Key: 'card-slot'; Title: 'Card slot'; Default: '1';
     Choices: '1|2|3'; Kind: skChoice; Restart: True),
    (Key: 'card-port'; Title: 'Card port'; Default: 'upper';
     Choices: 'upper|lower'; Kind: skChoice; Restart: True),
    (Key: 'pram'; Title: 'Parameter memory'; Default: '';
     Choices: ''; Kind: skPath; Restart: True),
    (Key: 'speed'; Title: 'Speed'; Default: 'lisa';
     Choices: 'lisa|2x|4x|turbo|cycles'; Kind: skChoice; Restart: False),
    (Key: 'scale'; Title: 'Window scale'; Default: '1';
     Choices: '1|2|3|4'; Kind: skChoice; Restart: False),
    (Key: 'pixels'; Title: 'Dot shape'; Default: 'lisa';
     Choices: 'lisa|square'; Kind: skChoice; Restart: False),
    (Key: 'sound'; Title: 'Sound'; Default: 'on';
     Choices: 'on|off'; Kind: skChoice; Restart: False),
    (Key: 'volume'; Title: 'Volume'; Default: '100';
     Choices: '0|10|20|30|40|50|60|70|80|90|100'; Kind: skChoice; Restart: False),
    (Key: 'printer'; Title: 'Printer file'; Default: '';
     Choices: ''; Kind: skPath; Restart: True),
    (Key: 'port-a'; Title: 'Serial port A'; Default: '';
     Choices: ''; Kind: skText; Restart: True),
    (Key: 'port-b'; Title: 'Serial port B'; Default: '';
     Choices: ''; Kind: skText; Restart: True),
    (Key: 'serial-speed'; Title: 'Serial speed'; Default: 'lisa';
     Choices: 'lisa|turbo'; Kind: skChoice; Restart: False),
    (Key: 'clock'; Title: 'Clock'; Default: 'host';
     Choices: ''; Kind: skText; Restart: True),
    (Key: 'keyboard'; Title: 'Keyboard'; Default: 'us';
     Choices: 'us|uk|de|fr'; Kind: skChoice; Restart: False),
    (Key: 'serial-number'; Title: 'Serial number'; Default: '1234567';
     Choices: ''; Kind: skText; Restart: True),
    (Key: 'save-floppies'; Title: 'Save floppy changes'; Default: 'on';
     Choices: 'on|off'; Kind: skChoice; Restart: False),
    (Key: 'disk-folder'; Title: 'Disk folder'; Default: '';
     Choices: ''; Kind: skPath; Restart: False));

type
  TLisaSettings = class
  private
    { The value of each setting, and whether it was given explicitly. }
    FValues: array[0..SETTING_COUNT - 1] of string;
    FGiven: array[0..SETTING_COUNT - 1] of Boolean;
    function GetValue(const Key: string): string;
    procedure SetValue(const Key, Value: string);
  public
    { Problems found by the last Load or Put, one a line. }
    Errors: TStringList;
    constructor Create;
    destructor Destroy; override;
    procedure ResetToDefaults;
    { Index into SETTING_DEFS, or -1. }
    class function IndexOf(const Key: string): Integer;
    { Sets a value after checking it; False, with the reason added to
      Errors, if the key is unknown or the value is not allowed. }
    function Put(const Key, Value: string): Boolean;
    { Reads a settings file; False if it could not be read. Errors lists
      the lines that were not taken. }
    function LoadFromFile(const Path: string): Boolean;
    procedure LoadFromStrings(L: TStrings);
    procedure SaveToFile(const Path: string);
    procedure SaveToStrings(L: TStrings);
    { The next (or, Step -1, previous) choice of a choice setting. }
    function NextChoice(const Key: string; Step: Integer = 1): string;
    function IsDefault(const Key: string): Boolean;
    { The key was set by Put (from a file or a flag) since the defaults. }
    function Given(const Key: string): Boolean;
    property Values[const Key: string]: string read GetValue write SetValue; default;
  end;

{ Checks a value for a key: '' if it is allowed, else the reason. }
function CheckSetting(Index: Integer; const Value: string): string;

{ The keyboard id (cops.pas) for a keyboard setting. }
function KeyboardIdFor(const Value: string): Byte;
{ The speed setting's multiple of a real Lisa: 2 for 2x, 4 for 4x, else 1. }
function SpeedFactor(const Value: string): Integer;

{ The file of a boot ROM chip (Hi: the even bytes, 341-0175; else the odd
  bytes, 341-0176) for revision Rev on Model. Apple's are in RomDir; the
  replacement ROM S (docs/synthetic-roms.md) is built into SynthRomDir,
  with its own build for the Macintosh XL: S takes it on Model macxl,
  SXL on any model (as 3A is the Screen Kit's ROM on any Lisa 2). }
function BootRomFile(const RomDir, Rev, Model: string; Hi: Boolean): string;

var
  { where roms/synth's build leaves synth_boot_hi.bin and the others }
  SynthRomDir: string = 'build/synth';

implementation

uses cops;

function KeyboardIdFor(const Value: string): Byte;
begin
  if Value = 'uk' then Result := KEYBOARD_UK
  else if Value = 'de' then Result := KEYBOARD_GERMAN
  else if Value = 'fr' then Result := KEYBOARD_FRENCH
  else Result := KEYBOARD_US;
end;

function SpeedFactor(const Value: string): Integer;
begin
  if Value = '2x' then Result := 2
  else if Value = '4x' then Result := 4
  else Result := 1;
end;

function BootRomFile(const RomDir, Rev, Model: string; Hi: Boolean): string;
var half, name: string;
begin
  { The high ROM chip holds the even bytes, the low one the odd bytes. }
  if Hi then half := 'hi' else half := 'lo';
  if (Rev = 'S') or (Rev = 'SXL') then
  begin
    if (Rev = 'SXL') or (Model = 'macxl') then name := 'synth_xl_boot_' + half + '.bin'
    else name := 'synth_boot_' + half + '.bin';
    Exit(IncludeTrailingPathDelimiter(SynthRomDir) + name);
  end;
  { Apple's ROMs: 3A is the Macintosh XL's, B and C are the Lisa 1's. }
  if Rev = '3A' then name := 'macxl_boot_' + half + '_A.bin'
  else if (Rev <> '') and (Rev[1] in ['B', 'C']) then name := 'lisa1_boot_' + half + '_' + Rev + '.bin'
  else name := 'lisa2_boot_' + half + '_' + Rev + '.bin';
  Result := IncludeTrailingPathDelimiter(RomDir) + name;
end;

{ True for YYYY-MM-DD, alone or followed by THH:MM. }
function ClockOk(const S: string): Boolean;
var d: TDateTime;
begin
  Result := ((Length(S) = 10) or ((Length(S) = 16) and (S[11] = 'T') and (S[14] = ':'))) and
    (S[5] = '-') and (S[8] = '-') and
    (StrToIntDef(Copy(S, 1, 4), 0) >= 1980) and (StrToIntDef(Copy(S, 1, 4), 0) <= 1995) and
    (StrToIntDef(Copy(S, 6, 2), 0) in [1..12]) and (StrToIntDef(Copy(S, 9, 2), 0) in [1..31]) and
    ((Length(S) = 10) or ((StrToIntDef(Copy(S, 12, 2), -1) in [0..23]) and
                          (StrToIntDef(Copy(S, 15, 2), -1) in [0..59])));
  { a day the month has: 1985-02-29 or 04-31 used to pass and then stop
    lisarun with an exception when it set the clock }
  Result := Result and TryEncodeDate(StrToInt(Copy(S, 1, 4)), StrToInt(Copy(S, 6, 2)),
    StrToInt(Copy(S, 9, 2)), d);
end;

{ Each kind of setting has its own check. }
function CheckSetting(Index: Integer; const Value: string): string;
var d: TSettingDef; n: Int64;
begin
  Result := '';
  d := SETTING_DEFS[Index];
  case d.Kind of
    skChoice:
      { The bars around both keep a part of a choice from matching. }
      if Pos('|' + Value + '|', '|' + d.Choices + '|') = 0 then
        Result := Format('%s must be one of %s, not "%s"',
          [d.Key, StringReplace(d.Choices, '|', ', ', [rfReplaceAll]), Value]);
    skText:
      if d.Key = 'clock' then
      begin
        if (Value <> 'host') and (Value <> 'fixed') and not ClockOk(Value) then
          Result := 'clock must be host, fixed or YYYY-MM-DD[THH:MM] in 1980-1995, not "' + Value + '"';
      end
      else if d.Key = 'serial-number' then
      begin
        if not TryStrToInt64(Value, n) or (n < 0) or (n > 99999999) then
          Result := 'serial-number must be 0-99999999, not "' + Value + '"';
      end
      else if (d.Key = 'port-a') or (d.Key = 'port-b') then
      begin
        if (Value <> '') and (Value <> 'off') and (Value <> 'modem') and (Value <> 'loop') and
           (Value <> 'pty') and (Copy(Value, 1, 4) <> 'pty:') and
           not ((Copy(Value, 1, 5) = 'file:') and (Length(Value) > 5)) and
           (Copy(Value, 1, 4) <> 'tcp:') and (Copy(Value, 1, 5) <> 'exec:') then
          Result := d.Key + ' must be empty, off, modem, tcp:HOST:PORT, exec:COMMAND, pty[:LINK], file:PATH or loop, not "' + Value + '"';
      end;
    skPath: ;
  end;
end;

constructor TLisaSettings.Create;
begin
  inherited Create;
  Errors := TStringList.Create;
  ResetToDefaults;
end;

destructor TLisaSettings.Destroy;
begin
  Errors.Free;
  inherited Destroy;
end;

procedure TLisaSettings.ResetToDefaults;
var i: Integer;
begin
  for i := 0 to SETTING_COUNT - 1 do
  begin
    FValues[i] := SETTING_DEFS[i].Default;
    FGiven[i] := False;
  end;
end;

class function TLisaSettings.IndexOf(const Key: string): Integer;
var i: Integer;
begin
  for i := 0 to SETTING_COUNT - 1 do
    if SETTING_DEFS[i].Key = Key then Exit(i);
  Result := -1;
end;

function TLisaSettings.GetValue(const Key: string): string;
var i: Integer;
begin
  i := IndexOf(Key);
  if i < 0 then raise Exception.Create('no setting ' + Key);
  Result := FValues[i];
end;

procedure TLisaSettings.SetValue(const Key, Value: string);
begin
  if not Put(Key, Value) then
    raise Exception.Create(Errors[Errors.Count - 1]);
end;

{ Every value comes in through here, from the file, a flag or the window. }
function TLisaSettings.Put(const Key, Value: string): Boolean;
var i: Integer; why: string;
begin
  i := IndexOf(Key);
  if i < 0 then
  begin
    Errors.Add('unknown setting "' + Key + '"');
    Exit(False);
  end;
  why := CheckSetting(i, Value);
  if why <> '' then
  begin
    Errors.Add(why);
    Exit(False);
  end;
  FValues[i] := Value;
  FGiven[i] := True;
  Result := True;
end;

function TLisaSettings.Given(const Key: string): Boolean;
begin
  Result := FGiven[IndexOf(Key)];
end;

function TLisaSettings.IsDefault(const Key: string): Boolean;
begin
  Result := GetValue(Key) = SETTING_DEFS[IndexOf(Key)].Default;
end;

function TLisaSettings.NextChoice(const Key: string; Step: Integer): string;
var L: TStringList; i, k: Integer;
begin
  i := IndexOf(Key);
  Result := FValues[i];
  { Only choice settings have a next one. }
  if SETTING_DEFS[i].Kind <> skChoice then Exit;
  L := TStringList.Create;
  try
    L.Delimiter := '|';
    L.StrictDelimiter := True;
    L.DelimitedText := SETTING_DEFS[i].Choices;
    k := L.IndexOf(FValues[i]);
    { Go round at either end. }
    k := (k + Step + L.Count) mod L.Count;
    Result := L[k];
  finally
    L.Free;
  end;
end;

procedure TLisaSettings.LoadFromStrings(L: TStrings);
var n, p: Integer; line, key, value: string;
begin
  Errors.Clear;
  for n := 0 to L.Count - 1 do
  begin
    line := Trim(L[n]);
    if (line = '') or (line[1] = '#') then Continue;
    { Split at the first equals sign; the value may hold others. }
    p := Pos('=', line);
    if p = 0 then
    begin
      Errors.Add(Format('line %d: expected "key = value"', [n + 1]));
      Continue;
    end;
    key := LowerCase(Trim(Copy(line, 1, p - 1)));
    value := Trim(Copy(line, p + 1, MaxInt));
    if not Put(key, value) then
      { Put the line number before the reason. }
      Errors[Errors.Count - 1] := Format('line %d: %s', [n + 1, Errors[Errors.Count - 1]]);
  end;
end;

function TLisaSettings.LoadFromFile(const Path: string): Boolean;
var L: TStringList;
begin
  Errors.Clear;
  L := TStringList.Create;
  try
    try
      L.LoadFromFile(Path);
    except
      on E: Exception do
      begin
        Errors.Add(Path + ': ' + E.Message);
        Exit(False);
      end;
    end;
    LoadFromStrings(L);
    Result := True;
  finally
    L.Free;
  end;
end;

procedure TLisaSettings.SaveToStrings(L: TStrings);
var i: Integer; d: TSettingDef; note: string;
begin
  L.Add('# lisarun settings: one machine. See docs/settings.md.');
  L.Add('# lisarun --settings FILE reads this; command-line flags override it.');
  L.Add('');
  for i := 0 to SETTING_COUNT - 1 do
  begin
    { Write a comment with the allowed values above each setting. }
    d := SETTING_DEFS[i];
    case d.Kind of
      skChoice: note := StringReplace(d.Choices, '|', ', ', [rfReplaceAll]);
      skPath: note := 'a file; empty for none';
      skText: if d.Key = 'clock' then note := 'host, fixed or YYYY-MM-DD[THH:MM]'
              else if Copy(d.Key, 1, 5) = 'port-' then
                note := 'empty, modem, tcp:HOST:PORT, exec:COMMAND or loop'
              else note := '0-99999999';
    end;
    L.Add(Format('# %s: %s', [d.Title, note]));
    L.Add(d.Key + ' = ' + FValues[i]);
  end;
end;

procedure TLisaSettings.SaveToFile(const Path: string);
var L: TStringList;
begin
  L := TStringList.Create;
  try
    SaveToStrings(L);
    L.SaveToFile(Path);
  finally
    L.Free;
  end;
end;

end.
