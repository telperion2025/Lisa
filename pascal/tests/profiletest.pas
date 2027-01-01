{ profiletest - checks the ProFile model (profile.pas) through the parallel
  VIA, the way the boot ROM (RM248.B STAT01/FINDD2/READIT) and the OS driver
  (SOURCE-PROFILEASM) drive it: CMD on PB4, BSY on PB1 and CA1, handshake
  bytes on port A without handshake (register 15), command and block bytes
  on port A with handshake (register 1).

  Writes block 5 with a pattern, reads it back, reads the status block
  $FFFFFF, and checks the image file written by Save.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program profiletest;

{$mode objfpc}{$H+}

uses SysUtils, Classes, lisaio, profile{$ifdef unix}, BaseUnix{$endif};

const
  BASE = $FCD901;   { ROM address; the OS uses $FCD801 }
  ORB = 0; IRA = 1; DDRB = 2; DDRA = 3; PCR = 12; IFR = 13; PORTA = 15;

var
  IO: TLisaIO;
  Failures: Integer = 0;
  Path: string;

procedure Check(Cond: Boolean; const What: string);
begin
  if not Cond then
  begin
    WriteLn('FAIL: ', What);
    Inc(Failures);
  end;
end;

{ The VIA's registers are 8 bytes apart. }
function Rd(Reg: Integer): Byte;
begin
  Result := Byte(IO.Read(BASE + LongWord(Reg) * 8));
end;

procedure Wr(Reg: Integer; V: Byte);
begin
  IO.Write(BASE + LongWord(Reg) * 8, V);
end;

{ Runs E clocks until BSY reads Busy (PB1 = 0 when busy). }
function WaitBsy(Busy: Boolean): Boolean;
var i: Integer;
begin
  for i := 1 to 100000 do
  begin
    if ((Rd(ORB) and $02) = 0) = Busy then Exit(True);
    IO.Tick;
  end;
  Result := False;
end;

{ FINDD2: assert CMD, wait for busy, check the response, answer $55,
  release CMD, wait for not busy. Also checks CA1 on the busy edge. }
procedure Handshake(Expect: Byte);
var r: Byte;
begin
  Wr(PCR, $6A);                     { CA1 on the falling edge }
  Wr(IFR, $02);
  Wr(ORB, Rd(ORB) and $EF);         { cmd = true }
  Wr(DDRA, 0);
  Check(WaitBsy(True), Format('busy for response %.2x', [Expect]));
  Check((Rd(IFR) and $02) <> 0, 'CA1 set on BSY falling');
  r := Rd(PORTA);
  Check(r = Expect, Format('response %.2x, expected %.2x', [r, Expect]));
  Wr(ORB, Rd(ORB) and $E7);         { dir = out, cmd = true }
  Wr(DDRA, $FF);
  Wr(PORTA, $55);
  Wr(ORB, Rd(ORB) or $10);          { cmd = false }
  Check(WaitBsy(False), Format('not busy after response %.2x', [Expect]));
  Wr(DDRA, 0);
  Wr(ORB, Rd(ORB) or $18);          { dir = in, cmd = false }
end;

{ The opening handshake and the six command bytes. }
procedure SendCommand(Cmd: Byte; Block: LongWord);
begin
  Handshake($01);
  Wr(ORB, Rd(ORB) and $F7);         { dir = out }
  Wr(DDRA, $FF);
  Wr(IRA, Cmd);
  Wr(IRA, Block shr 16);
  Wr(IRA, (Block shr 8) and $FF);
  Wr(IRA, Block and $FF);
  Wr(IRA, 10);                      { retries }
  Wr(IRA, 3);                       { sparing threshold }
  Wr(ORB, Rd(ORB) or $08);
  Wr(DDRA, 0);
end;

{ A read: status, then the 532 bytes. }
procedure ReadBlock(Block: LongWord; out Buf: array of Byte);
var i: Integer;
begin
  SendCommand(0, Block);
  Handshake($02);
  for i := 0 to 3 do Check(Rd(IRA) = 0, 'read status byte zero');
  for i := 0 to PROFILE_BLOCK - 1 do Buf[i] := Rd(IRA);
end;

{ A write: the block, then the closing handshake and status. }
procedure WriteBlock(Block: LongWord; const Buf: array of Byte);
var i: Integer;
begin
  SendCommand(1, Block);
  Handshake($03);
  Wr(ORB, Rd(ORB) and $F7);
  Wr(DDRA, $FF);
  for i := 0 to PROFILE_BLOCK - 1 do Wr(IRA, Buf[i]);
  Wr(ORB, Rd(ORB) or $08);
  Wr(DDRA, 0);
  Handshake($06);
  for i := 0 to 3 do Check(Rd(IRA) = 0, 'write status byte zero');
end;

var
  a, b: array[0..PROFILE_BLOCK - 1] of Byte;
  {$ifdef unix} st: stat; {$endif}
  i: Integer;
  f: TFileStream;
{ Write, read back, look at the counts, then at the file. }
begin
  Path := GetTempFileName('', 'profiletest');
  DeleteFile(Path);
  IO := TLisaIO.Create;
  try
    IO.AttachHardDisk(Path);
    { PROINIT: port set-up, then OCD (PB0) low = connected. }
    Wr(ORB, Rd(ORB) or $18);
    Wr(ORB, Rd(ORB) and $FB);
    Wr(DDRB, (Rd(DDRB) and $FC) or $1C);
    Wr(DDRA, 0);
    Check((Rd(ORB) and $01) = 0, 'OCD low');
    Check((Rd(ORB) and $02) <> 0, 'ready at start');

    ReadBlock($FFFFFF, a);
    Check(Copy(PChar(@a[0]), 1, 7) = 'PROFILE', 'status block name');
    Check(a[14] = 0, 'drive type 0 (ProFile)');
    Check((a[18] shl 16) or (a[19] shl 8) or a[20] = PROFILE_BLOCKS, 'block count');

    for i := 0 to PROFILE_BLOCK - 1 do a[i] := (i * 7 + 3) and $FF;
    WriteBlock(5, a);
    ReadBlock(5, b);
    Check(CompareMem(@a[0], @b[0], PROFILE_BLOCK), 'block 5 reads back');
    ReadBlock(6, b);
    Check(b[0] = 0, 'block 6 still blank');
    Check((IO.HardDisk.Reads = 3) and (IO.HardDisk.Writes = 1), 'counts');

    { The same VIA at $FCD801 (OS address). }
    Check(IO.Read($FCD801 + 3 * 8) = Rd(DDRA), 'VIA at $FCD801');

    IO.HardDisk.Save;
    f := TFileStream.Create(Path, fmOpenRead);
    try
      Check(f.Size = PROFILE_BLOCK * PROFILE_BLOCKS, 'image size');
      f.Position := 5 * PROFILE_BLOCK;
      f.ReadBuffer(b[0], PROFILE_BLOCK);
      Check(CompareMem(@a[0], @b[0], PROFILE_BLOCK), 'block 5 in the image file');
    finally
      f.Free;
    end;

    { No copy can be made beside the image (here a folder has its name):
      the image is written in place, not lost. }
    a[0] := a[0] xor $FF;
    WriteBlock(5, a);
    ForceDirectories(Path + '.saving');
    try
      IO.HardDisk.Save;
    finally
      RemoveDir(Path + '.saving');
    end;
    f := TFileStream.Create(Path, fmOpenRead);
    try
      Check(f.Size = PROFILE_BLOCK * PROFILE_BLOCKS, 'image size, written in place');
      f.Position := 5 * PROFILE_BLOCK;
      f.ReadBuffer(b[0], PROFILE_BLOCK);
      Check(CompareMem(@a[0], @b[0], PROFILE_BLOCK), 'block 5 written in place');
    finally
      f.Free;
    end;
    {$ifdef unix}
    fpChmod(Path, &600);
    WriteBlock(5, a);
    IO.HardDisk.Save;
    Check((fpStat(Path, st) = 0) and (st.st_mode and &777 = &600), 'a save keeps the image''s permissions');
    {$endif}
  finally
    IO.Free;
    DeleteFile(Path);
  end;
  if Failures = 0 then WriteLn('profiletest: all checks passed')
  else
  begin
    WriteLn('profiletest: ', Failures, ' failures');
    Halt(1);
  end;
end.
