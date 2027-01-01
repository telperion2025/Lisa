{ twiggytest - the Lisa 1 floppy controller with its two Twiggy drives
  (floppyctl.pas with Twiggy = True), driven through the shared RAM as the
  boot ROM and the OS Twiggy driver drive it (OS/source-twiggy.text:
  excmd = go byte $81 with an RWTS command, the upper drive $00 and the
  lower $80, IST bits 0-3 for the upper drive and 4-7 for the lower).

  Sections "M5 Twiggy unit: sector N read/verify" (N = 4-32) each take one
  address spread over the disk: both drives, both sides, all eight zones
  of 22 down to 15 sectors a track, the first, middle and last sector of a
  track. Each reads the sector, checks it is the image's block at that
  address with its tag, reads it again without checksum (command 7),
  writes a new pattern, reads it back and checks the neighbouring blocks
  are untouched. Sections "M5 Twiggy unit: command N" (N = 4-32) each
  check one command or error path of the controller.

  Every image byte i of block b is (b * 3 + i + K) mod 256, K = 0 for the
  upper disk and 101 for the lower; the tag holds K, then b (high, low).

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program twiggytest;

{$mode objfpc}{$H+}

uses SysUtils, sonydisk, floppyctl;

{ Added to every byte, so that the two disks differ. }
const
  KUP = 0;
  KLOW = 101;

var
  F: TFloppyController;
  Up, Low: TSonyImage;
  Section: string = '';
  Checks: Integer = 0;
  Failures: Integer = 0;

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

function Peek(N: Integer): Byte;
begin
  Result := F.Read(1 + 2 * N);
end;

procedure Poke(N: Integer; V: Byte);
begin
  F.Write(1 + 2 * N, V);
end;

{ Gives a go byte and waits until it is taken. }
function Go(Cmd: Byte): Boolean;
var i: Integer;
begin
  Poke(IOB_GOBYTE, Cmd);
  for i := 1 to 1000 do
  begin
    F.Tick;
    if Peek(IOB_GOBYTE) = 0 then Exit(True);
  end;
  Result := False;
end;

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

procedure ClearIst;
begin
  Poke(IOB_COMMAND, $FF);
  Go($85);
end;

{ One RWTS command; waits for it to end, then clears IST. Returns the
  error status. }
function Rwts(Cmd, Drive, Side, Sector, Track: Byte): Integer;
begin
  Poke(IOB_COMMAND, Cmd);
  Poke(IOB_DRIVE, Drive);
  Poke(IOB_SIDE, Side);
  Poke(IOB_SECTOR, Sector);
  Poke(IOB_TRACK, Track);
  if not Go($81) then Exit(-1);
  if not WaitFdir then Exit(-2);
  Result := Peek(IOB_ERRSTAT);
  ClearIst;
end;

{ A disk with a known pattern in every block. }
function MakeDisk(K: Integer): TSonyImage;
var b, i: Integer;
begin
  Result := TSonyImage.CreateTwiggy;
  for b := 0 to TWIGGY_BLOCKS - 1 do
  begin
    for i := 0 to BYTES_PER_SECTOR - 1 do Result.Data[b * BYTES_PER_SECTOR + i] := Byte(b * 3 + i + K);
    Result.Tags[b * TAG_BYTES] := K;
    Result.Tags[b * TAG_BYTES + 1] := Byte(b shr 8);
    Result.Tags[b * TAG_BYTES + 2] := Byte(b);
  end;
end;

{ The buffer holds the pattern block B of disk K. }
function BufferIs(B, K: Integer): Boolean;
var i: Integer;
begin
  Result := (Peek(BUF_TAG) = K) and (Peek(BUF_TAG + 1) = Byte(B shr 8)) and (Peek(BUF_TAG + 2) = Byte(B));
  for i := 0 to BYTES_PER_SECTOR - 1 do
    if Peek(BUF_DATA + i) <> Byte(B * 3 + i + K) then Exit(False);
end;

{ The image itself still holds the pattern in block B. }
function ImageBlockIs(Img: TSonyImage; B, K: Integer): Boolean;
var i: Integer;
begin
  Result := (Img.Tags[B * TAG_BYTES] = K) and (Img.Tags[B * TAG_BYTES + 2] = Byte(B));
  for i := 0 to BYTES_PER_SECTOR - 1 do
    if Img.Data[B * BYTES_PER_SECTOR + i] <> Byte(B * 3 + i + K) then Exit(False);
end;

{ A new controller with both disks in and both drives enabled. }
procedure Restart;
begin
  F.Free;
  Up.Free;
  Low.Free;
  Up := MakeDisk(KUP);
  Low := MakeDisk(KLOW);
  F := TFloppyController.Create;
  F.Twiggy := True;
  F.InsertDisk(Up, 0);
  F.InsertDisk(Low, 1);
  Poke(IOB_COMMAND, $88);
  Go($86);                    { both drives enabled }
end;

{ ---------------------------------------------------------------- }

{ The addresses are spread by simple arithmetic on n. }
procedure SectorTests;
var n, drive, side, track, sector, spt, b, k, i, err: Integer;
    img: TSonyImage; ok: Boolean; zones: set of Byte;
begin
  Restart;
  zones := [];
  for n := 4 to 32 do
  begin
    Section := Format('M5 Twiggy unit: sector %d read/verify', [n]);
    drive := n mod 2;
    side := (n div 2) mod 2;
    track := ((n - 4) * 45) div 28;
    spt := TwiggySectorsPerTrack(track);
    case n mod 3 of
      0: sector := spt - 1;
      1: sector := 0;
    else sector := spt div 2;
    end;
    Include(zones, spt);
    if drive = 0 then begin img := Up; k := KUP; end else begin img := Low; k := KLOW; end;
    b := TwiggyAddressToBlock(side, track, sector);
    Check(b = side * TWIGGY_BLOCKS_PER_SIDE + TwiggyAddressToBlock(0, track, sector),
      Format('side %d track %d sector %d is block %d', [side, track, sector, b]));

    err := Rwts(0, drive * $80, side, sector, track);
    Check(err = 0, Format('read: error %d', [err]));
    Check(BufferIs(b, k), 'the sector read is the image block with its tag');
    Check(Peek(ST_CURTRACK) = track, 'the head is on the track read');
    FillChar(F.Ram[BUF_TAG], 12 + 512, 0);
    err := Rwts(7, drive * $80, side, sector, track);
    Check((err = 0) and BufferIs(b, k), 'read without checksum: the same sector');

    for i := 0 to BYTES_PER_SECTOR - 1 do Poke(BUF_DATA + i, Byte(i * n));
    for i := 0 to TAG_BYTES - 1 do Poke(BUF_TAG + i, Byte($C0 + i + n));
    err := Rwts(1, drive * $80, side, sector, track);
    Check(err = 0, Format('write: error %d', [err]));
    FillChar(F.Ram[BUF_TAG], 12 + 512, 0);
    err := Rwts(0, drive * $80, side, sector, track);
    ok := err = 0;
    for i := 0 to BYTES_PER_SECTOR - 1 do
      if Peek(BUF_DATA + i) <> Byte(i * n) then ok := False;
    for i := 0 to TAG_BYTES - 1 do
      if Peek(BUF_TAG + i) <> Byte($C0 + i + n) then ok := False;
    Check(ok, 'written data and tag read back');
    Check((img.Data[b * BYTES_PER_SECTOR + 1] = Byte(n)) and (img.Tags[b * TAG_BYTES] = Byte($C0 + n)),
      'and are in the image');
    Check(((b = 0) or ImageBlockIs(img, b - 1, k)) and
          ((b = TWIGGY_BLOCKS - 1) or ImageBlockIs(img, b + 1, k)), 'the blocks either side are untouched');
    if drive = 0 then Check(ImageBlockIs(Low, b, KLOW), 'the other drive''s disk is untouched')
    else Check(ImageBlockIs(Up, b, KUP), 'the other drive''s disk is untouched');
  end;
  Section := 'M5 Twiggy unit: sector 32 read/verify';
  Check(zones = [15..22], 'the sectors cover all eight zones');
end;

{ ---------------------------------------------------------------- }

{ The controller's commands and errors, one at a time. }
procedure CommandTests;
var i, t, b: Integer; ok: Boolean;
begin
  Restart;

  Section := 'M5 Twiggy unit: command 4';      { $80 handshake }
  Poke(IOB_COMMAND, 0);
  Check(Go($80), 'handshake: go byte cleared');
  Check((Peek(IOB_ERRSTAT) = 0) and (Peek(ST_IST) = 0) and not F.Fdir, 'no error, no interrupt');
  Check((Peek(TW_IIOB) = $80), 'the command is kept at $30');

  Section := 'M5 Twiggy unit: command 5';      { $83 seek }
  Poke(IOB_DRIVE, $00); Poke(IOB_SIDE, 1); Poke(IOB_TRACK, 30);
  Check(Go($83) and (Peek(IOB_ERRSTAT) = 0), 'seek to track 30');
  Check(Peek(ST_CURTRACK) = 30, 'the head is on track 30');
  Check(not F.Fdir, 'a seek does not interrupt');

  Section := 'M5 Twiggy unit: command 6';      { seek past the last track }
  Poke(IOB_TRACK, 46);
  Check(Go($83) and (Peek(IOB_ERRSTAT) = GERR_TRACK), 'track 46: error 5');
  Check(Peek(ST_CURTRACK) = 30, 'the head stays');

  Section := 'M5 Twiggy unit: command 7';      { seek with a bad side }
  Poke(IOB_TRACK, 3); Poke(IOB_SIDE, 2);
  Check(Go($83) and (Peek(IOB_ERRSTAT) = GERR_SIDE), 'side 2: error 3');

  Section := 'M5 Twiggy unit: command 8';      { $85 clears only the bits given }
  Poke(IOB_COMMAND, 0); Poke(IOB_DRIVE, $00); Poke(IOB_SIDE, 0); Poke(IOB_SECTOR, 0); Poke(IOB_TRACK, 0);
  Go($81); WaitFdir;
  Poke(IOB_COMMAND, $08); Go($87);              { mask the upper drive's interrupt }
  Poke(IOB_COMMAND, 0); Poke(IOB_DRIVE, $80);
  Go($81); WaitFdir;
  Poke(IOB_COMMAND, $08); Go($86);
  Check(Peek(ST_IST) = $CC, 'both drives done: IST $CC');
  Poke(IOB_COMMAND, $04);
  Go($85);
  Check(Peek(ST_IST) = $C0, 'clearing bit 2, its one event, drops bit 3 and leaves the lower drive''s bits');
  Check(F.Fdir, 'FDIR stays for the lower drive');
  ClearIst;
  Check((Peek(ST_IST) = 0) and not F.Fdir, 'all cleared');

  Section := 'M5 Twiggy unit: command 9';      { $87 masks a drive }
  Poke(IOB_COMMAND, $80);
  Go($87);
  Check(Peek(TW_IMSK) = $08, 'IMSK $08: the lower drive masked');
  Poke(IOB_COMMAND, 0); Poke(IOB_DRIVE, $80); Go($81);
  Check(Peek(IOB_ERRSTAT) = GERR_ENABLE, 'a masked drive refuses commands: error 8');
  Check(not F.Fdir, 'and does not interrupt');
  ClearIst;

  Section := 'M5 Twiggy unit: command 10';     { $86 enables it again }
  Poke(IOB_COMMAND, $80);
  Go($86);
  Check(Peek(TW_IMSK) = $88, 'IMSK $88');
  Check(Peek(ST_IST) = 0, 'a disk already in does not interrupt again');
  Check(Rwts(0, $80, 0, 5, 0) = 0, 'the lower drive reads again');

  Section := 'M5 Twiggy unit: command 11';     { lower drive, side 1, IST bits }
  Poke(IOB_COMMAND, 0); Poke(IOB_DRIVE, $80); Poke(IOB_SIDE, 1); Poke(IOB_SECTOR, 3); Poke(IOB_TRACK, 40);
  Go($81);
  Check(not F.DiskDiag, 'DSKDIAG low while the drive works');
  Check(WaitFdir, 'FDIR at the end');
  Check(F.DiskDiag, 'DSKDIAG high again');
  Check(Peek(ST_IST) = $C0, 'IST $C0: the lower drive''s done bits only');
  Check(BufferIs(TwiggyAddressToBlock(1, 40, 3), KLOW), 'side 1 track 40 sector 3');
  ClearIst;

  Section := 'M5 Twiggy unit: command 12';     { write without checksum }
  for i := 0 to 511 do Poke(BUF_DATA + i, $5A);
  Check(Rwts(8, $00, 0, 1, 2) = 0, 'command 8 accepted');
  b := TwiggyAddressToBlock(0, 2, 1);
  Check(Up.Data[b * 512] = $5A, 'the block is written');
  Check(F.DiskWrites = 1, 'counted as a write');

  Section := 'M5 Twiggy unit: command 13';     { read: disk id and statistics }
  i := F.DiskReads;
  F.Ram[IOB_DISKID] := 0;
  Check(Rwts(0, $00, 1, 0, 0) = 0, 'read');
  Check(Peek(IOB_DISKID) = 1, 'disk id 1: a Lisa disk');
  Check(F.DiskReads = LongWord(i + 1), 'counted as a read');

  Section := 'M5 Twiggy unit: command 14';     { verify (4) }
  Check(Rwts(4, $00, 0, 0, 0) = 0, 'verify at track 0 side 0');
  Check(ImageBlockIs(Up, 0, KUP), 'changes nothing');

  Section := 'M5 Twiggy unit: command 15';     { verify with bad format parameters }
  Check(Rwts(4, $00, 0, 0, 1) = GERR_FMTPARM, 'verify at track 1: error 10');
  Check(Rwts(4, $00, 1, 0, 0) = GERR_FMTPARM, 'verify at side 1: error 10');

  Section := 'M5 Twiggy unit: command 16';     { format track (5) }
  Check(Rwts(5, $80, 1, 0, 0) = GERR_FMTPARM, 'format track needs track 0 side 0: error 10');
  Check(Rwts(5, $80, 0, 0, 0) = 0, 'format track 0');
  ok := True;
  for i := 0 to 21 do
    if Low.Data[i * 512 + 7] <> 0 then ok := False;
  Check(ok, 'all 22 sectors of track 0 zeroed');
  Check(ImageBlockIs(Low, 22, KLOW) and ImageBlockIs(Low, TWIGGY_BLOCKS_PER_SIDE, KLOW),
    'track 1 and side 1 untouched');

  Section := 'M5 Twiggy unit: command 17';     { verify track (6) }
  Check(Rwts(6, $80, 1, 0, 17) = 0, 'verify track 17 side 1');
  Check(Rwts(6, $80, 0, 0, 46) = GERR_TRACK, 'verify track 46: error 5');

  Section := 'M5 Twiggy unit: command 18';     { format without confirmation }
  Poke(IOB_CONFIRM, 0);
  Check(Rwts(3, $80, 0, 0, 0) = GERR_FMTPARM, 'format without $FF at $07: error 10');
  Check(ImageBlockIs(Low, 100, KLOW), 'the disk is untouched');

  Section := 'M5 Twiggy unit: command 19';     { format the whole disk }
  Poke(IOB_CONFIRM, $FF);
  Check(Rwts(3, $80, 0, 0, 0) = 0, 'format with confirmation');
  Check(Peek(IOB_CONFIRM) = 0, 'the confirmation byte is used up');
  ok := True;
  for b := 0 to TWIGGY_BLOCKS - 1 do
    if (Low.Data[b * 512 + 9] <> 0) or (Low.Tags[b * TAG_BYTES + 2] <> 0) then ok := False;
  Check(ok, 'both sides of the Twiggy are blank (one command formats the disk)');
  Check(ImageBlockIs(Up, 100, KUP), 'the upper disk is untouched');

  Section := 'M5 Twiggy unit: command 20';     { unclamp the lower drive }
  Check(Rwts(2, $80, 0, 0, 0) = 0, 'unclamp');
  Check((Peek(TW_D1IN) = 0) and (F.Drives[1] = nil), 'the lower disk is out');
  Check((Peek(TW_D0IN) = $FF) and (F.Drives[0] = Up), 'the upper stays');

  Section := 'M5 Twiggy unit: command 21';     { no disk }
  Check(Rwts(0, $80, 0, 0, 0) = GERR_CLAMP, 'read from the empty drive: error 7');
  Check(Rwts(9, $80, 0, 0, 0) = 0, 'clamp with no disk is taken');
  Check(Peek(TW_D1IN) = 0, 'and leaves the drive empty');

  Section := 'M5 Twiggy unit: command 22';     { a disk put in interrupts }
  F.InsertDisk(Low, 1);
  Check(Peek(TW_D1IN) = $FF, 'the lower disk is in');
  Check((Peek(ST_IST) = $90) and F.Fdir, 'IST $90: disk inserted in the lower drive');
  ClearIst;

  Section := 'M5 Twiggy unit: command 23';     { clamp a disk }
  F.Ram[TW_D1IN] := 0;
  Check(Rwts(9, $80, 0, 0, 0) = 0, 'clamp');
  Check(Peek(TW_D1IN) = $FF, 'the disk reads clamped again');

  Section := 'M5 Twiggy unit: command 24';     { unknown RWTS command }
  Check(Rwts(10, $00, 0, 0, 0) = GERR_CMD, 'RWTS command 10: error 1');
  Check(Rwts($FF, $00, 0, 0, 0) = GERR_CMD, 'RWTS command $FF: error 1');

  Section := 'M5 Twiggy unit: command 25';     { an interrupt still pending }
  F.InsertDisk(nil, 0);
  F.InsertDisk(Up, 0);
  Check(F.Fdir, 'insert interrupt pending');
  Poke(IOB_COMMAND, 0); Poke(IOB_DRIVE, $80); Poke(IOB_SIDE, 0); Poke(IOB_SECTOR, 0); Poke(IOB_TRACK, 0);
  Go($81);
  Check(Peek(IOB_ERRSTAT) = GERR_INTR, 'a disk command before IST is cleared: error 9');
  ClearIst;
  Check(Rwts(0, $00, 0, 0, 0) = 0, 'accepted once cleared');

  Section := 'M5 Twiggy unit: command 26';     { the zone boundaries }
  ok := True;
  for t := 0 to TW_MAX_TRACK do
  begin
    if Rwts(0, $00, 0, TwiggySectorsPerTrack(t) - 1, t) <> 0 then ok := False;
    if Rwts(0, $00, 0, TwiggySectorsPerTrack(t), t) <> GERR_SECTOR then ok := False;
  end;
  Check(ok, 'on every track the last sector reads and the next is error 4');

  Section := 'M5 Twiggy unit: command 27';     { bad drive numbers }
  Check(Rwts(0, $01, 0, 0, 0) = GERR_CLAMP, 'drive $01: error 7');
  Check(Rwts(0, $81, 0, 0, 0) = GERR_CLAMP, 'drive $81: error 7');
  Check(Rwts(0, $00, 2, 0, 0) = GERR_SIDE, 'side 2: error 3');

  Section := 'M5 Twiggy unit: command 28';     { unknown go byte }
  Check(Go($82) and (Peek(IOB_ERRSTAT) = GERR_CMD), 'go byte $82: error 1');
  Check(Go($8A) and (Peek(IOB_ERRSTAT) = GERR_CMD), 'go byte $8A: error 1');

  Section := 'M5 Twiggy unit: command 29';     { wait in ROM, then restart }
  F.Ram[$C0] := $5C;                            { parameter memory }
  Check(Go($88), 'go byte $88 taken');
  Check(F.State = fsWaitRom, 'waiting in the ROM');
  Poke(IOB_GOBYTE, $69); F.Tick;
  Poke(IOB_GOBYTE, $96); F.Tick;
  Check(F.State = fsIdle, '$69 then $96 restarts the controller');
  Check((Peek(ROM_ID) = $40) and (Peek(TW_STST) = 0), 'with the Twiggy ROM id and self-test result');
  Check((Peek(TW_D0IN) = $FF) and (Peek(TW_D1IN) = $FF), 'both disks still in');
  Check(F.Ram[$C0] = $5C, 'parameter memory kept');

  Section := 'M5 Twiggy unit: command 30';     { call $1FFB restarts }
  Poke(IOB_COMMAND, $FB); Poke(IOB_DRIVE, $1F);
  Poke(TW_IMSK, $88);
  Check(Go($84), 'call taken');
  Check((Peek(TW_IMSK) = 0) and (Peek(ROM_ID) = $40), 'the restart code clears IMSK, keeps the ROM id');

  Section := 'M5 Twiggy unit: command 31';     { the alive counter }
  i := Peek(TW_ALIVE);
  for t := 1 to 10 do F.Tick;
  Check(Peek(TW_ALIVE) = Byte(i + 10), 'TW_ALIVE counts while idle');
  Poke(IOB_COMMAND, $88); Go($86);
  Poke(IOB_COMMAND, 0); Poke(IOB_DRIVE, $00); Poke(IOB_SIDE, 0); Poke(IOB_SECTOR, 0); Poke(IOB_TRACK, 0);
  Poke(IOB_GOBYTE, $81);
  i := Peek(TW_ALIVE);
  for t := 1 to 100 do F.Tick;
  Check(Peek(TW_ALIVE) = i, 'and stops while busy');
  WaitFdir; ClearIst;

  Section := 'M5 Twiggy unit: command 32';     { $89 drops dead }
  Check(Go($89), 'go byte $89 taken');
  Poke(IOB_GOBYTE, $80);
  for t := 1 to 1000 do F.Tick;
  Check(Peek(IOB_GOBYTE) = $80, 'nothing more is taken');
  F.Reset;
  Check(Go($80), 'until a reset');
end;

begin
  Up := nil; Low := nil; F := nil;
  SectorTests;
  CommandTests;
  F.Free; Up.Free; Low.Free;
  if Failures = 0 then WriteLn(Format('twiggytest: all %d checks passed', [Checks]))
  else
  begin
    WriteLn(Format('twiggytest: %d of %d checks failed', [Failures, Checks]));
    Halt(1);
  end;
end.
