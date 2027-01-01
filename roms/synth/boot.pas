{ boot.pas - the replacement boot ROM's start-up logic: what the screen
  says, which device to start up from, the hand-off, and the screens for
  an unexpected exception and the monitor entry (docs/synthetic-roms.md
  section 3, stage 2).

  Runs once RAM is tested and mapped (rom.s), on the ROM's own stack, with
  every interrupt masked. It calls the assembly helpers in rom.s and
  disk.s with Free Pascal's register convention, and keeps no variables
  of its own outside its stack frames: the image has no data segment
  that can be written.

  Device numbers ($1B3, prom_bootdev) [spec section 6]: on a Lisa 2, 1
  is the floppy and the hard disk on the parallel port (the 2/5's ProFile,
  the 2/10's Widget) is 0 or 2, as parameter memory's start-up device
  calls it, 2 when parameter memory is not valid; on a Lisa 1, 0 and 1
  are the upper and lower Twiggy drives and 2 the ProFile.

  Choice of device: Apple-1, -2 or -3 held at power-on; else the device
  lisarun forces through the boot ROM's own bytes of parameter memory
  (BootChoice); else, on a Lisa 2, parameter memory's start-up device
  (PramDevice); then a floppy
  disk if one is in a drive (the Lisa 1's upper drive first), then the
  hard disk. A device whose block 0 does not carry the boot id $AAAA in
  its header or tag is passed over.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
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
  PInt = ^SmallInt;
  PLong = ^LongWord;

{ The helpers in rom.s, disk.s and test.s. }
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
function CopsByte: LongInt; external name 'cops_byte';
function SlotId(Slot: LongInt): LongInt; external name 'slot_id';
procedure CardStart(Slot: LongInt); external name 'card_start';
procedure Beep; external name 'j_beep';
function SelfTest: LongInt; external name 'self_test';
procedure CopsCommand(Value: LongInt); external name 'cops_command';
procedure XorPointer(X, Y: LongInt); external name 'xor_pointer';

const
  PROM_REALSIZE = $2A8;
  PROM_SYSTYPE = $2AF;
  PROM_IOROM = $2A1;    { the I/O ROM's id, as check-models.sh reads it }
  V_RAMERR = $240;
  V_KEYS = $246;        { bit 0: Apple down; bit 1: the next byte is a keyboard id }
  V_PICK = $247;        { a device kind picked with the keys or mouse, 0 none }
  V_MX = $486;          { the pointer's place, where ROM H has it: lisarun's
                          window reads it there (osmouse.pas). $FFFF outside
                          the menu, as this RAM is left at the hand-off }
  V_MY = $488;
  V_MPACK = $28A;       { mouse bytes still to come: 2 dx, 1 dy }
  MOUSE_ON = $7C;       { COPS: report the mouse, every 16 ms }
  MOUSE_OFF = $70;
  POWER_OFF = $21;      { COPS: turn the power off, the clock kept running }
  {$ifdef XL} SCREEN_W = 608; SCREEN_H = 431;
  {$else} SCREEN_W = 720; SCREEN_H = 364; {$endif}
  ARROW = 16;           { the pointer's size }
  HDR_HD = $1FFEC;
  HDR_FD = $1FFF4;
  BOOTBLOCK = $20000;
  BOOT_ID = $AAAA;
  CARD_ID = $E002;     { the Dual Parallel Port card [spec section 8] }
  { text rows of the start-up screen }
  ROW_TITLE = 2;
  ROW_INFO = 4;
  ROW_STATUS = 8;
  ROW_NOTE = 10;
  ROW_MENU = 13;
  LISTEN = 60000;       { polls of the keyboard before starting up }
  MENU_STEP = 2;        { rows from one device to the next }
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
  { The digits are found by repeated subtraction, from the highest power of
    ten down. }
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
    { Leading zeros are left out, but not the only zero. }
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
  { From the last digit back to the first. }
  for i := Digits downto 1 do
  begin
    n := V and 15;
    if n < 10 then buf[i] := Chr(Ord('0') + n) else buf[i] := Chr(Ord('A') + n - 10);
    V := V shr 4;
  end;
  buf[Digits + 1] := #0;
  TextAt(Row, Col, @buf[0]);
end;

{ Blanks over the whole row; a character past the edge is not drawn. }
procedure ClearRow(Row: LongInt);
begin
  TextAt(Row, 0, '                                                                           ');
end;

{ The top of the screen: the model, the memory and what is wrong with either. }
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
    {$ifdef XL}
    TextAt(ROW_INFO, COL, 'Macintosh XL');
    {$else}
    TextAt(ROW_INFO, COL, 'Lisa 2/10');
    {$endif}
  end;
  { Bytes to K. }
  kb := PLong(PROM_REALSIZE)^ shr 10;
  TextAt(ROW_INFO, COL + 14, 'memory');
  DecAt(ROW_INFO, COL + 21, kb);
  TextAt(ROW_INFO, COL + 26, 'K');
  if PLong(V_RAMERR)^ <> 0 then
  begin
    TextAt(ROW_INFO + 1, COL, 'Memory error at');
    HexAt(ROW_INFO + 1, COL + 16, PLong(V_RAMERR)^ - 1, 6);
  end;
  if PramSum <> 0 then
    TextAt(ROW_INFO + 2, COL, 'Parameter memory is not valid; using the defaults.');
end;

{ What the self-test (test.s) found wrong, one word a part. }
procedure ShowTests(Failed: LongInt);
const NAMES: array[0..6] of PChar = ('MMU', 'ROM', 'keyboard', 'parallel',
        'floppy', 'serial', 'retrace');
var i, c: LongInt; p: PChar;
begin
  TextAt(ROW_NOTE, COL, 'Self-test failed:');
  c := COL + 18;
  { Name each part whose bit is set, one after the other. }
  for i := 0 to 6 do
    if (Failed and (1 shl i)) <> 0 then
    begin
      p := NAMES[i];
      TextAt(ROW_NOTE, c, p);
      while p^ <> #0 do begin Inc(p); Inc(c); end;
      Inc(c);
    end;
end;

{ Block 0 of the hard disk: its header to $1FFEC, its data to $20000. }
{ If all goes well Handoff does not come back; otherwise the reason is shown
  and the caller goes on to the next device. }
procedure TryHardDisk(Device: LongInt);
var err: LongInt;
begin
  ClearRow(ROW_STATUS);
  TextAt(ROW_STATUS, COL, 'Starting up from the hard disk...');
  err := ReadHd(0, Pointer(HDR_HD), Pointer(BOOTBLOCK));
  if err = 0 then
  begin
    { The boot id is in the header's file id word. }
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
  { The drive byte is the code's highest byte, $80 for the lower drive. }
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

{ The keyboard. Key codes are drrr nnnn, d set when the key goes down
  [hardware manual; cops.pas]; $80 starts a reset code whose next byte is
  the keyboard's id. Apple is $7F; the keys 1, 2, 3 are $74, $71, $72
  (the Final US layout, scripts/lisa-type.py). Apple-1 picks the Lisa 1's
  upper drive or a Lisa 2's hard disk, Apple-2 the floppy (the Sony drive,
  the Lisa 1's lower drive), Apple-3 the hard disk on the parallel port;
  so do the keys 1, 2, 3 alone in the start-up menu, and a click on a
  device's row there (Plain: the menu is up). The mouse sends $00, dx, dy;
  its button is key $06. }
function Limit(V, Max: LongInt): LongInt;
begin
  { Keeps V between 0 and Max. }
  if V < 0 then V := 0;
  if V > Max then V := Max;
  Result := V;
end;

{ Drawing the pointer a second time takes it away; then it is drawn at its new
  place. }
procedure MovePointer(Dx, Dy: LongInt);
begin
  XorPointer(PInt(V_MX)^, PInt(V_MY)^);
  PInt(V_MX)^ := Limit(PInt(V_MX)^ + Dx, SCREEN_W - ARROW);
  PInt(V_MY)^ := Limit(PInt(V_MY)^ + Dy, SCREEN_H - ARROW);
  XorPointer(PInt(V_MX)^, PInt(V_MY)^);
end;

{ The device kind of the menu row the pointer is on, 0 none. }
function PointedAt(Sys: Byte): Byte;
var y: LongInt; r: LongInt;
begin
  Result := 0;
  { Rows of the menu are MENU_STEP text rows of 10 lines apart. }
  y := PInt(V_MY)^ - (ROW_MENU * 10 - 5);
  r := 0;
  while y >= MENU_STEP * 10 do begin Dec(y, MENU_STEP * 10); Inc(r); end;
  if y < 0 then Exit;
  if Sys <> 0 then Inc(r);
  case r of
    0: Result := 3;
    1: Result := 1;
    2: Result := 2;
  end;
end;

{ Takes every byte the COPS has. The state between bytes is in V_KEYS and
  V_MPACK, since a message may come in parts. }
procedure TakeKeys(Sys: Byte; Plain: Boolean);
var b: LongInt; k, code, n: Byte;
begin
  repeat
    b := CopsByte;
    if b < 0 then Exit;
    k := PByte(V_KEYS)^;
    if PByte(V_MPACK)^ = 2 then
    begin
      PByte(V_MPACK)^ := 1;
      if Plain then MovePointer(ShortInt(b), 0);
    end
    else if PByte(V_MPACK)^ = 1 then
    begin
      PByte(V_MPACK)^ := 0;
      if Plain then MovePointer(0, ShortInt(b));
    end
    else if (k and 2) <> 0 then
    begin
      PByte(V_KEYS)^ := k and not 2;         { the keyboard id: passed over }
      { the power button, in the menu: turn the Lisa off }
      if Plain and (b = $FB) then CopsCommand(POWER_OFF);
    end
    else if b = $80 then
      PByte(V_KEYS)^ := k or 2
    else if b = 0 then
      PByte(V_MPACK)^ := 2
    else if b = $86 then                     { the mouse button down }
    begin
      n := 0;
      if Plain then n := PointedAt(Sys);
      if n <> 0 then PByte(V_PICK)^ := n;
    end
    else
    begin
      { Without the up/down bit it is the key itself. }
      code := b and $7F;
      if code = $7F then
      begin
        if b >= $80 then PByte(V_KEYS)^ := k or 1 else PByte(V_KEYS)^ := k and not 1;
      end
      else if (b >= $80) and (((k and 1) <> 0) or Plain) then
      begin
        { The keys 1, 2 and 3, and which device each stands for on this model. }
        case code of
          $74: n := 1; $71: n := 2; $72: n := 3;
        else n := 0;
        end;
        case n of
          1: if Sys = 0 then PByte(V_PICK)^ := 3 else PByte(V_PICK)^ := 2;
          2: PByte(V_PICK)^ := 1;
          3: PByte(V_PICK)^ := 2;
        end;
      end;
    end;
  until False;
end;

{ The start-up choice in the boot ROM's own bytes of parameter memory
  (6504 $B0-$B2 at $FCC161, $FCC163, $FCC165): 'S', the choice, its
  complement; 1 a floppy (the Sony drive, the Lisa 1's lower drive), 2
  the hard disk, 3 the Lisa 1's upper drive. Anything else: no choice.
  lisarun writes it to force a device; it lasts while the battery does. }
function BootChoice: Byte;
var c: Byte;
begin
  Result := 0;
  { All three bytes must agree. }
  if PByte($FCC161)^ <> Ord('S') then Exit;
  c := PByte($FCC163)^;
  if (PByte($FCC165)^ xor c) <> $FF then Exit;
  if c in [1..3] then Result := c;
end;

{ Parameter memory's start-up device [spec section 6]: the high nibble of
  its byte 4 ($FCC189) when its checksum is good: 0 the hard disk, 1 the
  floppy, 2 the ProFile on the parallel port; the rest name slots. -1
  when the checksum is bad. }
function PramDevice: LongInt;
begin
  if PramSum <> 0 then Result := -1
  { Byte 4 of the 64; the bytes are on odd addresses. }
  else Result := PByte($FCC189)^ shr 4;
end;

{ The number $1B3 gets for the hard disk on the parallel port: what
  parameter memory calls it (0 or 2), else 2 [spec section 6: Xenix needs
  2, which a run-down parameter memory gives]. }
function HdNumber: LongInt;
var d: LongInt;
begin
  d := PramDevice;
  if (d = 0) or (d = 2) then Result := d else Result := 2;
end;

{ Try one kind of device (as BootChoice numbers it) if it is there. }
procedure TryDevice(Kind, Sys: Byte);
begin
  case Kind of
    1: if FdInserted(1) <> 0 then TryFloppy(1, 1);
    2: if HdAttached <> 0 then
         if Sys = 0 then TryHardDisk(2) else TryHardDisk(HdNumber);
    3: if (Sys = 0) and (FdInserted(0) <> 0) then TryFloppy(0, 0);
  end;
end;

{ The start-up menu: the devices there are, and the keys that pick
  them. Waits for a key, a click or a disk, then tries what was picked. }
procedure Menu(Sys: Byte);
var row, x, y, seen0, seen1: LongInt; pick: Byte;
begin
  { Where the pointer starts, in the middle and beside the heading. }
  x := SCREEN_W div 2;
  y := ROW_STATUS * 10;
  repeat
    ClearRow(ROW_STATUS);
    { Draw the devices this model has. }
    TextAt(ROW_STATUS, COL, 'Start up from:');
    for row := ROW_MENU to ROW_MENU + 2 * MENU_STEP do ClearRow(row);
    row := ROW_MENU;
    if Sys = 0 then
    begin
      TextAt(row, COL + 2, 'Apple-1   the upper floppy drive');
      if FdInserted(0) = 0 then TextAt(row, COL + 36, '(empty)');
      Inc(row, MENU_STEP);
      TextAt(row, COL + 2, 'Apple-2   the lower floppy drive');
      if FdInserted(1) = 0 then TextAt(row, COL + 36, '(empty)');
      Inc(row, MENU_STEP);
    end
    else
    begin
      TextAt(row, COL + 2, 'Apple-2   the floppy drive');
      if FdInserted(1) = 0 then TextAt(row, COL + 36, '(empty)');
      Inc(row, MENU_STEP);
    end;
    TextAt(row, COL + 2, 'Apple-3   the hard disk');
    if HdAttached = 0 then TextAt(row, COL + 36, '(none)');
    { Remember the drives, to notice a disk put in. }
    seen0 := FdInserted(0);
    seen1 := FdInserted(1);
    PByte(V_PICK)^ := 0;
    TextAt(ROW_MENU + 4 * MENU_STEP, COL, 'Press the keys, click a line or insert a disk.');
    { Show the pointer, and ask the COPS for the mouse's motion. }
    PInt(V_MX)^ := x;
    PInt(V_MY)^ := y;
    XorPointer(x, y);
    CopsCommand(MOUSE_ON);
    repeat
      TakeKeys(Sys, True);
      pick := PByte(V_PICK)^;
    until (pick <> 0) or (FdInserted(0) <> seen0) or (FdInserted(1) <> seen1);
    PByte(V_PICK)^ := 0;
    { Take the pointer away; its place is kept for the next time round. }
    CopsCommand(MOUSE_OFF);
    XorPointer(PInt(V_MX)^, PInt(V_MY)^);
    x := PInt(V_MX)^;
    y := PInt(V_MY)^;
    PInt(V_MX)^ := -1;
    PInt(V_MY)^ := -1;
    { A key or a click chose a device; otherwise a disk was put in, and that
      drive is tried. }
    if pick <> 0 then TryDevice(pick, Sys)
    else if (Sys = 0) and (FdInserted(0) <> seen0) then TryDevice(3, Sys)
    else TryDevice(1, Sys);
  until False;
end;

procedure RomMain;
var sys, choice: Byte; i, failed: LongInt;
begin
  { Low memory first: the OS reads the system type from there. }
  sys := SystemType;
  PByte(PROM_SYSTYPE)^ := sys;
  PByte(PROM_IOROM)^ := IoRomId;
  PByte(V_KEYS)^ := 0;
  PByte(V_PICK)^ := 0;
  PByte(V_MPACK)^ := 0;
  Banner;
  { a part that failed: say so and wait in the menu, not start up }
  failed := SelfTest;
  if failed <> 0 then ShowTests(failed);
  if (failed <> 0) or (PLong(V_RAMERR)^ <> 0) then
  begin
    Beep;
    Menu(sys);
  end;
  { the start-up code of each Dual Parallel Port card (id $E002) }
  for i := 0 to 2 do
    if SlotId(i) = CARD_ID then CardStart(i);
  { a moment for the keys held at power-on }
  for i := 1 to LISTEN do TakeKeys(sys, False);
  choice := PByte(V_PICK)^;
  if choice = 0 then choice := BootChoice;
  if (choice = 0) and (sys <> 0) then
    case PramDevice of
      0, 2: choice := 2;
      1: choice := 1;
    end;
  if choice <> 0 then TryDevice(choice, sys);
  { then the others: the floppies, the upper drive first, the hard disk }
  if choice <> 3 then TryDevice(3, sys);
  if choice <> 1 then TryDevice(1, sys);
  { Nothing could be started: let the person choose. }
  if choice <> 2 then TryDevice(2, sys);
  Menu(sys);
end;

{ Called from exc_any in rom.s. }
procedure RomException(Vector, Address: LongInt; PC: Pointer);
begin
  ClearRow(ROW_NOTE);
  ClearRow(ROW_NOTE + 1);
  Beep;
  TextAt(ROW_NOTE, COL, 'The start-up program stopped with exception');
  DecAt(ROW_NOTE, COL + 44, Vector);
  TextAt(ROW_NOTE + 1, COL, 'at');
  HexAt(ROW_NOTE + 1, COL + 3, LongWord(PC), 6);
  if (Vector = 2) or (Vector = 3) then
  begin
    TextAt(ROW_NOTE + 1, COL + 11, 'address');
    HexAt(ROW_NOTE + 1, COL + 19, Address, 6);
  end;
  Menu(PByte(PROM_SYSTYPE)^);
end;

{ Called for $FE0084, with the caller's message. }
procedure RomMonitor(Msg: PChar);
begin
  ClearRow(ROW_NOTE);
  ClearRow(ROW_NOTE + 1);
  Beep;
  TextAt(ROW_NOTE, COL, 'The system stopped.');
  if Msg <> nil then TextAt(ROW_NOTE + 1, COL, Msg);
  Menu(PByte(PROM_SYSTYPE)^);
end;

end.
