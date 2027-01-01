{ fdctest - checks the floppy controller (floppyctl.pas) through its shared
  RAM, the way the 68000 drives it: commands written at $FCC001 + 2n, the go
  byte polled, IST read at $FCC05F, sector data at $FCC401.

  Uses a raw 400K image with tags, written to a temporary file, in which
  every byte of block b is (b + offset) mod 256 and every tag byte is b.
  Then the Lisa 1 controller (two Twiggy drives) with two raw Twiggy
  images: byte i of block b is (b + i + k) mod 256 (k = 0 for the upper
  drive's disk, 7 for the lower's), and the tag holds b (high, low).

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program fdctest;

{$mode objfpc}{$H+}

uses SysUtils, Classes, sonydisk, floppyctl;

var
  F: TFloppyController;
  Img: TSonyImage;
  Failures: Integer = 0;

{ Reports a check that failed. }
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
  for i := 1 to 2000000 do
  begin
    if F.Fdir then Exit(True);
    F.Tick;
  end;
  Result := False;
end;

{ Sets up and starts a disk command on the Sony drive. }
procedure Rwts(Cmd, Side, Sector, Track: Byte);
begin
  Poke(IOB_COMMAND, Cmd);
  Poke(IOB_DRIVE, $80);
  Poke(IOB_SIDE, Side);
  Poke(IOB_SECTOR, Sector);
  Poke(IOB_TRACK, Track);
  Go($81);
end;

{ Clears every interrupt bit, as the OS does after each command. }
procedure ClearIst;
begin
  Poke(IOB_COMMAND, $FF);
  Go($85);
end;

{ The test disk: a known pattern in every block. }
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

{ The same as Rwts with the drive given. }
procedure RwtsD(Cmd, Drive, Side, Sector, Track: Byte);
begin
  Poke(IOB_COMMAND, Cmd);
  Poke(IOB_DRIVE, Drive);
  Poke(IOB_SIDE, Side);
  Poke(IOB_SECTOR, Sector);
  Poke(IOB_TRACK, Track);
  Go($81);
end;

{ A raw Twiggy image: 1702 blocks of data, then their tags. }
function MakeTwiggyImage(K: Integer): string;
var s: TFileStream; buf: array of Byte; b, i: Integer;
begin
  Result := GetTempFileName('', 'fdctwig');
  SetLength(buf, 891848);
  for b := 0 to TWIGGY_BLOCKS - 1 do
  begin
    for i := 0 to 511 do buf[b * 512 + i] := Byte(b + i + K);
    buf[871424 + b * 12 + 4] := Byte(b shr 8);
    buf[871424 + b * 12 + 5] := Byte(b);
  end;
  s := TFileStream.Create(Result, fmCreate);
  try
    s.WriteBuffer(buf[0], Length(buf));
  finally
    s.Free;
  end;
end;

{ True when the data buffer holds block B of the image made with K. }
function HasBlock(B, K: Integer): Boolean;
var i: Integer;
begin
  Result := (Peek(BUF_TAG + 4) = Byte(B shr 8)) and (Peek(BUF_TAG + 5) = Byte(B));
  for i := 0 to 511 do
    if Peek(BUF_DATA + i) <> Byte(B + i + K) then Result := False;
end;

{ A DC42 header with fewer tag bytes than the disk has blocks (here one
  block's 12 for 800): blocks past the tags read zero tags and a write
  there leaves the tag array alone, where it used to read and write past
  its end. }
procedure ShortTagTests;
var b: array of Byte; f: TFileStream; img: TSonyImage; path: string;
    buf: array[0..511] of Byte; tag, tag2: array[0..11] of Byte; i: Integer;
begin
  path := GetTempFileName('', 'shorttag');
  SetLength(b, 84 + 409600 + 12);
  FillChar(b[0], Length(b), 0);
  b[66] := $40; b[67] := $00; b[65] := $06;     { data 409600 = $00064000 }
  b[71] := 12;                                  { tags 12 }
  b[82] := 1;
  for i := 0 to 11 do b[84 + 409600 + i] := $A0 + i;
  f := TFileStream.Create(path, fmCreate);
  f.WriteBuffer(b[0], Length(b));
  f.Free;
  img := TSonyImage.LoadFromFile(path);
  try
    Check(Length(img.Tags) = 12, 'short tags: 12 tag bytes kept');
    img.ReadTag(0, tag);
    Check(tag[0] = $A0, 'short tags: block 0 has its tag');
    FillChar(tag, SizeOf(tag), $55);
    img.ReadTag(799, tag);
    Check(tag[0] = 0, 'short tags: block 799 reads a zero tag');
    FillChar(buf, SizeOf(buf), $77);
    FillChar(tag2, SizeOf(tag2), $EE);
    Check(img.WriteBlock(799, buf, tag2), 'short tags: block 799 written');
    Check((Length(img.Tags) = 12) and (img.Tags[11] = $AB), 'short tags: tag array untouched');
  finally
    img.Free;
    DeleteFile(path);
  end;
end;

{ The double-sided 800K drive with a raw 800K image (no tags) in the Mac's
  order: byte i of image block b is (b + i) mod 256. }
procedure DoubleSidedTests;
var path: string; s: TFileStream; buf: array of Byte; b, i: Integer;
    img800: TSonyImage; ok: Boolean;

  function Holds(B: Integer): Boolean;
  var j: Integer;
  begin
    Result := True;
    for j := 0 to 511 do
      if Peek(BUF_DATA + j) <> Byte(B + j) then Result := False;
  end;

begin
  { the Mac's block order: each cylinder's side 0, then its side 1 }
  Check(AddressToBlock(0, 0, 11, 2) = 11, '800K: side 0 track 0 sector 11');
  Check(AddressToBlock(1, 0, 0, 2) = 12, '800K: side 1 track 0 follows side 0');
  Check(AddressToBlock(0, 1, 0, 2) = 24, '800K: track 1 at block 24');
  Check(AddressToBlock(0, 16, 0, 2) = 384, '800K: track 16 at block 384');
  Check(AddressToBlock(1, 79, 7, 2) = 1599, '800K: last block');
  Check(AddressToBlock(0, 1, 0, 1) = 12, '400K: track 1 at block 12');
  Check(AddressToBlock(1, 0, 0, 1) = -1, '400K: no side 1');

  path := GetTempFileName('', 'fdc800');
  SetLength(buf, 819200);
  for b := 0 to 1599 do
    for i := 0 to 511 do buf[b * 512 + i] := Byte(b + i);
  s := TFileStream.Create(path, fmCreate);
  try
    s.WriteBuffer(buf[0], Length(buf));
  finally
    s.Free;
  end;
  img800 := TSonyImage.LoadFromFile(path);
  F := TFloppyController.Create;
  try
    Check(img800.Sides = 2, '800K image has two sides');
    F.DoubleSided := True;
    F.Reset;
    Check(Peek(IOB_NOSIDES) = 2, 'double-sided drive: NoSides 2');
    F.InsertDisk(img800);
    Poke(IOB_COMMAND, $80);
    Go($86);
    { side 1, track 2, sector 5: 2 * 24 + 12 + 5 = block 65 }
    Rwts(0, 1, 5, 2);
    Check(Peek(IOB_ERRSTAT) = 0, 'side 1 read accepted');
    Check(WaitFdir and (Peek(IOB_ERRSTAT) = 0), 'side 1 read done');
    Check(Holds(65), 'side 1 track 2 sector 5 is block 65');
    ClearIst;
    { write side 1 track 79 sector 7 (the last block), read it back }
    for i := 0 to 511 do Poke(BUF_DATA + i, Byte(i xor $C3));
    Rwts(1, 1, 7, 79);
    Check(WaitFdir and (Peek(IOB_ERRSTAT) = 0), 'side 1 write done');
    ClearIst;
    ok := True;
    for i := 0 to 511 do
      if img800.Data[1599 * 512 + i] <> Byte(i xor $C3) then ok := False;
    Check(ok, 'side 1 write lands in the last block');
  finally
    F.Free;
    img800.Free;
    DeleteFile(path);
  end;
end;

{ Go byte $84 (Call) with code in the controller's RAM: the routine
  MacWorks XL 3.0 puts at $0200 to ask whether the disk is locked (JSR to
  ROM 88's ReadWp at $1302), then a few instructions of the 6504 core. }
{ --floppy-timing drive (Timing): a command takes the drive's time. }
procedure DriveTimingTests;
var path: string; im: TSonyImage; t0, first, inOrder, again: QWord; s: Integer;

  function TimedRead(Sector, Track: Byte): QWord;
  var start: QWord;
  begin
    start := F.Ticks;
    Rwts(0, 0, Sector, Track);
    Check(WaitFdir, Format('timed read of track %d sector %d', [Track, Sector]));
    Result := F.Ticks - start;
    ClearIst;
  end;

begin
  path := MakeImage;
  im := TSonyImage.LoadFromFile(path);
  F := TFloppyController.Create;
  try
    F.Timing := True;
    F.InsertDisk(im);
    Poke(IOB_COMMAND, $80);
    Go($86);
    Check(Peek(ST_MOTORON) = 0, 'timing: motor off at power-on');
    { the first read waits for the motor: MONDLY 79 x 5 ms = 395 ms }
    first := TimedRead(0, 0);
    Check(Peek(ST_MOTORON) = $FF, 'timing: motor on after a read');
    Check((first >= 395 * 500) and (first < 395 * 500 + 2 * 12 * 6345 + 1000),
      Format('timing: first read %d E clocks, motor on 395 ms + at most a turn', [first]));
    { the twelve sectors of track 0 in order: the 2:1 interleave lets the
      next sector come round after about one sector's gap: two turns }
    t0 := F.Ticks;
    for s := 1 to 11 do TimedRead(s, 0);
    inOrder := F.Ticks - t0;
    Check((inOrder > 12 * 6345) and (inOrder < 3 * 12 * 6345),
      Format('timing: sectors 1-11 in %d E clocks, about two turns', [inOrder]));
    { a seek to track 79: 79 steps x 13 ms, speed change 150 ms }
    again := TimedRead(0, 79);
    Check((again >= 79 * 13 * 500 + 150 * 500) and (again < 79 * 13 * 500 + 150 * 500 + 9 * 6345 + 1000),
      Format('timing: track 0 to 79 in %d E clocks', [again]));
    Check(F.TimedMs > 1000, 'timing: drive time counted');
    { idle for MAXDDLY 9 x 2/3 s: the motor goes off }
    for s := 1 to 9 * 667 * 500 + 10 do F.Tick;
    Check(Peek(ST_MOTORON) = 0, 'timing: motor off after 6 s idle');
  finally
    F.Free;
    im.Free;
    DeleteFile(path);
  end;
end;

procedure CallTests;
const
  MW_WP: array[0..13] of Byte = ($20, $02, $13, $A9, $00, $AA, $B0, $01, $CA,
    $86, $08, $85, $06, $60);
  { $0210: LDX #5 / LDA #0 / CLC / loop: ADC #3 / DEX / BNE loop / STA $30 /
    SED / LDA #$19 / CLC / ADC #$01 / STA $31 / CLD / RTS }
  LOOP: array[0..22] of Byte = ($A2, $05, $A9, $00, $18, $69, $03, $CA, $D0,
    $FB, $85, $30, $F8, $A9, $19, $18, $69, $01, $85, $31, $D8, $60, $00);
var i: Integer;
begin
  F := TFloppyController.Create;
  try
    F.Reset;
    for i := 0 to High(MW_WP) do Poke($200 + i, MW_WP[i]);
    { Fill the results with something else first. }
    Poke(IOB_ERRSTAT, $55); Poke($06, $55);
    Poke(IOB_COMMAND, $00); Poke(IOB_DRIVE, $02);
    Go($84);
    Check((Peek(IOB_ERRSTAT) = 0) and (Peek($06) = 0), 'call $0200: MacWorks write-protect check');
    for i := 0 to High(LOOP) do Poke($210 + i, LOOP[i]);
    Poke(IOB_COMMAND, $10); Poke(IOB_DRIVE, $02);
    Go($84);
    Check(Peek($30) = 15, '6504 core: ADC loop');
    Check(Peek($31) = $20, '6504 core: decimal ADC');
  finally
    F.Free;
  end;
end;

{ I/O ROM loading (LoadIoRom): each model's ROM file gives its id and
  shared-RAM defaults, and the 6504 core reads the ROM's tables. }
function RomFile(const Name: string): TBytes;
var fs: TFileStream;
begin
  Result := nil;
  fs := TFileStream.Create('images/roms/lisa/' + Name, fmOpenRead);
  try
    SetLength(Result, fs.Size);
    if fs.Size > 0 then fs.ReadBuffer(Result[0], fs.Size);
  finally
    fs.Free;
  end;
end;

procedure IoRomTests;
const
  { $0220: LDA $1139 / STA $30 / LDA $1141 / STA $31 / RTS - the first
    speed code and the ROM id from the ROM's ShareRam table. }
  RD: array[0..12] of Byte = ($AD, $39, $11, $85, $30, $AD, $41, $11, $85,
    $31, $60, $00, $00);
var err: string; img: TBytes; i: Integer;
begin
  if not FileExists('images/roms/lisa/lisa2_5_disk_rom_290B.bin') then
  begin
    WriteLn('skip I/O ROM tests: no images/roms/lisa');
    Exit;
  end;
  F := TFloppyController.Create;
  try
    F.SonyRomId := SONY_ROM_ID_2_10;
    Check(F.LoadIoRom(RomFile('lisa2_5_disk_rom_290B.bin'), err), 'I/O ROM 341-0290-B loads: ' + err);
    F.Reset;
    Check(Peek(ROM_ID) = $A8, 'I/O ROM 290B: ROM id $A8 from the ROM');
    Check((Peek($10) = $D5) and (Peek($1C) = $4F), 'I/O ROM 290B: shared-RAM defaults from the ROM');
    for i := 0 to High(RD) do Poke($220 + i, RD[i]);
    Poke(IOB_COMMAND, $20); Poke(IOB_DRIVE, $02);
    Go($84);
    Check((Peek($30) = $D5) and (Peek($31) = $A8), '6504 core reads the ROM at $1000-$1FFF');
  finally
    F.Free;
  end;
  F := TFloppyController.Create;
  try
    Check(F.LoadIoRom(RomFile('lisa2_10_disk_rom_281D.bin'), err), 'I/O ROM 341-0281-D loads');
    F.Reset;
    Check(Peek(ROM_ID) = $88, 'I/O ROM 281D: ROM id $88');
    Check(not F.LoadIoRom(RomFile('lisa1_io_rom_twiggy_0138D.bin'), err) and (Pos('Twiggy', err) > 0),
      'a Twiggy ROM is refused on a Lisa 2 board: ' + err);
    img := nil; SetLength(img, 2048);
    Check(not F.LoadIoRom(img, err) and (Pos('4096', err) > 0), 'a 2K image is refused: ' + err);
    img := RomFile('lisa2_10_disk_rom_281D.bin');
    img[$FFD] := $00;
    Check(not F.LoadIoRom(img, err) and (Pos('reset vector', err) > 0), 'a reset vector outside the ROM is refused');
  finally
    F.Free;
  end;
  F := TFloppyController.Create;
  try
    F.Twiggy := True;
    Check(F.LoadIoRom(RomFile('lisa1_io_rom_twiggy_0138F.bin'), err), 'I/O ROM 341-0138-F loads: ' + err);
    F.Reset;
    Check(Peek(ROM_ID) = $52, 'I/O ROM 0138F: ROM id $52 from the ROM');
    Check(Peek($1B) = $09, 'I/O ROM 0138F: its own defaults ($1B = $09, D/E have $02)');
    Check(not F.LoadIoRom(RomFile('lisa2_5_disk_rom_290B.bin'), err), 'a Sony ROM is refused on a Lisa 1 board');
  finally
    F.Free;
  end;
  F := TFloppyController.Create;
  try
    F.Twiggy := True;
    Check(F.LoadIoRom(RomFile('lisa1_io_rom_twiggy_0138D.bin'), err), 'I/O ROM 341-0138-D loads');
    F.Reset;
    Check((Peek(ROM_ID) = $40) and (Peek($1B) = $02), 'I/O ROM 0138D: ROM id $40, $1B = $02');
  finally
    F.Free;
  end;
end;

{ The Lisa 1's controller: two drives, each with its own bits. }
procedure TwiggyTests;
var p0, p1: string; up, low: TSonyImage; ok: Boolean; i: Integer;
begin
  { geometry: physical order, side 0 tracks 0-45 then side 1 }
  Check(TwiggyAddressToBlock(0, 0, 21) = 21, 'Twiggy: track 0 has 22 sectors');
  Check(TwiggyAddressToBlock(0, 4, 0) = 88, 'Twiggy: track 4 starts at block 88');
  Check(TwiggyAddressToBlock(0, 45, 14) = 850, 'Twiggy: last block of side 0');
  Check(TwiggyAddressToBlock(1, 23, 0) = 1320, 'Twiggy: side 1 track 23 (spares) at 1320');
  Check(TwiggyAddressToBlock(1, 45, 14) = 1701, 'Twiggy: last block');
  Check(TwiggyAddressToBlock(0, 45, 15) = -1, 'Twiggy: track 45 has 15 sectors');
  Check(TwiggyAddressToBlock(0, 46, 0) = -1, 'Twiggy: 46 tracks');

  p0 := MakeTwiggyImage(0);
  p1 := MakeTwiggyImage(7);
  up := TSonyImage.LoadFromFile(p0);
  low := TSonyImage.LoadFromFile(p1);
  F := TFloppyController.Create;
  try
    Check(up.Twiggy and (up.BlockCount = 1702) and (up.Sides = 2), 'Twiggy image recognised');
    F.Twiggy := True;
    Check(Peek(ROM_ID) = $40, 'Twiggy: ROM id $40 (a Lisa 1 board)');
    Check(Peek(TW_STST) = 0, 'Twiggy: self-test passed');
    Check(F.DefaultDrive = 0, 'Twiggy: the default drive is the upper');

    F.InsertDisk(up);
    F.InsertDisk(low, 1);
    Check((Peek(TW_D0IN) = $FF) and (Peek(TW_D1IN) = $FF), 'Twiggy: both disks in');
    Check(Peek(ST_IST) = 0, 'Twiggy: no insert interrupt while disabled');

    { enable the upper drive only (IMSK bit 3) }
    Poke(IOB_COMMAND, $08);
    Go($86);
    RwtsD(0, $80, 0, 0, 0);
    Check(Peek(IOB_ERRSTAT) = GERR_ENABLE, 'Twiggy: lower drive not enabled: error 8');
    Check((Peek(ST_IST) and $C0) = $C0, 'Twiggy: lower drive done bits 6, 7');
    Check(not F.Fdir, 'Twiggy: lower drive masked');
    ClearIst;

    Poke(IOB_COMMAND, $88);
    Go($86);
    Check(Peek(TW_IMSK) = $88, 'Twiggy: both drives enabled');

    { upper drive, side 1 track 23 sector 0 = block 1320 }
    RwtsD(0, $00, 1, 0, 23);
    Check(Peek(IOB_ERRSTAT) = 0, 'Twiggy: upper read accepted');
    Check((Peek(TW_IIOB + 1) = 0) and (Peek(TW_IIOB + 2) = $00) and (Peek(TW_IIOB + 5) = 23),
      'Twiggy: last command at $30');
    Check(WaitFdir, 'Twiggy: FDIR after the upper read');
    Check(Peek(ST_IST) = $0C, 'Twiggy: IST $0C (upper drive done)');
    Check(HasBlock(1320, 0), 'Twiggy: block 1320 of the upper disk');
    ClearIst;

    { lower drive, side 0 track 0 sector 21 = block 21 }
    RwtsD(0, $80, 0, 21, 0);
    Check(WaitFdir, 'Twiggy: FDIR after the lower read');
    Check(Peek(ST_IST) = $C0, 'Twiggy: IST $C0 (lower drive done)');
    Check(HasBlock(21, 7), 'Twiggy: block 21 of the lower disk');
    ClearIst;

    { bad parameters }
    RwtsD(0, $00, 0, 19, 17);    { tracks 17-22 have 19 sectors }
    Check(Peek(IOB_ERRSTAT) = GERR_SECTOR, 'Twiggy: sector out of range: error 4');
    ClearIst;
    RwtsD(0, $00, 0, 0, 46);
    Check(Peek(IOB_ERRSTAT) = GERR_SECTOR, 'Twiggy: track 46 has no sectors: error 4');
    ClearIst;
    RwtsD(0, $40, 0, 0, 0);
    Check(Peek(IOB_ERRSTAT) = GERR_CLAMP, 'Twiggy: drive $40: error 7');
    ClearIst;

    { write the lower disk's side 1 track 45 sector 14 (block 1701), read back }
    for i := 0 to 511 do Poke(BUF_DATA + i, Byte(i xor $A5));
    Poke(BUF_TAG + 4, $12); Poke(BUF_TAG + 5, $34);
    RwtsD(1, $80, 1, 14, 45);
    Check(WaitFdir and (Peek(IOB_ERRSTAT) = 0), 'Twiggy: write done');
    ClearIst;
    RwtsD(0, $80, 1, 14, 45);
    Check(WaitFdir, 'Twiggy: read back done');
    ok := (Peek(BUF_TAG + 4) = $12) and (Peek(BUF_TAG + 5) = $34);
    for i := 0 to 511 do
      if Peek(BUF_DATA + i) <> Byte(i xor $A5) then ok := False;
    Check(ok, 'Twiggy: written block reads back');
    ClearIst;

    { eject the upper disk; the lower stays }
    RwtsD(2, $00, 0, 0, 0);
    Check(WaitFdir, 'Twiggy: unclamp done');
    Check((Peek(TW_D0IN) = 0) and (F.Drives[0] = nil), 'Twiggy: upper disk ejected');
    Check((Peek(TW_D1IN) = $FF) and (F.Drives[1] = low), 'Twiggy: lower disk still in');
    ClearIst;

    { a disk put in the enabled upper drive interrupts with IST bit 0 }
    F.InsertDisk(up, 0);
    Check((Peek(ST_IST) = $09) and F.Fdir, 'Twiggy: insert interrupt, IST $09');
  finally
    F.Free;
    up.Free;
    low.Free;
    DeleteFile(p0);
    DeleteFile(p1);
  end;
end;

var
  path: string;
  i: Integer;
  ok: Boolean;
{ The main part: the Lisa 2's controller, step by step as the OS uses it. The
  other tests follow. }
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
    for i := 1 to SCAN_LOW_E do F.Tick;   { past the idle scan's pulse }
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
  TwiggyTests;
  ShortTagTests;
  DoubleSidedTests;
  DriveTimingTests;
  CallTests;
  IoRomTests;
  if Failures = 0 then WriteLn('fdctest: all checks passed')
  else
  begin
    WriteLn('fdctest: ', Failures, ' failed');
    Halt(1);
  end;
end.
