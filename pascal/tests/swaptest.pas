{ swaptest - M8 units: the settings file (settings.pas) and swapping
  floppies while the Lisa runs (machine.pas, floppyctl.pas, sonydisk.pas),
  driven through the controller's shared RAM as the OS drives it.

  Settings: defaults, a file read back as it was saved, comments and blank
  lines, unknown keys and bad values reported with their line and the
  rest still read, Given, the choice steps.

  Disks: a disk written by the Lisa is saved to its file when the Lisa
  ejects it (unclamp) and not before; a disk pulled out (ForceEject) is
  saved too; a write-protected disk refuses writes and formats with error
  20 (RM248.E WRPERR) and is never saved; a read-only file goes in
  write-protected; a Lisa 1 Twiggy drive's eject button sets its IST bit
  (1 upper, 5 lower) only when its interrupts are enabled, and the Sony
  drive has none; a blank 400K and 800K disk are made, saved and read back
  as DC42 images; with SaveFloppies off nothing is written to the files;
  a swap puts a second image in the emptied drive and it reads.

  Installs (hdinstall.pas, lisarun --install): office+workshop split into
  its systems, bad lists refused; the diskettes found by their TOSEC,
  bitsavers and build/disks names (not the Office System 1.0's, not the
  Workshop supplement's, not hard disk images); a missing disk named; a
  missing or all-zero hard disk is blank, one with data is not; the
  scripts made for each case (Erase and Don't Share on a blank disk,
  Don't Erase otherwise; disks 2.. then 1 inserted; Finished and Off at
  the end) load as input scripts, names with spaces kept whole.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program swaptest;

{$mode objfpc}{$H+}

uses SysUtils, Classes, BaseUnix, sonydisk, floppyctl, machine, settings, cops, hdinstall, inputscript;

var
  Section: string = '';
  Checks: Integer = 0;
  Failures: Integer = 0;
  Tmp: string;
  M: TLisaMachine;

{ Counts a check and reports it if it failed. }
procedure Check(Cond: Boolean; const What: string);
begin
  Inc(Checks);
  if not Cond then
  begin
    WriteLn('FAIL: ', Section, ': ', What);
    Inc(Failures);
  end;
end;

{ ---------------- settings ---------------- }

{ The settings file, there and back, and with mistakes in it. }
procedure SettingsTests;
var S, T: TLisaSettings; L: TStringList; i: Integer; same: Boolean;
begin
  Section := 'M8 settings: defaults';
  S := TLisaSettings.Create;
  Check(S['model'] = 'default', 'model');
  Check(S['ram'] = '1M', 'ram');
  Check(S['speed'] = 'lisa', 'speed');
  Check(S['sound'] = 'on', 'sound');
  Check(S['keyboard'] = 'us', 'keyboard');
  Check(S['hd'] = '', 'no hard disk');
  Check(not S.Given('model'), 'nothing given');

  Section := 'M8 settings: round trip';
  Check(S.Put('model', '2/10') and S.Put('ram', '2M') and S.Put('hd', '/some where/hd.img') and
        S.Put('volume', '40') and S.Put('clock', '1984-06-01T09:30') and S.Put('keyboard', 'de') and
        S.Put('printer', '') and S.Put('serial-number', '87654321'), 'values put');
  S.SaveToFile(Tmp + 'a.settings');
  T := TLisaSettings.Create;
  Check(T.LoadFromFile(Tmp + 'a.settings'), 'read back');
  Check(T.Errors.Count = 0, 'no errors: ' + T.Errors.Text);
  same := True;
  for i := 0 to SETTING_COUNT - 1 do
    if S[SETTING_DEFS[i].Key] <> T[SETTING_DEFS[i].Key] then same := False;
  Check(same, 'every value the same');
  Check(T['hd'] = '/some where/hd.img', 'a path with a space');
  Check(T.Given('model') and T.Given('printer'), 'all given once read');
  T.Free;

  Section := 'M8 settings: errors';
  L := TStringList.Create;
  L.Add('# a comment');
  L.Add('');
  L.Add('  MODEL =  lisa1  ');
  L.Add('ram = 3M');
  L.Add('colour = blue');
  L.Add('no equals sign');
  L.Add('speed=turbo');
  L.Add('clock = 2001-01-01');
  T := TLisaSettings.Create;
  T.LoadFromStrings(L);
  Check(T['model'] = 'lisa1', 'key case and spaces');
  Check(T['ram'] = '1M', 'a bad value keeps the default');
  Check(T['speed'] = 'turbo', 'no spaces round =');
  Check(T['clock'] = 'host', 'a date outside 1980-1995 is refused');
  Check(T.Errors.Count = 4, Format('four errors, not %d', [T.Errors.Count]));
  if T.Errors.Count = 4 then
  begin
    Check(Pos('line 4', T.Errors[0]) = 1, 'the line of the bad value: ' + T.Errors[0]);
    Check(Pos('unknown setting "colour"', T.Errors[1]) > 0, 'unknown key: ' + T.Errors[1]);
    Check(Pos('line 6', T.Errors[2]) = 1, 'no = : ' + T.Errors[2]);
  end;
  L.Free;
  T.Free;

  Section := 'M8 settings: choices';
  Check(S.NextChoice('ram') = '512K', 'after the last, the first');
  Check(S.NextChoice('ram', -1) = '1.5M', 'back one');
  Check(S.NextChoice('hd') = S['hd'], 'a path has no choices');
  Check(KeyboardIdFor('uk') = $AF, 'uk keyboard id');
  Check(KeyboardIdFor('us') = $BF, 'us keyboard id');
  S.ResetToDefaults;
  Check((S['model'] = 'default') and not S.Given('model'), 'reset to defaults');
  S.Free;
end;

{ ---------------- disks ---------------- }

{ The controller's shared RAM, as the 68000 sees it. }
function Peek(N: Integer): Byte;
begin
  Result := M.Bus.IO.Fdc.Read(1 + 2 * N);
end;

procedure Poke(N: Integer; V: Byte);
begin
  M.Bus.IO.Fdc.Write(1 + 2 * N, V);
end;

{ Gives a go byte and waits until it is taken. }
function Go(Cmd: Byte): Boolean;
var i: Integer;
begin
  Poke(IOB_GOBYTE, Cmd);
  for i := 1 to 1000 do
  begin
    M.Bus.IO.Fdc.Tick;
    if Peek(IOB_GOBYTE) = 0 then Exit(True);
  end;
  Result := False;
end;

{ One disk command; returns the error status. }
function Rwts(Cmd, Drive, Track, Sector: Byte): Integer;
var i: Integer;
begin
  Poke(IOB_COMMAND, Cmd);
  Poke(IOB_DRIVE, Drive);
  Poke(IOB_SIDE, 0);
  Poke(IOB_SECTOR, Sector);
  Poke(IOB_TRACK, Track);
  if not Go($81) then Exit(-1);
  for i := 1 to 100000 do
  begin
    if M.Bus.IO.Fdc.Fdir then Break;
    M.Bus.IO.Fdc.Tick;
  end;
  Result := Peek(IOB_ERRSTAT);
  Poke(IOB_COMMAND, $FF);
  Go($85);
end;

function FileBytes(const Path: string): TBytes;
var f: TFileStream;
begin
  f := TFileStream.Create(Path, fmOpenRead);
  try
    SetLength(Result, f.Size);
    if f.Size > 0 then f.ReadBuffer(Result[0], f.Size);
  finally
    f.Free;
  end;
end;

function SameFile(const A, B: string): Boolean;
var x, y: TBytes;
begin
  x := FileBytes(A); y := FileBytes(B);
  Result := (Length(x) = Length(y)) and CompareMem(@x[0], @y[0], Length(x));
end;

{ A new machine with empty drives, both able to interrupt. }
procedure NewMachine(Twiggy: Boolean);
begin
  M.Free;
  M := TLisaMachine.Create;
  M.SaveFloppies := True;
  M.Bus.IO.Fdc.Twiggy := Twiggy;
  Poke(IOB_COMMAND, $88);
  Go($86);                    { both drives' interrupts on }
end;

procedure ClearIst;
begin
  Poke(IOB_COMMAND, $FF);
  Go($85);
end;

procedure Insert(const Path: string);
begin
  M.InsertDisk(Path);
  ClearIst;                   { the OS takes the disk-inserted interrupt }
end;

{ Writes track 3, sector 2 full of one value. }
procedure WriteSector(Drive, Value: Byte; out Err: Integer);
var i: Integer;
begin
  for i := 0 to BYTES_PER_SECTOR - 1 do Poke(BUF_DATA + i, Value);
  for i := 0 to TAG_BYTES - 1 do Poke(BUF_TAG + i, Value);
  Err := Rwts(1, Drive, 3, 2);
end;

{ Images going in and out while the machine runs. }
procedure DiskTests;
var img: TSonyImage; err: Integer; a, b, c, ro: string; x: TBytes; ok: Boolean; i: Integer;
begin
  a := Tmp + 'a.dc42'; b := Tmp + 'b.dc42'; c := Tmp + 'c.dc42'; ro := Tmp + 'ro.dc42';

  Section := 'M8 disks: blank images';
  img := TSonyImage.CreateBlank(1, 'blank 400K');
  img.SaveToFile(a);
  img.Free;
  img := TSonyImage.CreateBlank(2, 'blank 800K');
  img.SaveToFile(c);
  img.Free;
  Check(Length(FileBytes(a)) = 84 + 409600 + 9600, '400K DC42 size');
  Check(Length(FileBytes(c)) = 84 + 819200 + 19200, '800K DC42 size');
  img := TSonyImage.LoadFromFile(c);
  Check(img.IsDC42 and (img.Sides = 2) and (img.Format = $22) and (img.Encoding = 1) and img.ChecksumsOk,
    '800K reads back two-sided with good checksums');
  img.Free;
  img := TSonyImage.LoadFromFile(a);
  Check(img.IsDC42 and (img.Sides = 1) and img.ChecksumsOk and not img.Dirty, '400K reads back, clean');
  img.Free;
  img := TSonyImage.CreateBlank(1, 'b');
  img.SaveToFile(b);
  img.Free;

  Section := 'M8 disks: saved when the Lisa ejects';
  NewMachine(False);
  Insert(a);
  WriteSector($80, $5A, err);
  Check(err = 0, 'write');
  Check(M.Bus.IO.Fdc.Disk.Dirty, 'the disk is changed');
  x := FileBytes(a);
  Check(x[84 + 512 * 50] = 0, 'the file is not written yet');
  err := Rwts(2, $80, 0, 0);            { unclamp: the OS ejects }
  Check(err = 0, 'unclamp');
  Check(M.Bus.IO.Fdc.Disk = nil, 'the drive is empty');
  img := TSonyImage.LoadFromFile(a);
  ok := img.ChecksumsOk;
  i := img.BlockAt(0, 3, 2);
  Check(ok and (img.Data[i * 512] = $5A) and (img.Data[i * 512 + 511] = $5A) and (img.Tags[i * 12] = $5A),
    'the written sector and tag are in the file, checksums good');
  img.Free;

  Section := 'M8 disks: swap';
  M.InsertDisk(b);
  Check(M.Bus.IO.Fdc.Ram[ST_CLAMPED] <> 0, 'the second disk is clamped');
  Check((M.Bus.IO.Fdc.Ram[ST_IST] and $10) <> 0, 'and its disk-inserted bit is set');
  ClearIst;
  err := Rwts(0, $80, 3, 2);
  Check((err = 0) and (Peek(BUF_DATA) = 0), 'it reads (blank, not the first disk''s sector)');

  Section := 'M8 disks: pulled out';
  WriteSector($80, $33, err);
  Check(M.Bus.IO.Fdc.ForceEject(-1), 'pulled out');
  Check((M.Bus.IO.Fdc.Disk = nil) and (M.Bus.IO.Fdc.Ram[ST_CLAMPED] = 0), 'the drive reads empty');
  Check(Rwts(0, $80, 3, 2) = GERR_CLAMP, 'a read now fails: no disk');
  img := TSonyImage.LoadFromFile(b);
  Check(img.Data[img.BlockAt(0, 3, 2) * 512] = $33, 'the write was saved');
  img.Free;
  Check(not M.Bus.IO.Fdc.ForceEject(-1), 'an empty drive: nothing to pull');

  Section := 'M8 disks: write protect';
  Insert(b);
  M.Bus.IO.Fdc.Disk.WriteProtected := True;
  WriteSector($80, $77, err);
  Check(err = SERR_WRPROT, Format('write: error %d, not 20', [err]));
  Poke(IOB_COMMAND, 5);
  err := Rwts(5, $80, 3, 0);
  Check(err = SERR_WRPROT, Format('format track: error %d', [err]));
  Check(not M.Bus.IO.Fdc.Disk.Dirty, 'nothing changed');
  Check(Rwts(0, $80, 3, 2) = 0, 'reads still work');
  M.Bus.IO.Fdc.Disk.Dirty := True;      { even if it were changed }
  Rwts(2, $80, 0, 0);
  img := TSonyImage.LoadFromFile(b);
  Check(img.Data[img.BlockAt(0, 3, 2) * 512] = $33, 'a protected disk is not saved');
  img.Free;

  Section := 'M8 disks: read-only file';
  img := TSonyImage.CreateBlank(1, 'ro');
  img.SaveToFile(ro);
  img.Free;
  FpChmod(ro, &444);
  Insert(ro);
  { root may write to any file: the check needs an ordinary user }
  if FpGetuid <> 0 then
  begin
    Check(M.Bus.IO.Fdc.Disk.WriteProtected, 'goes in write-protected');
    WriteSector($80, $11, err);
    Check(err = SERR_WRPROT, 'and refuses writes');
  end
  else WriteLn('swaptest: running as root: the read-only file check is skipped');
  M.Bus.IO.Fdc.ForceEject(-1);
  FpChmod(ro, &644);

  Section := 'M8 disks: raw images';
  img := TSonyImage.LoadFromFile(a);
  with TFileStream.Create(Tmp + 'r.dsk', fmCreate) do
  try
    WriteBuffer(img.Data[0], Length(img.Data));
  finally
    Free;
  end;
  img.Free;
  NewMachine(False);
  Insert(Tmp + 'r.dsk');
  err := Rwts(0, $80, 3, 2);
  Check((err = 0) and (Peek(BUF_DATA) = $5A), 'a raw 400K .dsk (no header, no tags) inserts and reads');
  M.Bus.IO.Fdc.ForceEject(-1);
  img := TSonyImage.LoadFromFile(Tmp + 'r.dsk');
  Check((Length(img.Data) = 409600) and not img.IsDC42, 'and stays a raw image');
  img.Free;

  Section := 'M8 disks: SaveFloppies off';
  NewMachine(False);
  M.SaveFloppies := False;
  Insert(b);
  WriteSector($80, $99, err);
  Rwts(2, $80, 0, 0);
  img := TSonyImage.LoadFromFile(b);
  Check(img.Data[img.BlockAt(0, 3, 2) * 512] = $33, 'the file is left as it was');
  img.Free;
  Insert(b);
  err := Rwts(0, $80, 3, 2);
  Check(Peek(BUF_DATA) = $99, 'the write stays in memory, as before M8');

  Section := 'M8 disks: eject buttons';
  NewMachine(False);
  Insert(a);
  Check(not M.Bus.IO.Fdc.PressButton(-1), 'the Sony drive has no button');
  NewMachine(True);
  img := TSonyImage.CreateTwiggy;
  img.Path := '';
  M.Bus.IO.Fdc.InsertDisk(img, 0);
  M.Bus.IO.Fdc.InsertDisk(img, 1);
  Poke(IOB_COMMAND, $FF); Go($85);
  Check(M.Bus.IO.Fdc.PressButton(0) and ((M.Bus.IO.Fdc.Ram[ST_IST] and $02) <> 0), 'upper button: IST bit 1');
  Check(M.Bus.IO.Fdc.Fdir, 'interrupts the 68000');
  Poke(IOB_COMMAND, $FF); Go($85);
  Check(M.Bus.IO.Fdc.PressButton(1) and ((M.Bus.IO.Fdc.Ram[ST_IST] and $20) <> 0), 'lower button: IST bit 5');
  Poke(IOB_COMMAND, $FF); Go($85);
  Poke(IOB_COMMAND, $80); Go($87);      { the lower drive's interrupts off }
  M.Bus.IO.Fdc.PressButton(1);
  Check((M.Bus.IO.Fdc.Ram[ST_IST] and $20) = 0, 'not while its interrupts are off');
  M.Bus.IO.Fdc.ForceEject(1);
  Check(not M.Bus.IO.Fdc.PressButton(1), 'no disk: no button press');
  M.Bus.IO.Fdc.ForceEject(0);
  img.Free;

  Section := 'M8 disks: keyboard';
  M.Bus.IO.Cops.ChangeKeyboard(KEYBOARD_UK);
  ok := False;
  for i := 0 to High(M.Bus.IO.Cops.Fifo) - 1 do
    if (M.Bus.IO.Cops.Fifo[i] = $80) and (M.Bus.IO.Cops.Fifo[i + 1] = KEYBOARD_UK) then ok := True;
  Check(ok, 'a new keyboard sends its reset code and id');
end;

{ Makes a small file with every byte the same. }
procedure Touch(const Path: string; Fill: Byte = 0);
var f: TFileStream; b: array[0..1023] of Byte;
begin
  FillChar(b, SizeOf(b), Fill);
  ForceDirectories(ExtractFileDir(Path));
  f := TFileStream.Create(Path, fmCreate);
  f.Write(b, SizeOf(b));
  f.Free;
end;

{ Are the diskettes named Pattern, with 1, 2, ... in turn? }
function AllNamed(const Disks: TDiskList; const Pattern: string): Boolean;
var i: Integer;
begin
  Result := Length(Disks) > 0;
  for i := 0 to High(Disks) do
    if ExtractFileName(Disks[i]) <> Format(Pattern, [i + 1]) then Exit(False);
end;

{ Finding the diskettes and making the installer's script. }
procedure InstallTests;
var first, rest, err, miss, d, d2: string; disks: TDiskList; L: TStringList; i, n: Integer;
    sc: TInputScript; dontErase, erase, share: Boolean;
begin
  Section := 'M8 installs: --install';
  Check(SplitInstall('office+workshop', first, rest, err) and (first = 'office') and (rest = 'workshop'),
    'office+workshop: office, then workshop');
  Check(SplitInstall('Workshop', first, rest, err) and (first = 'workshop') and (rest = ''), 'workshop alone');
  Check(not SplitInstall('office+xenix', first, rest, err) and (err <> ''), 'xenix refused');
  Check(not SplitInstall('office+office', first, rest, err), 'one system twice refused');
  Check(not SplitInstall('', first, rest, err), 'nothing refused');

  Section := 'M8 installs: diskettes';
  d := Tmp + 'install' + PathDelim;
  for i := 1 to 5 do Touch(d + 'tosec' + PathDelim + Format('LisaOffice (1984)(Apple)(Disk %d of 5).image', [i]));
  Touch(d + 'tosec' + PathDelim + 'LisaOffice 1.0 (1983)(Apple)(Disk 1 of 5).image');
  for i := 1 to 2 do Touch(d + Format('688-%.4d_Pascal_Workshop_3.0_%d.dc42', [35 + i, i]));
  for i := 3 to 6 do Touch(d + 'unpacked' + PathDelim + Format('workshop-%d.image', [i]));
  Touch(d + 'Mac_Supplement_Workshop_1.dc42');
  Touch(d + 'workshop-1.img');
  Check(FindInstallDisks('office', d, disks, miss) and (Length(disks) = 5), 'the five TOSEC Office System disks');
  Check((Length(disks) = 5) and (Pos('Disk 1 of 5', disks[0]) > 0) and (Pos('1.0', disks[0]) = 0),
    'disk 1 is the 3.0''s, not the 1.0''s');
  Check(FindInstallDisks('workshop', d, disks, miss) and (Length(disks) = 6), 'Workshop disks 1-6 (bitsavers and unpacked)');
  Check((Length(disks) = 6) and (Pos('3.0_1.dc42', disks[0]) > 0) and (Pos('workshop-6', disks[5]) > 0),
    'disk 1 from bitsavers, disk 6 unpacked');
  DeleteFile(d + 'unpacked' + PathDelim + 'workshop-4.image');
  Check(not FindInstallDisks('workshop', d, disks, miss) and (Pos('disk 4 not found', miss) > 0),
    'a missing disk is named: ' + miss);
  Check(not FindInstallDisks('office', d + 'nowhere', disks, miss), 'no folder: nothing found');

  Section := 'M8 installs: diskettes from unpack-tosec.py';
  d2 := Tmp + 'unpacked' + PathDelim;
  for i := 1 to 5 do Touch(d2 + Format('LisaOffice-Disk%dof5.image', [i]));
  for i := 1 to 5 do Touch(d2 + Format('LisaOfficeSystem-Disk%dof5.image', [i]));
  for i := 1 to 9 do Touch(d2 + Format('LisaWorkShop-Disk%dof9.image', [i]));
  Check(FindInstallDisks('office', d2, disks, miss) and AllNamed(disks, 'LisaOffice-Disk%dof5.image'),
    'the Office System 3.0''s five, in order');
  Check(FindInstallDisks('workshop', d2, disks, miss) and AllNamed(disks, 'LisaWorkShop-Disk%dof9.image'),
    'Workshop disks 1-6, in order');
  DeleteFile(d2 + 'LisaOffice-Disk2of5.image');
  Check(FindInstallDisks('office', d2, disks, miss) and AllNamed(disks, 'LisaOfficeSystem-Disk%dof5.image'),
    'the 3.0 without disk 2: all five of the 3.1');
  DeleteFile(d2 + 'LisaOfficeSystem-Disk4of5.image');
  Check(not FindInstallDisks('office', d2, disks, miss) and (Pos('disk 2 not found', miss) > 0),
    'neither release complete: not mixed, ' + miss);

  Section := 'M8 installs: the two TOSEC Office Systems';
  d2 := Tmp + 'both' + PathDelim;
  for i := 1 to 5 do Touch(d2 + Format('Lisa Office System (1984)(Apple)(Disk %d of 5).image', [i]));
  Check(FindInstallDisks('office', d2, disks, miss)
    and AllNamed(disks, 'Lisa Office System (1984)(Apple)(Disk %d of 5).image'), 'the 3.1 alone');
  for i := 1 to 5 do Touch(d2 + Format('LisaOffice (1984)(Apple)(Disk %d of 5).image', [i]));
  Check(FindInstallDisks('office', d2, disks, miss)
    and AllNamed(disks, 'LisaOffice (1984)(Apple)(Disk %d of 5).image'), 'both: all five are the 3.0''s');

  Section := 'M8 installs: hard disk';
  Check(HardDiskBlank(d + 'none.img'), 'a missing image is blank');
  Touch(d + 'zero.img');
  Check(HardDiskBlank(d + 'zero.img'), 'an all-zero image is blank');
  Touch(d + 'used.img', $55);
  Check(not HardDiskBlank(d + 'used.img'), 'an image with data is not');

  Section := 'M8 installs: scripts';
  FindInstallDisks('office', d, disks, miss);
  for n := 0 to 1 do
  begin
    L := TStringList.Create;
    InstallScript('office', disks, n = 0, L);
    erase := False; dontErase := False; share := False;
    for i := 0 to L.Count - 1 do
    begin
      if Pos('mouseto 600 173', L[i]) > 0 then erase := True;
      if Pos('mouseto 590 70', L[i]) > 0 then dontErase := True;
      if Pos('mouseto 600 70', L[i]) > 0 then share := True;
    end;
    if n = 0 then Check(erase and not dontErase, 'blank: erase')
    else Check(dontErase and not erase, 'not blank: Don''t Erase');
    Check(share, 'Don''t Share or Finished clicked');
    d2 := '';
    for i := 0 to L.Count - 1 do
      if Pos(' insert ', L[i]) > 0 then d2 := d2 + Copy(L[i], Pos('Disk ', L[i]) + 5, 1);
    Check(d2 = '23451', 'disks 2-5 then 1 inserted, got ' + d2);
    sc := TInputScript.Create;
    sc.LoadFromStrings(L);
    d2 := '';
    for i := 0 to High(sc.Events) do
      if sc.Events[i].Kind = 'insert' then d2 := sc.Events[i].Arg;
    Check(d2 = disks[0], 'the script loads; a file name with spaces is kept whole');
    Check(L[L.Count - 1] = '+500000 click', 'it ends with a click (Off)');
    sc.Free;
    L.Free;
  end;
end;

begin
  Tmp := IncludeTrailingPathDelimiter(GetTempDir) + 'swaptest-' + IntToStr(GetProcessID) + PathDelim;
  ForceDirectories(Tmp);
  SettingsTests;
  DiskTests;
  InstallTests;
  M.Free;
  WriteLn(Format('swaptest: %d checks, %d failures', [Checks, Failures]));
  if Failures > 0 then Halt(1);
end.
