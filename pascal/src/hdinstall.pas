{ hdinstall.pas - build a hard disk with the Lisa Office System, the Lisa
  Workshop, or both, by running Apple's own installers (lisarun --install).

  On a real Lisa the Office System and the Workshop could share one hard
  disk. Both run on the same Lisa OS; each is a shell (SHELL.Office System,
  SHELL.Workshop), and at start-up the Environments window (SYSTEM.SHELL,
  the selector shell [C, OS SOURCE APEW-SHELL: "shells are recognized
  because they are on the boot disk and start with shell."]) lists every
  shell on the start-up disk, with Set Default and No Default. The default
  is kept in SYSTEM.SHELL's file label; with one shell, or a default set,
  it starts that shell at once (a key held down at start-up brings up the
  window instead). The way to get both was to install one, then run the
  other's installer on the same disk and answer Don't Erase.

  lisarun does the same: --install office+workshop runs the Office System
  installer from its disk 1, clicking as a person would (Install, OK for
  the disk on the internal connector, Erase or Don't Erase, Don't Share on
  a blank disk, then each diskette as the installer ejects the last one,
  then OK, Finished and Off), then starts itself again
  with --install workshop on the same hard disk. A blank or missing image
  is erased and initialized; one that already has a system on it is
  installed onto with Don't Erase, which keeps what is there.

  The diskette images are looked for in a folder (and the folders in it):
  the TOSEC names ("LisaOffice (1984)(Apple)(Disk 3 of 5).image", "Lisa
  WorkShop (1984)(Apple)(Disk 3 of 9).image"), the same as
  scripts/unpack-tosec.py shortens them ("LisaOffice-Disk3of5.image",
  "LisaWorkShop-Disk3of9.image"), the bitsavers names
  ("688-0038_Pascal_Workshop_3.0_3.dc42") or office-3.image and
  workshop-3.image, as the install scripts unpack them into build/disks.

  The TOSEC set has two Office Systems: "LisaOffice" is release 3.0 and
  "Lisa Office System" is release 3.1. Their diskettes are never mixed: the
  3.1 is used only when the 3.0 is not all there and the 3.1 is.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit hdinstall;

{$mode objfpc}{$H+}

interface

uses SysUtils, Classes;

type
  TDiskList = array of string;

{ The systems lisarun can install: office and workshop. }
function InstallSystemName(const Sys: string): string;
function DiskCountFor(const Sys: string): Integer;

{ Splits --install's value (office, workshop, office+workshop or
  workshop+office) into the first system and the rest; False with Err
  set when it names something else or one twice. }
function SplitInstall(const S: string; out First, Rest, Err: string): Boolean;

{ The diskettes of Sys in Dir (searched two folders deep), disk 1 first.
  False, with the missing disks named in Missing, if any is not there. }
function FindInstallDisks(const Sys, Dir: string; out Disks: TDiskList; out Missing: string): Boolean;

{ True when the hard disk image is missing, empty or all zeros: the
  installer erases and initializes it. Otherwise it is installed onto with
  Don't Erase. }
function HardDiskBlank(const Path: string): Boolean;

{ The input script (inputscript.pas) that drives Sys's installer from its
  disk 1 (already in the drive) to the end: Finished, then Off, so the
  run ends with the OS turning the power off and the disk left clean. }
procedure InstallScript(const Sys: string; const Disks: TDiskList; Blank: Boolean; Lines: TStrings);

{ The number of steps an install is given. }
const
  INSTALL_STEPS = 2500000000;

implementation

function InstallSystemName(const Sys: string): string;
begin
  if Sys = 'office' then Result := 'the Office System'
  else if Sys = 'workshop' then Result := 'the Workshop'
  else Result := Sys;
end;

function DiskCountFor(const Sys: string): Integer;
begin
  { The Office System 3.0 has five diskettes; the Workshop 3.0 has nine,
    of which its installer asks for 1-6 (the minimal Workshop) }
  if Sys = 'office' then Result := 5
  else if Sys = 'workshop' then Result := 6
  else Result := 0;
end;

function SplitInstall(const S: string; out First, Rest, Err: string): Boolean;
var parts: TStringList; i: Integer; p: string;
begin
  Result := False;
  First := ''; Rest := ''; Err := '';
  parts := TStringList.Create;
  try
    { Split at the plus signs. }
    parts.Delimiter := '+';
    parts.StrictDelimiter := True;
    parts.DelimitedText := LowerCase(Trim(S));
    if parts.Count = 0 then begin Err := 'nothing to install'; Exit; end;
    for i := 0 to parts.Count - 1 do
    begin
      { Each part must be a known system, and named only once. }
      p := Trim(parts[i]);
      if (p <> 'office') and (p <> 'workshop') then
      begin
        Err := 'expected office, workshop or office+workshop (or carthage alone), got ''' + S + '''';
        Exit;
      end;
      if parts.IndexOf(p) <> i then
      begin
        Err := p + ' is named twice';
        Exit;
      end;
      { The first is installed now, the others by later runs. }
      if i = 0 then First := p
      else if Rest = '' then Rest := p
      else Rest := Rest + '+' + p;
    end;
    Result := True;
  finally
    parts.Free;
  end;
end;

{ Which diskette of Sys the file name is, 0 if none. Office31 asks for the
  TOSEC set's Office System 3.1 instead of the 3.0. }
function DiskNumber(const Sys, FileName: string; Office31: Boolean): Integer;
var n, ext, t: string; d, k: Integer;
begin
  Result := 0;
  n := LowerCase(FileName);
  ext := ExtractFileExt(n);
  { .img is lisarun's hard disk images, not diskettes }
  if (ext <> '.image') and (ext <> '.dc42') and (ext <> '.dsk') then Exit;
  { the TOSEC names with or without their spaces }
  t := StringReplace(n, ' ', '', [rfReplaceAll]);
  if Sys = 'office' then
  begin
    if (Pos('lisaofficesystem', t) > 0) <> Office31 then Exit;
    if (Pos('office', n) = 0) or (Pos('workshop', n) > 0) then Exit;
    { not the Lisa 1's Office System 1.0 or the 2.0 }
    if (Pos('1.0', n) > 0) or (Pos('2.0', n) > 0) or (Pos('twiggy', n) > 0) then Exit;
    { The different ways the disks are named. }
    for d := 1 to 5 do
      if (Pos(Format('disk%dof5', [d]), t) > 0) or
         (n = Format('office-%d', [d]) + ext) or (n = Format('office_%d', [d]) + ext) then
        Exit(d);
  end
  else if Sys = 'workshop' then
  begin
    if Pos('workshop', n) = 0 then Exit;
    if (Pos('supplement', n) > 0) or (Pos('upd', n) > 0) then Exit;
    for d := 1 to 9 do
    begin
      if (Pos(Format('disk%dof9', [d]), t) > 0) or
         (n = Format('workshop-%d', [d]) + ext) or (n = Format('workshop_%d', [d]) + ext) then
        Exit(d);
      { bitsavers: 688-0036_Pascal_Workshop_3.0_1.dc42 }
      k := Pos(Format('3.0_%d', [d]) + ext, n);
      if (k > 0) and (k + Length(Format('3.0_%d', [d]) + ext) - 1 = Length(n)) then Exit(d);
    end;
  end;
end;

{ Looks at every file in a folder, and in its folders down to Depth. The first
  file found for a disk is kept. }
procedure Search(const Sys, Dir: string; Depth: Integer; Office31: Boolean; var Disks: TDiskList);
var sr: TSearchRec; d: Integer; path: string;
begin
  if FindFirst(IncludeTrailingPathDelimiter(Dir) + '*', faAnyFile or faDirectory, sr) = 0 then
  try
    repeat
      if (sr.Name = '.') or (sr.Name = '..') then Continue;
      path := IncludeTrailingPathDelimiter(Dir) + sr.Name;
      if (sr.Attr and faDirectory) <> 0 then
      begin
        if Depth > 0 then Search(Sys, path, Depth - 1, Office31, Disks);
      end
      else
      begin
        d := DiskNumber(Sys, sr.Name, Office31);
        if (d >= 1) and (d <= Length(Disks)) and (Disks[d - 1] = '') then Disks[d - 1] := path;
      end;
    until FindNext(sr) <> 0;
  finally
    FindClose(sr);
  end;
end;

{ True when no disk is missing. }
function AllThere(const Disks: TDiskList): Boolean;
var i: Integer;
begin
  for i := 0 to High(Disks) do
    if Disks[i] = '' then Exit(False);
  Result := True;
end;

function FindInstallDisks(const Sys, Dir: string; out Disks: TDiskList; out Missing: string): Boolean;
var i: Integer; office31: TDiskList;
begin
  Disks := nil;
  SetLength(Disks, DiskCountFor(Sys));
  Missing := '';
  if (Dir <> '') and DirectoryExists(Dir) then
  begin
    { The 3.0 first; the 3.1 only as a complete set. }
    Search(Sys, Dir, 2, False, Disks);
    if (Sys = 'office') and not AllThere(Disks) then
    begin
      office31 := nil;
      SetLength(office31, Length(Disks));
      Search(Sys, Dir, 2, True, office31);
      if AllThere(office31) then Disks := office31;
    end;
  end;
  { Name the missing disks for the message. }
  for i := 0 to High(Disks) do
    if Disks[i] = '' then
    begin
      if Missing <> '' then Missing := Missing + ', ';
      Missing := Missing + IntToStr(i + 1);
    end;
  if Pos(',', Missing) > 0 then
    Missing := Format('%s disks %s not found in %s', [InstallSystemName(Sys), Missing, Dir])
  else if Missing <> '' then
    Missing := Format('%s disk %s not found in %s', [InstallSystemName(Sys), Missing, Dir]);
  Result := Missing = '';
end;

function HardDiskBlank(const Path: string): Boolean;
var f: TFileStream; buf: array[0..65535] of Byte; n, i: Integer;
begin
  { A file that is not there counts as blank. }
  Result := True;
  if not FileExists(Path) then Exit;
  f := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
  try
    { One byte that is not zero is enough to say no. }
    repeat
      n := f.Read(buf, SizeOf(buf));
      for i := 0 to n - 1 do
        if buf[i] <> 0 then Exit(False);
    until n = 0;
  finally
    f.Free;
  end;
end;

procedure InstallScript(const Sys: string; const Disks: TDiskList; Blank: Boolean; Lines: TStrings);
var order: array of Integer; i: Integer;
begin
  { Each installer starts with the same window: Finished, Repair, Install
    and Restore. Install is lower in the Office System's, whose title has
    one more line. Coordinates are the OS's mouse location (720x364). }
  Lines.Add('# ' + InstallSystemName(Sys) + ' installer, made by lisarun --install');
  { The times are steps, long enough for the slowest case; the clicks after a
    disk wait for the disk itself. }
  if Sys = 'office' then Lines.Add('25000000 mouseto 600 216')    { Install }
  else Lines.Add('25000000 mouseto 600 208');
  Lines.Add('+500000 click');
  Lines.Add('+20000000 mouseto 600 121');      { OK: the disk on the internal connector }
  Lines.Add('+500000 click');
  if Blank then
  begin
    Lines.Add('+15000000 mouseto 600 173');    { Continue: erase and initialize }
    Lines.Add('+500000 click');
    Lines.Add('+80000000 mouseto 600 70');     { Don't Share (no MacWorks part) }
    Lines.Add('+500000 click');
  end
  else
  begin
    Lines.Add('+15000000 mouseto 590 70');     { Don't Erase: keep what is there }
    Lines.Add('+500000 click');
  end;
  { the installer ejects each diskette and asks for the next, then for
    disk 1 again }
  { The order the installer asks for them: 2 to the last, then 1. }
  order := nil;
  SetLength(order, Length(Disks));
  for i := 1 to High(Disks) do order[i - 1] := i;
  order[High(order)] := 0;
  for i := 0 to High(order) do
  begin
    Lines.Add('+1 insert ' + Disks[order[i]]);
    Lines.Add('+1 mouseto 600 118');           { Continue }
    Lines.Add('+500000 click');
  end;
  Lines.Add('+40000000 mouseto 607 117');      { OK: "...has been installed" }
  Lines.Add('+500000 click');
  Lines.Add('+20000000 mouseto 600 70');       { Finished }
  Lines.Add('+500000 click');
  Lines.Add('+20000000 mouseto 600 70');       { "Should the Lisa turn off or start up from the disk?" Off }
  Lines.Add('+500000 click');
end;

end.
