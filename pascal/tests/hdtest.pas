{ hdtest - the ProFile and Widget (profile.pas) through the parallel
  port's VIA, as the boot ROM and the OS driver drive them (see the
  protocol notes at the top of profile.pas and pascal/tests/profiletest.pas,
  which covers commands 1-4: read, write, the status block, the handshake).
  One section per roadmap step:
    "M4 unit: Profile command 5-12"
    "M4 unit: Widget command 1-12"
    "M4 unit: harddisk image integrity 3-12"

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program hdtest;

{$mode objfpc}{$H+}

uses SysUtils, Classes, lisaio, profile;

const
  ORB = 0; IRA = 1; DDRB = 2; DDRA = 3; PCR = 12; IFR = 13; IER = 14; PORTA = 15;
  CARD_ROM = 'images/roms/lisa/lisa_parallel_interface_193A.bin';

type
  TBlock = array[0..PROFILE_BLOCK - 1] of Byte;

var
  IO: TLisaIO;
  Base: LongWord = $FCD901;     { the built-in port's VIA (the ROM's address) }
  Failures: Integer = 0;
  Checks: Integer = 0;
  Section: string;
  Tmp: string;
  Status: array[0..3] of Byte;

procedure Check(Cond: Boolean; const What: string);
begin
  Inc(Checks);
  if not Cond then
  begin
    WriteLn('FAIL [', Section, ']: ', What);
    Inc(Failures);
  end;
end;

{ The VIA's registers are 8 bytes apart; Base moves to a card's VIA for one
  test. }
function Rd(Reg: Integer): Byte;
begin
  Result := Byte(IO.Read(Base + LongWord(Reg) * 8));
end;

procedure Wr(Reg: Integer; V: Byte);
begin
  IO.Write(Base + LongWord(Reg) * 8, V);
end;

{ BSY is PB1, low when the drive is busy. }
function WaitBsy(Busy: Boolean; Limit: Integer = 100000): Boolean;
var i: Integer;
begin
  for i := 1 to Limit do
  begin
    if ((Rd(ORB) and $02) = 0) = Busy then Exit(True);
    IO.Tick;
  end;
  Result := False;
end;

{ The port as the OS sets it up: CMD and DIR out, enabled. }
procedure PortInit;
begin
  Wr(ORB, Rd(ORB) or $18);
  Wr(ORB, Rd(ORB) and $FB);
  Wr(DDRB, (Rd(DDRB) and $FC) or $1C);
  Wr(DDRA, 0);
  Wr(PCR, $00);
end;

{ CMD, wait for busy, read the response, answer Reply, release CMD, wait
  for not busy. Returns the response. }
function Shake(Reply: Byte = $55): Byte;
begin
  Wr(ORB, Rd(ORB) and $EF);
  Wr(DDRA, 0);
  if not WaitBsy(True) then Exit($FF);
  Result := Rd(PORTA);
  Wr(ORB, Rd(ORB) and $E7);
  Wr(DDRA, $FF);
  Wr(PORTA, Reply);
  Wr(ORB, Rd(ORB) or $10);
  WaitBsy(False);
  Wr(DDRA, 0);
  Wr(ORB, Rd(ORB) or $18);
end;

{ Turns the bus round and sends bytes to the drive. }
procedure SendBytes(const B: array of Byte);
var i: Integer;
begin
  Wr(ORB, Rd(ORB) and $F7);
  Wr(DDRA, $FF);
  for i := 0 to High(B) do Wr(IRA, B[i]);
  Wr(ORB, Rd(ORB) or $08);
  Wr(DDRA, 0);
end;

