{ boot.pas - the replacement boot ROM's start-up logic: what the screen
  says, which device to start up from, the hand-off, and the screens for
  an unexpected exception and the monitor entry (docs/synthetic-roms.md
  section 3, stage 2).

  Runs once RAM is tested and mapped (rom.s), on the ROM's own stack, with
  every interrupt masked. It calls the assembly helpers in rom.s and
  disk.s with Free Pascal's register convention, and keeps no variables
  of its own outside its stack frames: the image has no data segment
  that can be written.

  Device numbers ($1B3, prom_bootdev) [spec section 6, the census]: on a
  Lisa 2, 1 is the Sony drive, 0 the built-in Widget (the 2/10 and the
  Macintosh XL), 2 the ProFile on the parallel port (the 2/5); on a Lisa
  1, 0 and 1 are the upper and lower Twiggy drives and 2 the ProFile.

  Choice of device, stage 2 (no keys or menu yet): a floppy disk if one is
  in a drive (the Lisa 1's upper drive first), else the hard disk. A
  device whose block 0 does not carry the boot id $AAAA in its header is
  passed over.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit boot;

{$mode objfpc}{$H-}{$R-}{$Q-}

interface

procedure RomMain; public name 'rom_main';
procedure RomException(Vector, Address: LongInt; PC: Pointer); public name 'rom_exception';
procedure RomMonitor(Msg: PChar); public name 'rom_monitor';

implementation

type
  PByte = ^Byte;
  PWord = ^Word;
  PLong = ^LongWord;

procedure TextAt(Row, Col: LongInt; S: PChar); external name 'text_at';
procedure ClearScreen; external name 'clear_screen';
function HdAttached: LongInt; external name 'hd_attached';
function FdInserted(Drive: LongInt): LongInt; external name 'fd_inserted';
function IoRomId: LongInt; external name 'io_rom_id';
function ReadHd(Block: LongInt; Header, Data: Pointer): LongInt; external name 'read_hd';
function ReadFd(Code: LongInt; Tag, Data: Pointer): LongInt; external name 'read_fd';
function PramSum: LongInt; external name 'pram_sum';
procedure Handoff(Device, Floppy: LongInt); external name 'handoff';
procedure HaltRom; external name 'halt';

const
  PROM_REALSIZE = $2A8;
  PROM_SYSTYPE = $2AF;
  V_RAMERR = $240;
  HDR_HD = $1FFEC;
  HDR_FD = $1FFF4;
  BOOTBLOCK = $20000;
  BOOT_ID = $AAAA;
  { text rows of the start-up screen }
  ROW_TITLE = 2;
  ROW_INFO = 4;
  ROW_STATUS = 8;
  ROW_NOTE = 10;
  COL = 4;

{ Lisa 1 board: the controller ROM's id is positive. A Lisa 2/5 board has
  bit 5 set (its VIAs on the slow clock); the 2/10 and the Macintosh XL
  not [hardware notes section 7a, the OS's adr_machinfo]. }
function SystemType: Byte;
var id: LongInt;
begin
  id := IoRomId;
  if id < $80 then Result := 0
  else if (id and $20) <> 0 then Result := 1
  else Result := 3;
end;

{ A number, in decimal or hexadecimal, put on the screen. }
procedure DecAt(Row, Col: LongInt; V: LongWord);
var buf: array[0..11] of Char; i, d: Integer; p: LongWord; started: Boolean;
begin
  i := 0;
  started := False;
  p := 1000000000;
  while p > 0 do
  begin
    d := 0;
    while V >= p do
    begin
      V := V - p;
      Inc(d);
    end;
    if (d <> 0) or started or (p = 1) then
    begin
      buf[i] := Chr(Ord('0') + d);
      Inc(i);
      started := True;
    end;
    { p div 10, without a division }
    case p of
      1000000000: p := 100000000; 100000000: p := 10000000;
      10000000: p := 1000000; 1000000: p := 100000; 100000: p := 10000;
      10000: p := 1000; 1000: p := 100; 100: p := 10; 10: p := 1;
    else p := 0;
    end;
  end;
  buf[i] := #0;
  TextAt(Row, Col, @buf[0]);
end;

procedure HexAt(Row, Col: LongInt; V: LongWord; Digits: Integer);
var buf: array[0..9] of Char; i, n: Integer;
begin
  buf[0] := '$';
  for i := Digits downto 1 do
  begin
    n := V and 15;
    if n < 10 then buf[i] := Chr(Ord('0') + n) else buf[i] := Chr(Ord('A') + n - 10);
    V := V shr 4;
  end;
  buf[Digits + 1] := #0;
  TextAt(Row, Col, @buf[0]);
end;

procedure ClearRow(Row: LongInt);
begin
  TextAt(Row, 0, '                                                                           ');
end;

procedure Banner;
var sys: Byte; kb: LongWord;
begin
  ClearScreen;
  TextAt(ROW_TITLE, COL, 'Lisa start-up  (independently written ROM S)');
  sys := SystemType;
  case sys of
    0: TextAt(ROW_INFO, COL, 'Lisa 1');
    1: TextAt(ROW_INFO, COL, 'Lisa 2/5');
  else
    TextAt(ROW_INFO, COL, 'Lisa 2/10');
  end;
  kb := PLong(PROM_REALSIZE)^ shr 10;
  TextAt(ROW_INFO, COL + 12, 'memory');
  DecAt(ROW_INFO, COL + 19, kb);
  TextAt(ROW_INFO, COL + 24, 'K');
  if PLong(V_RAMERR)^ <> 0 then
  begin
    TextAt(ROW_INFO + 1, COL, 'Memory error at');
    HexAt(ROW_INFO + 1, COL + 16, PLong(V_RAMERR)^ - 1, 6);
  end;
  if PramSum <> 0 then
    TextAt(ROW_INFO + 2, COL, 'Parameter memory is not valid; using the defaults.');
end;

{ Block 0 of the hard disk: its header to $1FFEC, its data to $20000. }
procedure TryHardDisk(Device: LongInt);
var err: LongInt;
begin
  ClearRow(ROW_STATUS);
  TextAt(ROW_STATUS, COL, 'Starting up from the hard disk...');
  err := ReadHd(0, Pointer(HDR_HD), Pointer(BOOTBLOCK));
  if err = 0 then
  begin
    if PWord(HDR_HD + 4)^ = BOOT_ID then Handoff(Device, 0);
    ClearRow(ROW_NOTE);
    TextAt(ROW_NOTE, COL, 'The hard disk has no start-up program.');
  end
  else
  begin
    ClearRow(ROW_NOTE);
    TextAt(ROW_NOTE, COL, 'The hard disk could not be read: error');
    DecAt(ROW_NOTE, COL + 39, err);
  end;
end;

{ Side 0, track 0, sector 0 of a floppy: its tag to $1FFF4, its data to
  $20000. Drive 0 is the Lisa 1's upper drive, 1 the lower or the Sony. }
procedure TryFloppy(Drive, Device: LongInt);
var err, code: LongInt;
begin
  ClearRow(ROW_STATUS);
  TextAt(ROW_STATUS, COL, 'Starting up from the floppy disk...');
  if Drive = 0 then code := 0 else code := LongInt($80000000);
  err := ReadFd(code, Pointer(HDR_FD), Pointer(BOOTBLOCK));
  if err = 0 then
  begin
    if PWord(HDR_FD + 4)^ = BOOT_ID then Handoff(Device, 1);
    ClearRow(ROW_NOTE);
    TextAt(ROW_NOTE, COL, 'The floppy disk has no start-up program.');
  end
  else
  begin
    ClearRow(ROW_NOTE);
    TextAt(ROW_NOTE, COL, 'The floppy disk could not be read: error');
    DecAt(ROW_NOTE, COL + 40, err);
  end;
end;

procedure RomMain;
var sys: Byte; seen0, seen1: LongInt;
begin
  sys := SystemType;
  PByte(PROM_SYSTYPE)^ := sys;
  Banner;
  repeat
    if sys = 0 then
    begin
      if FdInserted(0) <> 0 then TryFloppy(0, 0);
      if FdInserted(1) <> 0 then TryFloppy(1, 1);
      if HdAttached <> 0 then TryHardDisk(2);
    end
    else
    begin
      if FdInserted(1) <> 0 then TryFloppy(1, 1);
      if HdAttached <> 0 then
        if sys = 1 then TryHardDisk(2) else TryHardDisk(0);
    end;
    ClearRow(ROW_STATUS);
    TextAt(ROW_STATUS, COL, 'Insert a start-up disk.');
    { wait for a disk to go in }
    seen0 := FdInserted(0);
    seen1 := FdInserted(1);
    while (FdInserted(0) = seen0) and (FdInserted(1) = seen1) do ;
  until False;
end;

procedure RomException(Vector, Address: LongInt; PC: Pointer);
begin
  ClearRow(ROW_STATUS);
  ClearRow(ROW_NOTE);
  TextAt(ROW_STATUS, COL, 'The start-up program stopped with exception');
  DecAt(ROW_STATUS, COL + 44, Vector);
  TextAt(ROW_NOTE, COL, 'at');
  HexAt(ROW_NOTE, COL + 3, LongWord(PC), 6);
  if (Vector = 2) or (Vector = 3) then
  begin
    TextAt(ROW_NOTE, COL + 11, 'address');
    HexAt(ROW_NOTE, COL + 19, Address, 6);
  end;
  HaltRom;
end;

procedure RomMonitor(Msg: PChar);
begin
  ClearRow(ROW_STATUS);
  ClearRow(ROW_NOTE);
  TextAt(ROW_STATUS, COL, 'The system stopped.');
  if Msg <> nil then TextAt(ROW_NOTE, COL, Msg);
  HaltRom;
end;

end.
