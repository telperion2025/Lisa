{ hd.pas - the ProFile and Widget driver (roadmap step 930).

  Both drives sit on the parallel VIA ($FCD901, registers 8 bytes apart)
  and both answer the ProFile's commands, which is all Carthage uses. The
  handshake is the boot ROM's [C, RM248.B PROINIT, STRTRD, STAT01, FINDD2,
  WFBSY, WFNBSY, SENDRSP; equates RM248.E]:

    port B: PB0 OCD in (0 = cable on), PB1 BSY in (0 = busy),
            PB2 ENBL out (0 = on), PB3 DIR out (1 = drive drives port A),
            PB4 CMD out (0 = asserted)
    1. assert CMD; wait for BSY; read the response on port A without
       handshake ($01 = ready for a command); answer $55; release CMD;
       wait for not busy
    2. send the six command bytes (0 read or 1 write, block high, middle,
       low, retries 10, sparing threshold 3) through the handshake port
    3. assert CMD again; the response is the command + 2; answer $55
    4. read: 4 status bytes, then the 532-byte block (20 header bytes and
       512 data bytes)
       write: send the 532 bytes, then a third handshake (response $06),
       then 4 status bytes

  The driver polls: a read or write runs to the end with interrupts let
  in, and never sleeps. Sector numbers are the drive's 532-byte blocks;
  the header bytes are written as zeros and ignored when read.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit hd;

{$mode objfpc}{$H-}{$R-}{$Q-}

interface

function hdinit: Boolean;
function hdread(sector: LongInt; buf: Pointer): LongInt;
function hdwrite(sector: LongInt; buf: Pointer): LongInt;
function hdblocks: LongInt;

var
  hdreads, hdwrites, hderrors: LongInt;
  hdwidget: Boolean;

implementation

uses machdep, sysent;