{ Opens with a handshake, then the six command bytes: retries 10 and sparing
  threshold 3 are the OS's own. }
function SendCommand(Cmd: Byte; Block: LongWord): Boolean;
begin
  Result := Shake = $01;
  SendBytes([Cmd, Block shr 16, (Block shr 8) and $FF, Block and $FF, 10, 3]);
end;

{ The four status bytes after a read or a write. }
procedure TakeStatus;
var i: Integer;
begin
  for i := 0 to 3 do Status[i] := Rd(IRA);
end;

procedure TakeBlock(out B: TBlock);
var i: Integer;
begin
  for i := 0 to PROFILE_BLOCK - 1 do B[i] := Rd(IRA);
end;

{ A whole block read, as the driver does it. }
function ReadBlk(Block: LongWord; out B: TBlock): Boolean;
begin
  Result := SendCommand(0, Block) and (Shake = $02);
  TakeStatus;
  TakeBlock(B);
end;

{ A whole block written. }
function WriteBlk(Block: LongWord; const B: TBlock; Cmd: Byte = 1): Boolean;
begin
  Result := SendCommand(Cmd, Block) and (Shake = Cmd + 2);
  SendBytes(B);
  Result := Result and (Shake = $06);
  TakeStatus;
end;

{ Fills a block with bytes that depend on its number. }
procedure Pattern(var B: TBlock; Seed: LongWord);
var i: Integer;
begin
  for i := 0 to PROFILE_BLOCK - 1 do B[i] := Byte(Seed * 31 + LongWord(i) * 7 + (Seed shr 8));
end;

{ A new machine with a new, blank drive. }
function NewDrive(const Name: string; Widget: Boolean = False): string;
begin
  Result := Tmp + Name;
  DeleteFile(Result);
  IO.Free;
  IO := TLisaIO.Create;
  IO.AttachHardDisk(Result, Widget);
  Base := $FCD901;
  PortInit;
end;

function FileSize_(const P: string): Int64;
var f: TFileStream;
begin
  f := TFileStream.Create(P, fmOpenRead or fmShareDenyNone);
  try Result := f.Size; finally f.Free; end;
end;

{ ---- ProFile commands 5-12 ---- }

{ The ProFile's commands beyond plain reads and writes. }
procedure ProFileCommands;
var a, b: TBlock; ok: Boolean; i, n: Integer;
begin
  NewDrive('pf.img');

  Section := 'Profile command 5';
  Pattern(a, 77);
  Check(WriteBlk(40, a, 2), 'write-verify (command 2): response $04, then $06');
  Check(Status[0] = 0, 'write-verify status 0');
  Check(ReadBlk(40, b) and CompareMem(@a, @b, SizeOf(a)), 'the verified block reads back');

  Section := 'Profile command 6';
  Check(ReadBlk(PROFILE_BLOCKS, b), 'read of block 9728 (past the end) completes the handshake');
  Check((Status[0] and $04) <> 0, 'and reports the error in status byte 0');
  Check(ReadBlk(PROFILE_BLOCKS - 1, b) and (Status[0] = 0), 'the last block, 9727, reads');

  Section := 'Profile command 7';
  n := IO.HardDisk.Writes;
  Pattern(a, 5);
  Check(WriteBlk($123456, a), 'write past the end completes the handshake');
  Check((Status[0] and $04) <> 0, 'and reports the error');
  ok := True;
  for i := 0 to High(IO.HardDisk.Data) do if IO.HardDisk.Data[i] <> 0 then
    if (i < 40 * PROFILE_BLOCK) or (i >= 41 * PROFILE_BLOCK) then ok := False;
  Check(ok and (IO.HardDisk.Writes = n + 1), 'nothing written but block 40');

  Section := 'Profile command 8';
  { the host answers something other than $55: the command is dropped }
  n := IO.HardDisk.Reads;
  Check(SendCommand(0, 40), 'command bytes sent');
  Check(Shake($AA) = $02, 'response $02 answered with $AA');
  Check(IO.HardDisk.Reads = n, 'no read done');
  Check(Shake = $01, 'the drive waits for a new command');
  Shake($AA);

  Section := 'Profile command 9';
  { CMD pulsed and released before the drive answers (the OS's port
    set-up): the drive goes back to waiting }
  Wr(ORB, Rd(ORB) and $EF);
  IO.Tick;
  Wr(ORB, Rd(ORB) or $10);
  for i := 1 to 100 do IO.Tick;
  Check((Rd(ORB) and $02) <> 0, 'not busy after the pulse');
  Check(ReadBlk(40, b) and (Status[0] = 0), 'and the next command works');

  Section := 'Profile command 10';
  { reset: PB7 of the keyboard VIA driven low (ROM DOCRES) mid-command }
  Check(SendCommand(0, 40), 'a command under way');
  IO.Write($FCDD81 + 2 * 2, $80);              { keyboard VIA DDRB: PB7 out }
  IO.Write($FCDD81, 0);                        { PB7 low }
  IO.Write($FCDD81, $80);
  for i := 1 to 100 do IO.Tick;
  Check((Rd(ORB) and $02) <> 0, 'the reset leaves the drive ready');
  Check(Shake = $01, 'and waiting for a new command');
  Shake($AA);

  Section := 'Profile command 11';
  { the OS's way: an interrupt on BSY's edge (CA1), not polling }
  Wr(PCR, $00);                                { CA1 on the falling edge }
  Wr(IFR, $7F);
  Wr(IER, $80 or $02);
  Wr(ORB, Rd(ORB) and $EF);                    { CMD }
  i := 0;
  while (IO.IrqLevel = 0) and (i < 1000) do begin IO.Tick; Inc(i); end;
  Check(IO.IrqLevel = 1, 'BSY falling raises level 1 through CA1');
  Check(Rd(PORTA) = $01, 'with response $01 on port A');
  Rd(IRA);                                     { reading port A clears CA1 }
  Check(IO.IrqLevel = 0, 'reading port A acknowledges it');
  Wr(PCR, $01);                                { rising edge for not busy }
  Wr(ORB, Rd(ORB) and $E7); Wr(DDRA, $FF); Wr(PORTA, $AA); Wr(ORB, Rd(ORB) or $10);
  i := 0;
  while (IO.IrqLevel = 0) and (i < 100000) do begin IO.Tick; Inc(i); end;
  Check(IO.IrqLevel = 1, 'BSY rising (drive done) interrupts with PCR bit 0 set');
  Wr(IER, $02); Wr(IFR, $7F); Wr(PCR, 0); Wr(DDRA, 0); Wr(ORB, Rd(ORB) or $18);

  Section := 'Profile command 12';
  { block 0 and the last, any retry count and sparing threshold }
  Pattern(a, 1);
  Check(Shake = $01, 'start');
  SendBytes([1, 0, 0, 0, 0, 0]);               { write block 0, retries 0, threshold 0 }
  Check(Shake = $03, 'write block 0 with retries 0');
  SendBytes(a);
  Check((Shake = $06), 'data taken');
  TakeStatus;
  Check(ReadBlk(0, b) and CompareMem(@a, @b, SizeOf(a)), 'block 0 reads back');
  Pattern(a, 9727);
  Check(WriteBlk(9727, a) and ReadBlk(9727, b) and CompareMem(@a, @b, SizeOf(a)), 'block 9727 too');
end;

{ ---- Widget commands 1-12 ---- }

{ A Widget command in its own form. }
procedure Native(const B: array of Byte);
var s, i: Integer; c: array of Byte;
begin
  { the bytes then the check byte: the complement of their sum }
  SetLength(c, Length(B) + 1);
  s := 0;
  for i := 0 to High(B) do begin c[i] := B[i]; Inc(s, B[i]); end;
  c[High(c)] := Byte(not s);
  SendBytes(c);
end;

{ The Widget answers the ProFile's commands and its own longer ones. }
procedure WidgetCommands;
var a, b: TBlock; buf: array[0..515] of Byte; i, n, r: Integer; ok: Boolean;
begin
  NewDrive('widget.img', True);

  Section := 'Widget command 1';
  Check(ReadBlk($FFFFFF, b), 'status block read');
  Check(Copy(PChar(@b[0]), 1, 9) = 'Widget-10', 'it names itself Widget-10');
  Check((b[13] = 0) and (b[14] = 1) and (b[15] = 0), 'device number $00 $01 $00 (middle byte not 0)');
  Check((b[18] shl 16) or (b[19] shl 8) or b[20] = WIDGET_BLOCKS, '19456 blocks');

  Section := 'Widget command 2';
  Pattern(a, 300);
  IO.HardDisk.Data[300 * PROFILE_BLOCK] := 0;
  Move(a, IO.HardDisk.Data[300 * PROFILE_BLOCK], PROFILE_BLOCK);
  Check(ReadBlk(300, b) and CompareMem(@a, @b, SizeOf(a)), 'a ProFile read (the boot ROM''s) works on the Widget');

  Section := 'Widget command 3';
  Pattern(a, 19000);
  Check(WriteBlk(19000, a) and ReadBlk(19000, b) and CompareMem(@a, @b, SizeOf(a)),
    'a ProFile write beyond the ProFile''s 9728 blocks');

  Section := 'Widget command 4';
  Pattern(a, 1000);
  Move(a, IO.HardDisk.Data[1000 * PROFILE_BLOCK], PROFILE_BLOCK);
  Check(Shake = $01, 'start');
  Native([$26, 0, 1, 0, 3, $E8]);              { read 1 block at 1000 }
  r := Shake;
  Check(r = $22, Format('multi-block read: response $22 (%.2x)', [r]));
  TakeStatus; TakeBlock(b);
  Check((Status[0] = 0) and CompareMem(@a, @b, SizeOf(a)), 'block 1000 sent');
  Check(Shake($69) = $01, 'then the drive answers $01 (the OS replies $69)');

  Section := 'Widget command 5';
  for i := 0 to 3 do
  begin
    Pattern(a, 2000 + i);
    Move(a, IO.HardDisk.Data[(2000 + i) * PROFILE_BLOCK], PROFILE_BLOCK);
  end;
  Check(Shake = $01, 'start');
  Native([$26, 0, 4, 0, $07, $D0]);            { read 4 blocks at 2000 }
  ok := True;
  for i := 0 to 3 do
  begin
    if Shake <> $22 then ok := False;
    TakeStatus; TakeBlock(b);
    Pattern(a, 2000 + i);
    if not CompareMem(@a, @b, SizeOf(a)) then ok := False;
  end;
  Check(ok, 'four blocks, each after a $22 handshake');
  Check(Shake($69) = $01, 'then $01');

  Section := 'Widget command 6';
  Pattern(a, 4321);
  Check(Shake = $01, 'start');
  Native([$26, 1, 1, 0, $10, $E1]);            { write 1 block at 4321 }
  SendBytes(a);                                { data straight after }
  r := Shake;
  Check(r = $23, Format('multi-block write: $23 (%.2x)', [r]));
  Check(Shake = $27, 'then $27 when the last block is done');
  TakeStatus;
  Check(Status[0] = 0, 'status 0');
  Check(CompareMem(@a, @IO.HardDisk.Data[4321 * PROFILE_BLOCK], PROFILE_BLOCK), 'block 4321 written');

  Section := 'Widget command 7';
  Check(Shake = $01, 'start');
  Pattern(a, 6000);
  Native([$26, 1, 3, 0, $17, $70]);            { write 3 blocks at 6000 }
  SendBytes(a);
  ok := Shake = $23;
  for i := 1 to 2 do
  begin
    Pattern(a, 6000 + i);
    SendBytes(a);                              { the next block after the $23 handshake }
    if Shake <> $23 then ok := False;
  end;
  ok := ok and (Shake = $27);
  TakeStatus;
  for i := 0 to 2 do
  begin
    Pattern(a, 6000 + i);
    if not CompareMem(@a, @IO.HardDisk.Data[(6000 + i) * PROFILE_BLOCK], PROFILE_BLOCK) then ok := False;
  end;
  Check(ok, 'three blocks written, $23 $23 $23 then $27');

  Section := 'Widget command 8';
  Check(Shake = $01, 'start');
  Native([$12, $0D]);                          { read the spare table }
  r := Shake;
  Check(r = $0F, Format('spare table: response $0F (%.2x)', [r]));
  for i := 0 to High(buf) do buf[i] := Rd(IRA);
  Check((buf[4 + 9] = 1) and (buf[4 + 454] = $00) and (buf[4 + 455] = $0C) and
        (buf[4 + 456] = $05) and (buf[4 + 457] = $11),
    'interleave 1 at 9 and the 5:1 soft interleave map $000C0511 at 454');

  Section := 'Widget command 9';
  Check(Shake = $01, 'start');
  Native([$13, $01, $05]);                     { the controller's state registers }
  r := Shake;
  Check(r = $03, Format('state registers: response $03 (%.2x)', [r]));
  TakeStatus;
  Check(Status[0] = 0, 'status 0');

  Section := 'Widget command 10';
  Check(Shake = $01, 'start');
  Native([$26, 0, 1, $00, $4C, $00]);          { block 19456: past the end }
  Check(Shake = $22, 'response $22');
  TakeStatus;
  Check((Status[0] and $04) <> 0, 'an out-of-range block reports an error');
  Shake($69);

  Section := 'Widget command 11';
  n := IO.HardDisk.Reads;
  Check(Shake = $01, 'start');
  Native([$26, 0, 4, 0, $07, $D0]);
  Check(Shake($AA) = $22, 'a multi-block read answered with $AA');
  Check(IO.HardDisk.Reads = n, 'is dropped: nothing read');
  Check(Shake = $01, 'and the drive takes a new command');
  Shake($AA);

  Section := 'Widget command 12';
  Pattern(a, WIDGET_BLOCKS - 1);
  Check(Shake = $01, 'start');
  Native([$26, 1, 1, $00, $4B, $FF]);          { the last block, 19455 }
  SendBytes(a);
  Check((Shake = $23) and (Shake = $27), 'written');
  TakeStatus;
  Check(Shake = $01, 'start');
  Native([$26, 0, 1, $00, $4B, $FF]);
  Check(Shake = $22, 'read back');
  TakeStatus; TakeBlock(b);
  Check(CompareMem(@a, @b, SizeOf(a)), 'the last block of 10 MB round-trips');
  Shake($69);
  IO.HardDisk.Save;
  Check(FileSize_(Tmp + 'widget.img') = Int64(WIDGET_BLOCKS) * PROFILE_BLOCK, 'the image is 19456 x 532 bytes');
end;

{ ---- image integrity 3-12 ---- }

{ What is written must be in the file, whole, and nothing else changed. }
procedure ImageIntegrity;
var p: TProFile; path, p2: string; a, b: TBlock; i: Integer; ok: Boolean; age: LongInt;
    f, src: TFileStream; card: TParallelCard;
begin
  Section := 'harddisk image integrity 3';
  path := Tmp + 'new.img';
  DeleteFile(path);
  p := TProFile.Create;
  p.Open(path);
  ok := True;
  for i := 0 to High(p.Data) do if p.Data[i] <> 0 then ok := False;
  Check(ok and (Length(p.Data) = PROFILE_BLOCKS * PROFILE_BLOCK), 'a missing image opens as a blank 5 MB drive');
  p.Save;
  Check(not FileExists(path), 'an untouched drive is not saved');
  p.Data[0] := 1; p.Dirty := True;
  p.Save;
  Check(FileExists(path) and (FileSize_(path) = PROFILE_BLOCKS * PROFILE_BLOCK), 'once written, saved whole');
  p.Free;

  Section := 'harddisk image integrity 4';
  age := FileAge(path);
  Sleep(1100);
  p := TProFile.Create;
  p.Open(path);
  p.Save;
  Check(FileAge(path) = age, 'opened and saved without writes: the file is not rewritten');
  Check(not p.Dirty, 'not dirty');
  p.Free;

  Section := 'harddisk image integrity 5';
  f := TFileStream.Create(path, fmCreate);
  try
    Pattern(a, 3);
    f.WriteBuffer(a, SizeOf(a));
    f.WriteBuffer(a, 100);                     { a file cut short mid-block }
  finally
    f.Free;
  end;
  p := TProFile.Create;
  p.Open(path);
  Check(CompareMem(@p.Data[0], @a, SizeOf(a)) and CompareMem(@p.Data[PROFILE_BLOCK], @a, 100) and
        (p.Data[PROFILE_BLOCK + 100] = 0) and (p.Data[High(p.Data)] = 0),
    'a short image loads, the rest zeros');
  p.Free;

  Section := 'harddisk image integrity 6';
  path := Tmp + 'all.img';
  DeleteFile(path);
  p := TProFile.Create;
  p.Open(path);
  for i := 0 to PROFILE_BLOCKS - 1 do
  begin
    Pattern(a, i);
    Move(a, p.Data[i * PROFILE_BLOCK], PROFILE_BLOCK);
  end;
  p.Dirty := True;
  p.Save;
  p.Free;
  p := TProFile.Create;
  p.Open(path);
  ok := True;
  for i := 0 to PROFILE_BLOCKS - 1 do
  begin
    Pattern(a, i);
    if not CompareMem(@a, @p.Data[i * PROFILE_BLOCK], PROFILE_BLOCK) then ok := False;
  end;
  Check(ok, 'every one of the 9728 blocks survives save and reopen');
  p.Free;

  Section := 'harddisk image integrity 7';
  path := Tmp + 'wall.img';
  DeleteFile(path);
  p := TProFile.Create;
  p.MakeWidget;
  p.Open(path);
  for i := 0 to WIDGET_BLOCKS - 1 do
  begin
    Pattern(a, i);
    Move(a, p.Data[i * PROFILE_BLOCK], PROFILE_BLOCK);
  end;
  p.Dirty := True;
  p.Save;
  p.Free;
  p := TProFile.Create;
  p.MakeWidget;
  p.Open(path);
  ok := True;
  for i := 0 to WIDGET_BLOCKS - 1 do
  begin
    Pattern(a, i);
    if not CompareMem(@a, @p.Data[i * PROFILE_BLOCK], PROFILE_BLOCK) then ok := False;
  end;
  Check(ok, 'every one of the Widget''s 19456 blocks too');
  p.Free;

  Section := 'harddisk image integrity 8';
  NewDrive('nb.img');
  for i := 0 to PROFILE_BLOCK - 1 do a[i] := $FF;
  WriteBlk(100, a);
  Check((IO.HardDisk.Data[100 * PROFILE_BLOCK - 1] = 0) and (IO.HardDisk.Data[101 * PROFILE_BLOCK] = 0) and
        (IO.HardDisk.Data[100 * PROFILE_BLOCK] = $FF) and (IO.HardDisk.Data[101 * PROFILE_BLOCK - 1] = $FF),
    'a block write touches neither neighbour');

  Section := 'harddisk image integrity 9';
  Check(Shake = $01, 'start');
  SendBytes([1, 0, 0, 100, 10, 3]);
  Check(Shake = $03, 'write block 100');
  SendBytes([1, 2, 3]);                        { only three bytes of data }
  Check(Shake = $06, 'taken');
  TakeStatus;
  Check((IO.HardDisk.Data[100 * PROFILE_BLOCK + 2] = 3) and (IO.HardDisk.Data[100 * PROFILE_BLOCK + 3] = 0) and
        (IO.HardDisk.Data[101 * PROFILE_BLOCK - 1] = 0), 'a short write fills the rest of the block with zeros');

  Section := 'harddisk image integrity 10';
  path := 'build/office-hd.img';
  if FileExists(path) then
  begin
    p2 := Tmp + 'office-copy.img';
    f := TFileStream.Create(p2, fmCreate);
    try
      src := TFileStream.Create(path, fmOpenRead or fmShareDenyNone);
      try f.CopyFrom(src, 0); finally src.Free; end;
    finally
      f.Free;
    end;
    NewDrive('dummy.img');
    IO.Free;
    IO := TLisaIO.Create;
    IO.AttachHardDisk(p2);
    PortInit;
    Check(ReadBlk(0, b) and (Status[0] = 0), 'the installed Office System ProFile''s block 0 reads');
    Check(CompareMem(@b, @IO.HardDisk.Data[0], PROFILE_BLOCK), 'as stored');
    IO.HardDisk.Dirty := True;
    IO.HardDisk.Save;
    f := TFileStream.Create(path, fmOpenRead or fmShareDenyNone);
    try ok := f.Size = FileSize_(p2); finally f.Free; end;
    Check(ok, 'saved at its own size');
  end
  else WriteLn('note [', Section, ']: no build/office-hd.img (scripts/install-office.sh): skipped');

  Section := 'harddisk image integrity 11';
  { two drives at once: the built-in port and a Dual Parallel Port card,
    each with its own image }
  NewDrive('own.img');
  card := IO.AddParallelCard(1, CARD_ROM);
  card.Attach(0, Tmp + 'card.img');
  DeleteFile(Tmp + 'card.img');
  Pattern(a, 11);
  WriteBlk(7, a);
  Base := $FC0000 + $2001;                     { slot 1, port 0 }
  PortInit;
  Pattern(b, 22);
  Check(WriteBlk(7, b), 'block 7 written on the card''s drive');
  Check(ReadBlk(7, b) and (b[0] = $AA), 'and read back from it');
  Base := $FCD901;
  Check(ReadBlk(7, b) and CompareMem(@a, @b, SizeOf(a)), 'the built-in drive keeps its own block 7');
  IO.HardDisk.Save;
  card.Drive[0].Save;
  Check(FileExists(Tmp + 'own.img') and FileExists(Tmp + 'card.img'), 'each saved to its own file');

  Section := 'harddisk image integrity 12';
  { through the port, save (as lisarun does at power off), then a new
    machine reads it back through the port }
  NewDrive('cycle.img');
  for i := 0 to 9 do
  begin
    Pattern(a, 500 + i);
    WriteBlk(500 + i, a);
  end;
  IO.HardDisk.Save;
  IO.Free;
  IO := TLisaIO.Create;
  IO.AttachHardDisk(Tmp + 'cycle.img');
  PortInit;
  ok := True;
  for i := 0 to 9 do
  begin
    Pattern(a, 500 + i);
    if not (ReadBlk(500 + i, b) and CompareMem(@a, @b, SizeOf(a))) then ok := False;
  end;
  Check(ok, 'ten blocks written, saved, read back by a new machine');
end;

function ReadAll(const Path: string): TBytes;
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

function SameBytes(const A, B: TBytes): Boolean;
begin
  Result := (Length(A) = Length(B)) and ((Length(A) = 0) or CompareMem(@A[0], @B[0], Length(A)));
end;

{ Step 587: DC42 hard disk images, LisaEm's form: read, written back the
  same, block B at sector Deinterleave5(B), with good checksums. }
procedure DC42Images;
var P, Q: TProFile; i: Integer; f: TFileStream; h: array[0..83] of Byte;
    raw: TBytes; same: Boolean; err: string;
begin
  Section := 'DC42 hard disk images';
  P := TProFile.Create;
  P.Open(Tmp + 'new.dc42');
  Check(P.IsDC42, 'a new file named .dc42 is made a DC42 image');
  Check(P.Blank, 'a new drive is blank');
  P.Data[High(P.Data)] := 1;
  Inc(P.Writes);
  Check(not P.Blank, 'a drive written to is not blank');
  for i := 0 to High(P.Data) do P.Data[i] := Byte((i * 7 + i div 532) and $FF);
  P.Dirty := True;
  P.Save;
  f := TFileStream.Create(Tmp + 'new.dc42', fmOpenRead);
  try
    Check(f.Size = 84 + 9728 * 512 + 9728 * 20, Format('84 + 9728 x 532 bytes (%d)', [f.Size]));
    f.ReadBuffer(h, 84);
    Check((h[64] = $00) and (h[65] = $4C) and (h[66] = $00) and (h[67] = $00),
      'data size 9728 x 512 in the header');
    Check((h[82] = 1) and (h[83] = 0), 'the DC42 magic');
    { block 1 is at sector Deinterleave5(1) = 13: its data at 84 + 13 x 512 }
    f.Position := 84 + 13 * 512;
    SetLength(raw, 512);
    f.ReadBuffer(raw[0], 512);
    same := True;
    for i := 0 to 511 do if raw[i] <> P.Data[532 + 20 + i] then same := False;
    Check(same, 'block 1''s data at sector 13, as LisaEm files it');
  finally
    f.Free;
  end;
  Q := TProFile.Create;
  Q.Open(Tmp + 'new.dc42');
  same := True;
  for i := 0 to High(P.Data) do if P.Data[i] <> Q.Data[i] then same := False;
  Check(same, 'read back block for block');
  Q.Dirty := True;
  Q.Path := Tmp + 'again.dc42';
  Q.DC42Name := P.DC42Name;
  Q.Save;
  raw := ReadAll(Tmp + 'new.dc42');
  Check(SameBytes(raw, ReadAll(Tmp + 'again.dc42')), 'saved again: the same file');
  Q.Free;
  { a 5 MB image does not go in a 10 MB Widget }
  Q := TProFile.Create;
  Q.MakeWidget;
  err := '';
  try
    Q.Open(Tmp + 'new.dc42');
  except
    on E: EProFileImage do err := E.Message;
  end;
  Check(Pos('9728 blocks; this drive has 19456', err) > 0, 'a DC42 image of another size is refused: ' + err);
  Q.Free;
  { a raw image stays raw }
  P.Path := Tmp + 'raw.img';
  P.DC42Name := '';
  P.Dirty := True;
  P.Save;
  Check(Length(ReadAll(Tmp + 'raw.img')) = 9728 * 532, 'a raw image is saved raw');
  P.Free;
end;

begin
  Tmp := IncludeTrailingPathDelimiter(GetTempDir) + 'hdtest-' + IntToStr(GetProcessID) + '/';
  ForceDirectories(Tmp);
  IO := nil;
  ProFileCommands;
  WidgetCommands;
  ImageIntegrity;
  DC42Images;
  IO.Free;
  if Failures = 0 then WriteLn(Format('hdtest: all %d checks passed', [Checks]))
  else
  begin
    WriteLn(Format('hdtest: %d of %d checks failed', [Failures, Checks]));
    Halt(1);
  end;
end.
