{ fdctest - checks the floppy controller (floppyctl.pas) through its shared
  RAM, the way the 68000 drives it: commands written at $FCC001 + 2n, the go
  byte polled, IST read at $FCC05F, sector data at $FCC401.

  Uses a raw 400K image with tags, written to a temporary file, in which
  every byte of block b is (b + offset) mod 256 and every tag byte is b.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
program fdctest;

{$mode objfpc}{$H+}

uses SysUtils, Classes, sonydisk, floppyctl;

var
  F: TFloppyController;
  Img: TSonyImage;
  Failures: Integer = 0;

procedure Check(Cond: Boolean; const What: string);
begin
  if not Cond then
  begin
    WriteLn('FAIL: ', What);
    Inc(Failures);
  end;
end;

{ 68000 view: byte n of the 6504 RAM is at $FCC001 + 2n }
function Peek(N: Integer): Byte;
begin
  Result := F.Read(1 + 2 * N);
end;

procedure Poke(N: Integer; V: Byte);
begin
  F.Write(1 + 2 * N, V);
end;

{ Write the go byte and tick until the controller takes it. }
procedure Go(Cmd: Byte);
var i: Integer;
begin
  Poke(IOB_GOBYTE, Cmd);
  for i := 1 to 1000 do
  begin
    F.Tick;
    if Peek(IOB_GOBYTE) = 0 then Exit;
  end;
  Check(False, Format('go byte %.2x never taken', [Cmd]));
end;

{ Tick until FDIR rises. }
function WaitFdir: Boolean;
var i: Integer;
begin
  for i := 1 to 100000 do
  begin
    if F.Fdir then Exit(True);
    F.Tick;
  end;
  Result := False;
end;

procedure Rwts(Cmd, Side, Sector, Track: Byte);
begin
  Poke(IOB_COMMAND, Cmd);
  Poke(IOB_DRIVE, $80);
  Poke(IOB_SIDE, Side);
  Poke(IOB_SECTOR, Sector);
  Poke(IOB_TRACK, Track);
  Go($81);
end;

procedure ClearIst;
begin
  Poke(IOB_COMMAND, $FF);
  Go($85);
end;

function MakeImage: string;
var s: TFileStream; buf: array of Byte; b, i: Integer;
begin
  Result := GetTempFileName('', 'fdctest');
  SetLength(buf, 419200);
  for b := 0 to 799 do
  begin
    for i := 0 to 511 do buf[b * 512 + i] := Byte(b + i);
    for i := 0 to 11 do buf[409600 + b * 12 + i] := Byte(b);
  end;
  s := TFileStream.Create(Result, fmCreate);
  try
    s.WriteBuffer(buf[0], Length(buf));
  finally
    s.Free;
  end;
end;

var
  path: string;
  i: Integer;
  ok: Boolean;
begin
  path := MakeImage;
  Img := TSonyImage.LoadFromFile(path);
  F := TFloppyController.Create;
  try
    { cold start }
    Check(Peek(ROM_ID) = $88, 'ROM id $88 at $FCC031');
    Check(F.Read($31) = $88, 'ROM id read through the 68000 offset');
    Check(F.Read($30) = 0, 'even bytes are not connected');
    Check(Peek(ST_CLAMPED) = 0, 'no disk: not clamped');
    Check(F.DiskDiag, 'DSKDIAG high when idle');

    { handshake }
    Go($80);
    Check(Peek(IOB_ERRSTAT) = 0, 'handshake: no error');

    { disk in, drive not yet enabled: clamped, no interrupt }
    F.InsertDisk(Img);
    Check(Peek(ST_CLAMPED) = $FF, 'disk clamped on insertion');
    Check(not F.Fdir, 'no FDIR while IMSK is clear');

    { a read with the drive not enabled fails with error 8 and interrupts
      (Rw400), but the mask is still clear so FDIR stays low }
    Rwts(0, 0, 0, 0);
    Check(Peek(IOB_ERRSTAT) = GERR_ENABLE, 'read before enable: error 8');
    Check((Peek(ST_IST) and $C0) = $C0, 'IST bits 6 and 7 after the error');
    Check(not F.Fdir, 'FDIR masked');
    ClearIst;
    Check(Peek(ST_IST) = 0, 'IST cleared by $85');

    { enable the lower drive: IMSK bit 7 }
    Poke(IOB_COMMAND, $80);
    Go($86);
    Check(Peek(ST_IMSK) = $80, 'IMSK $80 after $86');

    { read track 1 sector 3 = block 15 }
    Rwts(0, 0, 3, 1);
    Check(Peek(IOB_ERRSTAT) = 0, 'read accepted');
    Check(not F.DiskDiag, 'DSKDIAG low while reading');
    Check(WaitFdir, 'FDIR after the read');
    Check(F.DiskDiag, 'DSKDIAG high after the read');
    Check(Peek(ST_IST) = $C0, 'IST $C0 after the read');
    Check(Peek(IOB_ERRSTAT) = 0, 'read: no error');
    ok := True;
    for i := 0 to 511 do
      if Peek(BUF_DATA + i) <> Byte(15 + i) then ok := False;
    Check(ok, 'data of block 15 at $FCC401');
    ok := True;
    for i := 0 to 11 do
      if Peek(BUF_TAG + i) <> 15 then ok := False;
    Check(ok, 'tag of block 15 at $FCC3E9');
    Check(Peek(ST_CURTRACK) = 1, 'current track 1');

    { a second command while the interrupt is pending: error 9 }
    Rwts(0, 0, 0, 0);
    Check(Peek(IOB_ERRSTAT) = GERR_INTR, 'pending interrupt: error 9');
    ClearIst;
    Check(not F.Fdir, 'FDIR low after $85');

    { bad parameters }
    Rwts(0, 0, 9, 70);           { tracks 64-79 have 8 sectors }
    Check(Peek(IOB_ERRSTAT) = GERR_SECTOR, 'sector out of range: error 4');
    ClearIst;
    Rwts(0, 1, 0, 0);            { single-sided drive }
    Check(Peek(IOB_ERRSTAT) = GERR_SIDE, 'side 1: error 3');
    ClearIst;
    Rwts(10, 0, 0, 0);
    Check(Peek(IOB_ERRSTAT) = GERR_CMD, 'command 10: error 1');
    ClearIst;

    { write track 16 sector 0 = block 192, then read it back }
    for i := 0 to 511 do Poke(BUF_DATA + i, Byte(i xor $5A));
    for i := 0 to 11 do Poke(BUF_TAG + i, $A0 + i);
    Rwts(1, 0, 0, 16);
    Check(WaitFdir and (Peek(IOB_ERRSTAT) = 0), 'write done');
    ClearIst;
    for i := 0 to 511 do Poke(BUF_DATA + i, 0);
    Rwts(0, 0, 0, 16);
    Check(WaitFdir, 'read back done');
    ok := True;
    for i := 0 to 511 do
      if Peek(BUF_DATA + i) <> Byte(i xor $5A) then ok := False;
    for i := 0 to 11 do
      if Peek(BUF_TAG + i) <> $A0 + i then ok := False;
    Check(ok, 'written block reads back');
    ClearIst;

    { seek: no interrupt }
    Poke(IOB_DRIVE, $80); Poke(IOB_SIDE, 0); Poke(IOB_TRACK, 40);
    Go($83);
    Check((Peek(IOB_ERRSTAT) = 0) and (Peek(ST_CURTRACK) = 40), 'seek to track 40');
    Check(not F.Fdir, 'seek does not interrupt');

    { unclamp ejects the disk }
    Rwts(2, 0, 0, 0);
    Check(WaitFdir, 'unclamp done');
    Check((Peek(ST_CLAMPED) = 0) and (F.Disk = nil), 'disk ejected');
    ClearIst;

    { wait in ROM: go byte cleared, then $69, $96 restarts the controller }
    Go($88);
    Poke(IOB_GOBYTE, $69); F.Tick;
    Poke(IOB_GOBYTE, $96); F.Tick;
    Check((Peek(ST_IMSK) = 0) and (Peek(ROM_ID) = $88) and (Peek(IOB_GOBYTE) = 0),
      'restart after $69, $96');

    { drop dead: go byte cleared, then no more commands }
    Go($89);
    Poke(IOB_GOBYTE, $80);
    for i := 1 to 100 do F.Tick;
    Check(Peek(IOB_GOBYTE) = $80, 'no commands after $89');
  finally
    F.Free;
    Img.Free;
    DeleteFile(path);
  end;
  if Failures = 0 then WriteLn('fdctest: all checks passed')
  else
  begin
    WriteLn('fdctest: ', Failures, ' failed');
    Halt(1);
  end;
end.