const
  { The VIA's registers, 8 bytes apart. }
  ORB = PVIA + $00;
  ORA = PVIA + $08;      { with handshake }
  DDRB = PVIA + $10;
  DDRA = PVIA + $18;
  PCR = PVIA + $60;
  PORTA = PVIA + $78;    { without handshake }
  KBORB = KBVIA + $00;
  KBDDRB = KBVIA + $04;

  BSY = 2;
  OCD = 1;
  { Polls before the driver gives up. }
  TIMEOUT = 2000000;

var
  nblocks: LongInt;

{ Change some bits of port B and keep the others. }
procedure orb_and(v: Byte); inline;
begin
  pokeb(ORB, peekb(ORB) and v);
end;

procedure orb_or(v: Byte); inline;
begin
  pokeb(ORB, peekb(ORB) or v);
end;

{ Both waits return False if the drive never answers. Being ready can take a
  whole seek, so that wait is longer. }
function waitbusy: Boolean;
var n: LongInt;
begin
  for n := 1 to TIMEOUT do
    if (peekb(ORB) and BSY) = 0 then Exit(True);
  Result := False;
end;

function waitready: Boolean;
var n: LongInt;
begin
  for n := 1 to TIMEOUT * 4 do
    if (peekb(ORB) and BSY) <> 0 then Exit(True);
  Result := False;
end;

{ The port as the drive expects it at rest. }
procedure portinit;
begin
  pokeb(KBORB, peekb(KBORB) or $A0);
  pokeb(KBDDRB, peekb(KBDDRB) or $A0);
  pokeb(PCR, (peekb(PCR) and $7B) or $6B);
  pokeb(DDRA, 0);
  orb_or($18);
  orb_and($FB);
  pokeb(DDRB, (peekb(DDRB) and $FC) or $1C);
end;

{ assert CMD, check the drive's response and answer $55 }
function handshake(expect: Byte): Boolean;
var r: Byte;
begin
  orb_and($EF);              { cmd = true }
  pokeb(DDRA, 0);
  if not waitbusy then
  begin
    orb_or($18);
    Exit(False);
  end;
  r := peekb(PORTA);
  orb_and($E7);              { dir = out, cmd = true }
  pokeb(DDRA, $FF);
  { A wrong response is not answered with $55, and the drive drops the
    command. }
  if r = expect then pokeb(PORTA, $55) else pokeb(PORTA, 0);
  orb_or($10);               { cmd = false }
  Result := (r = expect) and waitready;
  pokeb(DDRA, 0);
  orb_or($18);
end;

{ Waits for the drive, sends the command and takes its answer. A drive that
  was left in the middle of something gets a second chance. }
function startcmd(cmd: Byte; block: LongInt): Boolean;
var i: LongInt; c: array[0..5] of Byte;
begin
  Result := False;
  if not waitready then Exit;
  if not handshake($01) then
  begin
    if not waitready then Exit;
    if not handshake($01) then Exit;
  end;
  { The six command bytes. }
  c[0] := cmd;
  c[1] := (block shr 16) and $FF;
  c[2] := (block shr 8) and $FF;
  c[3] := block and $FF;
  c[4] := 10;
  c[5] := 3;
  orb_and($F7);              { dir = out }
  pokeb(DDRA, $FF);
  for i := 0 to 5 do pokeb(ORA, c[i]);
  orb_or($08);
  pokeb(DDRA, 0);
  Result := handshake(cmd + 2);
end;

{ Reads one sector. Interrupts are masked, as nothing may touch the port
  halfway. }
function hdread(sector: LongInt; buf: Pointer): LongInt;
var i: LongInt; st: array[0..3] of Byte; p: PByte; s: Word;
begin
  s := splhigh;
  Inc(hdreads);
  if not startcmd(0, sector) then
  begin
    Inc(hderrors);
    splx(s);
    Exit(EIO);
  end;
  { Status, the header that is not used, then the data. }
  for i := 0 to 3 do st[i] := peekb(ORA);
  for i := 0 to 19 do peekb(ORA);
  p := buf;
  for i := 0 to 511 do
  begin
    p^ := peekb(ORA);
    Inc(p);
  end;
  splx(s);
  { The status bits that mean the read went wrong. }
  if ((st[0] and $C1) or (st[1] and $40)) <> 0 then
  begin
    Inc(hderrors);
    Exit(EIO);
  end;
  Result := 0;
end;

{ Writes one sector: the command, 20 zero bytes of header, the data, then a
  last handshake. }
function hdwrite(sector: LongInt; buf: Pointer): LongInt;
var i: LongInt; st: array[0..3] of Byte; p: PByte; s: Word;
begin
  s := splhigh;
  Inc(hdwrites);
  if not startcmd(1, sector) then
  begin
    Inc(hderrors);
    splx(s);
    Exit(EIO);
  end;
  orb_and($F7);
  pokeb(DDRA, $FF);
  for i := 0 to 19 do pokeb(ORA, 0);
  p := buf;
  for i := 0 to 511 do
  begin
    pokeb(ORA, p^);
    Inc(p);
  end;
  orb_or($08);
  pokeb(DDRA, 0);
  if not handshake($06) then
  begin
    Inc(hderrors);
    splx(s);
    Exit(EIO);
  end;
  for i := 0 to 3 do st[i] := peekb(ORA);
  splx(s);
  Result := 0;
end;

{ Is there a drive, and which kind is it? }
function hdinit: Boolean;
var buf: array[0..531] of Byte; i: LongInt; st: array[0..3] of Byte; s: Word;
begin
  portinit;
  { The cable's line is low when a drive is connected. }
  Result := (peekb(ORB) and OCD) = 0;
  if not Result then Exit;
  { the status block ($FFFFFF): name, device number (middle byte 0 for
    a ProFile), firmware, then the block count at 18-20 }
  s := splhigh;
  nblocks := 9728;
  hdwidget := False;
  if startcmd(0, $FFFFFF) then
  begin
    for i := 0 to 3 do st[i] := peekb(ORA);
    for i := 0 to 531 do buf[i] := peekb(ORA);
    nblocks := (LongInt(buf[18]) shl 16) or (LongInt(buf[19]) shl 8) or buf[20];
    hdwidget := buf[14] <> 0;
    if nblocks <= 0 then nblocks := 9728;
  end;
  splx(s);
end;

function hdblocks: LongInt;
begin
  Result := nblocks;
end;

end.
