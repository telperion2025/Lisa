{ profile.pas - a ProFile hard disk on the built-in parallel port (the
  parallel VIA, $FCD901 / $FCD801, registers 8 bytes apart).

  Modelled at the level of the port signals the 68000 sees. Sources [C]:
  - Boot ROM RM248.B (PROINIT, CHKPROFILE, PROREAD, STRTRD, STAT01, FINDD2,
    WFBSY, WFNBSY, SENDRSP, DOCRES) and its equates in RM248.E.
  - The OS driver (LISA_OS/OS/SOURCE-PROFILEASM: PROF_INIT, DOSHAKE and the
    state machine S1..S13; source-PROFILE: drive type from the status block).

  Lines, on the parallel VIA:
    PB0 OCD   in   0 = cable connected
    PB1 BSY   in   0 = busy; also wired to CA1 (the OS takes an interrupt on
                   its edge, PCR bit 0 choosing falling or rising)
    PB2 ENBL  out  0 = enabled
    PB3 DIR   out  1 = the ProFile drives port A
    PB4 CMD   out  0 = command asserted
    PA0-7     data; register 1 (with handshake) moves one byte of a block
              or command, register 15 (no handshake) the handshake bytes.
  and on the keyboard VIA, PB7 low resets the ProFile (DOCRES).

  Handshake: the host asserts CMD; the ProFile puts a response on port A
  and asserts BSY ($01 to start a command, command + 2 once the six command
  bytes are in, $06 once the data of a write is in); the host answers $55
  on port A and releases CMD; the ProFile does the work and releases BSY.
  Command bytes: command (0 read, 1 write, 2 write-verify), block (3 bytes),
  retry count, sparing threshold. A read returns 4 status bytes then the
  532-byte block; a write takes the 532 bytes, then returns 4 status bytes.
  Block $FFFFFF reads the status (spare table) block: name, device number
  (its middle byte is the drive type: 0 = ProFile), firmware, block count.

  The image is a raw file of 532-byte blocks in block order, as the 68000
  sends them; the 68000's interleave and header layout are its own.

  Widget (Widget = True): the Lisa 2/10's internal 10 MB drive, on the
  same port. Sources [C]: the OS driver (SOURCE-PROFILEASM: PROF_INIT,
  SEND_CMD, S50-S53, S60-S61; source-PROFILE: drive type), the loader
  (source-LDPROF). It answers the ProFile commands above (the boot ROM
  and the loader use them) and its status block names it, with a device
  number whose middle byte is not 0 and 19456 ($4C00) blocks, so the OS
  takes it as a Widget and uses its own commands. Those start with a
  byte whose high nibble is the command type and low nibble the length
  in bytes, and end with a check byte (the complement of the sum):
    $26 cmd count block(3)  multi-block read (cmd 0) or write (cmd 1)
    $12 $0D                 read the spare table
    $13 $01 $05             read the controller's state registers
  The response to the next CMD is the second byte + 2, plus $20 for a
  multi-block command: $22 a read block is ready (4 status bytes, then
  532), $23 a written block was taken (its data came straight after the
  command, and the next block's after the $23 handshake), $27 once the
  last written block is done (4 status bytes), $0F the spare table
  (4 status bytes and 512 bytes: format interleave 1 at 9, the 5:1 soft
  interleave map $000C0511 at 454, which the OS checks before it
  "formats"), $03 the state registers. After the last block of a read
  the drive answers $01 again and the OS replies $69 (no command).
  The OS writes a Widget block data first, header last (rvrs_hdr = 20);
  the drive keeps the 532 bytes in the order sent, so a ProFile read
  returns them that way too (the loader swaps them back).
  Timing [TBD]: response and disk delays in E clocks, far shorter than a
  real drive.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit profile;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

uses savestate, SysUtils;

const
  { Bytes in a block: 20 of tag and 512 of data. }
  PROFILE_BLOCK = 532;
  PROFILE_BLOCKS = 9728;     { 5 MB ProFile [C, source-PROFILE: discsize <= 9728] }
  WIDGET_BLOCKS = 19456;     { Widget-10 [C, LisaFAQ 3.5.2.1: $4C00 sectors on 10 MB] }
  { Delays in E clocks: to a response, between handshakes, for a disk access. }
  PROFILE_RESPONSE_TICKS = 4;
  PROFILE_READY_TICKS = 8;
  PROFILE_DISK_TICKS = 300;
  PROFILE_SLOW_TICKS = 5000;  { about 10 ms: Widget system commands }

type
  { Raised for an image that cannot be used or saved. }
  EProFileImage = class(Exception);
  { The handshake: idle; CMD seen and the response on its way; response on the
    bus, waiting for the host's $55; doing the work. }
  TProFileState = (psIdle, psResponding, psWaitReply, psWorking);
  { Where in a command the next handshake falls: no command yet, command bytes
    expected, write data expected, and for the Widget's own commands a block
    to read, a block to write, or the end of a write. }
  TProFilePhase = (phIdle, phCommand, phData, phWRead, phWWrite, phWDone);

  TProFile = class
  public
    { The disk's contents, 532 bytes a block. }
    Data: array of Byte;
    Path: string;
    { Changed since it was loaded or saved. }
    Dirty: Boolean;
    State: TProFileState;
    Phase: TProFilePhase;
    Busy: Boolean;           { BSY asserted (PB1 reads 0) }
    { What the drive answers to CMD. }
    Response: Byte;
    { E clocks until the present delay is over. }
    Countdown: Integer;
    { The CMD line as last seen. }
    CmdAsserted: Boolean;
    { Bytes the host has sent, and bytes for the host with the position of the
      next one. }
    InBuf: array of Byte;
    OutBuf: array of Byte;
    OutPos: Integer;
    { The six bytes of the last ProFile command. }
    Command: array[0..5] of Byte;
    { Statistics, also used to tell whether the disk has changed. }
    Reads, Writes: LongWord;
    Log: Boolean;
    DC42Name: string;        { the DC42 header's disk name }
    { A Widget (see above); Blocks is its size. Set by MakeWidget. }
    Widget: Boolean;
    Blocks: LongWord;
    { Widget native command in progress: blocks still to move, the next
      block, and whether it reads or writes. }
    WCount: Integer;
    WBlock: LongWord;
    WWrite: Boolean;
    WNative: Boolean;   { the response pending is to a native command }
    constructor Create;
    { Makes the drive a 10 MB Widget. Call before Open. }
    procedure SyncState(S: TStateIO);
    procedure MakeWidget;
    { Loads Path if it exists, else a blank (zeroed) drive. A raw image is
      the blocks as the drive sends them, 532 bytes each (20 header bytes
      then 512 data); a DC42 image (as LisaEm keeps its hard disks) is
      read and written back as DC42; a new file named .dc42 is made one.
      Raises EProFileImage for a DC42 image of another size. }
    procedure Open(const APath: string);
    procedure Save;
    { The image is DC42 (Open found one, or the name ends .dc42). }
    function IsDC42: Boolean;
    { Nothing has ever been put on the drive: every byte is zero. }
    function Blank: Boolean;
    procedure Reset;
    procedure Tick;
    { Port B output changed: CMD is bit 4 (0 = asserted). Reply is what the
      host drives on port A at that moment. }
    procedure SetCmd(Asserted: Boolean; Reply: Byte);
    { Register 1 write: a command or data byte. }
    procedure PutByte(Value: Byte);
    { Register 1 read: the next byte the ProFile sends. }
    function TakeByte: Byte;
    { What the ProFile drives on port A (register 15). }
    function Bus: Byte;
  private
    { Blank's last answer, and the Writes it was worked out at }
    FBlank, FBlankKnown: Boolean;
    FBlankWrites: LongWord;
    { Works out the response to a CMD and starts its delay. }
    procedure BeginResponse;
    { Busy for so many E clocks. }
    procedure StartWork(Ticks: Integer);
    { The disk accesses: a block into OutBuf, and InBuf (from byte From) into
      a block. Both leave the 4 status bytes in OutBuf. }
    procedure DoRead(Block: LongWord);
    procedure DoWrite(Block: LongWord; From: Integer = 0);
    { The response to a Widget command, and what to do once the host has
      accepted it. }
    procedure NativeResponse;
    procedure NativeReply;
    procedure StatusBlock(var Buf: array of Byte);
  end;

implementation

uses Classes{$ifdef unix}, BaseUnix{$endif};

{ A 5 MB ProFile; MakeWidget changes that. }
constructor TProFile.Create;
begin
  inherited Create;
  Blocks := PROFILE_BLOCKS;
  SetLength(Data, PROFILE_BLOCK * Blocks);
  Reset;
end;

procedure TProFile.MakeWidget;
begin
  Widget := True;
  Blocks := WIDGET_BLOCKS;
  SetLength(Data, PROFILE_BLOCK * Blocks);
end;

{ DC42 hard disk images, as LisaEm's (src/storage/profile.c, libdc42)
  [C]: the 84-byte DC42 header, then 512 data bytes for each block, then
  20 tag (header) bytes for each block. LisaEm files block B (as the
  68000 asks for it) at DC42 sector Deinterleave5(B), so the image is in
  the order the OS's file system sees; lisarun does the same, so the
  two share images. }
{ The parts of a DC42 file: header, tag bytes and data bytes a block. }
const
  DC42_HEADER = 84;
  HD_TAG = 20;
  HD_DATA = 512;

{ The 5:1 interleave LisaEm uses, a table for each group of 32 blocks. }
function Deinterleave5(Block: LongWord): LongWord;
const Offset: array[0..31] of Byte = (0, 13, 10, 7, 4, 1, 14, 11, 8, 5, 2, 15, 12, 9, 6, 3,
  16, 29, 26, 23, 20, 17, 30, 27, 24, 21, 18, 31, 28, 25, 22, 19);
begin
  Result := Offset[Block and 31] + (Block and not LongWord(31));
end;

{ Big-endian 32-bit fields of the header. }
function GetBE32(const B: array of Byte; Off: Integer): LongWord;
begin
  Result := (LongWord(B[Off]) shl 24) or (LongWord(B[Off + 1]) shl 16) or
            (LongWord(B[Off + 2]) shl 8) or B[Off + 3];
end;

procedure PutBE32(var B: array of Byte; Off: Integer; V: LongWord);
begin
  B[Off] := V shr 24; B[Off + 1] := (V shr 16) and $FF;
  B[Off + 2] := (V shr 8) and $FF; B[Off + 3] := V and $FF;
end;

{ Disk Copy 4.2's checksum: add each big-endian word, then rotate the sum
  right one bit. }
function Checksum42(const B: array of Byte; Start, Len: Integer): LongWord;
var i: Integer;
begin
  Result := 0;
  i := Start;
  while i + 1 < Start + Len do
  begin
    Result := Result + ((LongWord(B[i]) shl 8) or B[i + 1]);
    Result := (Result shr 1) or (Result shl 31);
    Inc(i, 2);
  end;
end;

{ A name of up to 63 characters, the format's magic number $0100 at 82, and
  sizes that make sense for the file's length. }
function LooksLikeDC42(const H: array of Byte; FileSize: Int64): Boolean;
var ds, ts: LongWord;
begin
  Result := False;
  if FileSize < DC42_HEADER then Exit;
  if (H[0] > 63) or (H[82] <> 1) or (H[83] <> 0) then Exit;
  ds := GetBE32(H, 64); ts := GetBE32(H, 68);
  Result := (ds > 0) and (ds mod HD_DATA = 0) and
            (DC42_HEADER + Int64(ds) + ts <= FileSize);
end;

{ By its contents when it was opened, or by the name it is to have. }
function TProFile.IsDC42: Boolean;
begin
  Result := (DC42Name <> '') or SameText(ExtractFileExt(Path), '.dc42');
end;

{ Reads an image of either kind into Data. A file that does not exist is not
  an error: the drive is blank and is written at the first save. }
procedure TProFile.Open(const APath: string);
var f: TFileStream; n: Int64; h, img: TBytes; ds, ts, nb, b, sct: LongWord;
begin
  Path := APath;
  DC42Name := '';
  FillChar(Data[0], Length(Data), 0);
  if FileExists(Path) then
  begin
    f := TFileStream.Create(Path, fmOpenRead);
    try
      n := f.Size;
      h := nil;
      SetLength(h, DC42_HEADER);
      { Look at the start of the file for a DC42 header. }
      if n >= DC42_HEADER then f.ReadBuffer(h[0], DC42_HEADER);
      if LooksLikeDC42(h, n) then
      begin
        ds := GetBE32(h, 64); ts := GetBE32(h, 68);
        nb := ds div HD_DATA;
        if nb <> Blocks then
          raise EProFileImage.CreateFmt('%s is a DC42 image of %d blocks; this drive has %d',
            [Path, nb, Blocks]);
        if (ts <> 0) and (ts <> nb * HD_TAG) then
          raise EProFileImage.CreateFmt('%s: %d tag bytes for %d blocks (a hard disk has 20 a block)',
            [Path, ts, nb]);
        { Keep the disk's name for saving. An empty one becomes a space, since
          DC42Name also marks the image as DC42. }
        SetString(DC42Name, PChar(@h[1]), h[0]);
        if DC42Name = '' then DC42Name := ' ';
        { Read all data and tags, then sort them into blocks. }
        img := nil;
        SetLength(img, ds + ts);
        f.ReadBuffer(img[0], ds + ts);
        for b := 0 to nb - 1 do
        begin
          sct := Deinterleave5(b);
          if ts <> 0 then Move(img[ds + sct * HD_TAG], Data[b * PROFILE_BLOCK], HD_TAG);
          Move(img[sct * HD_DATA], Data[b * PROFILE_BLOCK + HD_TAG], HD_DATA);
        end;
      end
      { A raw image: the file is the disk. A short file leaves zeros at the
        end. }
      else
      begin
        f.Position := 0;
        if n > Length(Data) then n := Length(Data);
        if n > 0 then f.ReadBuffer(Data[0], n);
      end;
    finally
      f.Free;
    end;
  end;
  Dirty := False;
end;

{ The answer is kept until something is written, as looking through 5 or 10 MB
  takes time. }
function TProFile.Blank: Boolean;
var i: Integer;
begin
  if not FBlankKnown or (FBlankWrites <> Writes) then
  begin
    FBlank := True;
    for i := 0 to High(Data) do
      if Data[i] <> 0 then begin FBlank := False; Break; end;
    FBlankKnown := True;
    FBlankWrites := Writes;
  end;
  Result := FBlank;
end;

{ Writes the image back if it was changed. }
procedure TProFile.Save;
var f: TFileStream; img: TBytes; ds, ts, b, sct: LongWord; name, outPath: string; i: Integer;
    inPlace: Boolean;
    {$ifdef unix} st: stat; haveStat: Boolean; {$endif}
begin
  if (Path = '') or not Dirty then Exit;
  { Write a copy and rename it over the image, so a failed write (a full
    disk) leaves the old image whole. The image is written in place when it
    is a link, symbolic or hard, so it stays one, and when the copy cannot
    be made (a folder that cannot be written to): else the writes would be
    lost. }
  inPlace := False;
  { On Unix, find out whether Path is a link and what mode the file has. }
  {$ifdef unix}
  haveStat := fpStat(Path, st) = 0;
  inPlace := (fpReadLink(Path) <> '') or (haveStat and (st.st_nlink > 1));
  {$endif}
  if FileExists(Path) and FileIsReadOnly(Path) then
    raise EProFileImage.CreateFmt('%s is read-only', [Path]);
  f := nil;
  outPath := Path + '.saving';
  if not inPlace then
    try
      f := TFileStream.Create(outPath, fmCreate);
      {$ifdef unix}
      if haveStat then fpChmod(outPath, st.st_mode and &7777);   { the image's own }
      {$endif}
    except
      on EFCreateError do inPlace := True;
    end;
  { Writing in place: the file itself is opened and emptied. }
  if inPlace then
  begin
    outPath := Path;
    f := TFileStream.Create(outPath, fmCreate);
  end;
  try
  try
    { Build a whole DC42 file in memory: header, data, tags, checksums. }
    if IsDC42 then
    begin
      ds := Blocks * HD_DATA; ts := Blocks * HD_TAG;
      img := nil;
      SetLength(img, DC42_HEADER + ds + ts);
      name := DC42Name;
      if (name = '') or (name = ' ') then name := '-lisarun hd-';
      if Length(name) > 63 then SetLength(name, 63);
      img[0] := Length(name);
      for i := 1 to Length(name) do img[i] := Ord(name[i]);
      for b := 0 to Blocks - 1 do
      begin
        sct := Deinterleave5(b);
        Move(Data[b * PROFILE_BLOCK], img[DC42_HEADER + ds + sct * HD_TAG], HD_TAG);
        Move(Data[b * PROFILE_BLOCK + HD_TAG], img[DC42_HEADER + sct * HD_DATA], HD_DATA);
      end;
      PutBE32(img, 64, ds); PutBE32(img, 68, ts);
      PutBE32(img, 72, Checksum42(img, DC42_HEADER, ds));
      { the tag checksum leaves out the first block's tags, as for floppies
        (libdc42 dc42_calc_tag_checksum starts at block 1) }
      PutBE32(img, 76, Checksum42(img, DC42_HEADER + ds + HD_TAG, ts - HD_TAG));
      { libdc42 dc42_create for a size that is not a floppy's: disk format
        93, format byte $93 (non-standard) }
      img[80] := 93; img[81] := $93;
      img[82] := 1; img[83] := 0;
      f.WriteBuffer(img[0], Length(img));
    end
    else
      f.WriteBuffer(Data[0], Length(Data));
  finally
    f.Free;
  end;
  { A failed copy is of no use; the original has not been touched. }
  except
    if not inPlace then DeleteFile(outPath);
    raise;
  end;
  { Put the finished copy in the image's place. }
  if not inPlace then
  begin
    {$ifndef unix}
    if FileExists(Path) and not DeleteFile(Path) then
      raise EProFileImage.CreateFmt('cannot replace %s', [Path]);
    {$endif}
    if not RenameFile(outPath, Path) then
      raise EProFileImage.CreateFmt('cannot rename %s to %s', [outPath, Path]);
  end;
  Dirty := False;
end;

{ The reset line: forget the handshake and any command under way. The disk's
  contents are not touched. }
procedure TProFile.Reset;
begin
  State := psIdle;
  Phase := phIdle;
  Busy := False;
  Countdown := 0;
  SetLength(InBuf, 0);
  SetLength(OutBuf, 0);
  OutPos := 0;
end;

procedure TProFile.StartWork(Ticks: Integer);
begin
  State := psWorking;
  Countdown := Ticks;
end;

{ One E clock: count down, and take the next step when the delay ends. }
procedure TProFile.Tick;
begin
  if Countdown > 0 then
  begin
    Dec(Countdown);
    if Countdown > 0 then Exit;
    case State of
      psResponding:
        begin
          Busy := True;
          State := psWaitReply;
        end;
      psWorking:
        begin
          Busy := False;
          State := psIdle;
          { CMD asserted while the drive was busy: answer it now. }
          if CmdAsserted then BeginResponse;
        end;
    end;
  end;
end;

{ The answer to a read of block $FFFFFF. }
procedure TProFile.StatusBlock(var Buf: array of Byte);
const PName = 'PROFILE      '; WName = 'Widget-10    ';
var i: Integer;
begin
  FillChar(Buf[0], PROFILE_BLOCK, 0);
  for i := 1 to 13 do
    if Widget then Buf[i - 1] := Ord(WName[i]) else Buf[i - 1] := Ord(PName[i]);
  { 13-15 device number ($000000: 5 MB ProFile; a Widget's middle byte is
    not 0 [S: $00 $01 $00 for the Widget-10]), 16-17 firmware revision,
    18-20 blocks, 21-22 bytes a block, 23 spares, 24 spares used, 25 bad
    blocks, then the (empty) spare and bad block lists. }
  if Widget then Buf[14] := $01;
  Buf[16] := $03; Buf[17] := $98;
  Buf[18] := (Blocks shr 16) and $FF;
  Buf[19] := (Blocks shr 8) and $FF;
  Buf[20] := Blocks and $FF;
  Buf[21] := PROFILE_BLOCK shr 8; Buf[22] := PROFILE_BLOCK and $FF;
  Buf[23] := $20;
  for i := 26 to 31 do Buf[i] := $FF;
end;

{ Four status bytes and the block, ready for the host to take. }
procedure TProFile.DoRead(Block: LongWord);
var blk: array[0..PROFILE_BLOCK - 1] of Byte;
begin
  SetLength(OutBuf, 4 + PROFILE_BLOCK);
  FillChar(OutBuf[0], Length(OutBuf), 0);
  OutPos := 0;
  if Block = $FFFFFF then
  begin
    StatusBlock(blk);
    Move(blk[0], OutBuf[4], PROFILE_BLOCK);
  end
  else if Block < Blocks then
    Move(Data[Block * PROFILE_BLOCK], OutBuf[4], PROFILE_BLOCK)
  else
    OutBuf[0] := $04;  { [TBD] status: block out of range (byte 0 bit 2) }
  Inc(Reads);
  if Log then WriteLn(StdErr, Format('profile: read block %.6x', [Block]));
end;

{ Shorter data than a block leaves zeros at its end. }
procedure TProFile.DoWrite(Block: LongWord; From: Integer);
var n: Integer;
begin
  SetLength(OutBuf, 4);
  FillChar(OutBuf[0], 4, 0);
  OutPos := 0;
  if Block < Blocks then
  begin
    n := Length(InBuf) - From;
    if n > PROFILE_BLOCK then n := PROFILE_BLOCK;
    FillChar(Data[Block * PROFILE_BLOCK], PROFILE_BLOCK, 0);
    if n > 0 then Move(InBuf[From], Data[Block * PROFILE_BLOCK], n);
    Dirty := True;
  end
  else
    OutBuf[0] := $04;
  Inc(Writes);
  if Log then WriteLn(StdErr, Format('profile: write block %.6x (%d bytes)', [Block, Length(InBuf)]));
end;

procedure TProFile.NativeResponse;
{ A Widget command is in InBuf (Phase = phCommand): set the response. }
var len: Integer;
begin
  WNative := True;
  { The command's length is in the low nibble of its first byte. }
  len := InBuf[0] and $0F;
  { A multi-block read or write: note the count and the first block. A count
    of 0 is taken as 1. }
  if (InBuf[0] shr 4 = 2) and (len >= 6) then
  begin
    WWrite := InBuf[1] = 1;
    WCount := InBuf[2];
    if WCount = 0 then WCount := 1;
    WBlock := (LongWord(InBuf[3]) shl 16) or (LongWord(InBuf[4]) shl 8) or InBuf[5];
    Response := $20 + (InBuf[1] and $0F) + 2;
    if Log then WriteLn(StdErr, Format('widget: multi-block %s of %d at %.6x',
      [BoolToStr(WWrite, 'write', 'read'), WCount, WBlock]));
  end
  { Any other command: the response is its second byte plus 2. }
  else
  begin
    WCount := 0;
    if Length(InBuf) > 1 then Response := InBuf[1] + 2 else Response := $02;
    if Log then WriteLn(StdErr, Format('widget: command %.2x %.2x', [InBuf[0], InBuf[1]]));
  end;
end;

procedure TProFile.NativeReply;
{ The host answered $55 to a native response. }
var i, from: Integer;
begin
  case Phase of
    phCommand, phWRead, phWWrite:
      if WCount > 0 then
      { Write or read one block; the phase says what the next CMD is about. }
      begin
        if WWrite then
        begin
          { the block's data follows the command bytes, or the handshake }
          if Phase = phCommand then from := (InBuf[0] and $0F) + 1 else from := 0;
          DoWrite(WBlock, from);
          SetLength(OutBuf, 0);
          SetLength(InBuf, 0);
          Inc(WBlock); Dec(WCount);
          if WCount > 0 then Phase := phWWrite else Phase := phWDone;
        end
        else
        begin
          DoRead(WBlock);
          Inc(WBlock); Dec(WCount);
          if WCount > 0 then Phase := phWRead else Phase := phIdle;
        end;
        StartWork(PROFILE_DISK_TICKS);
        Exit;
      end
      { Not a block transfer: status bytes, and for the spare table request
        the table. }
      else
      begin
        SetLength(OutBuf, 4);
        FillChar(OutBuf[0], 4, 0);
        if (Length(InBuf) > 1) and (InBuf[0] = $12) and (InBuf[1] = $0D) then
        begin
          { the spare table: 1:1 format interleave, 5:1 soft interleave }
          SetLength(OutBuf, 4 + 512);
          FillChar(OutBuf[4], 512, 0);
          for i := 0 to 3 do OutBuf[4 + i] := Ord('W');
          OutBuf[4 + 9] := 1;
          OutBuf[4 + 454] := $00; OutBuf[4 + 455] := $0C;
          OutBuf[4 + 456] := $05; OutBuf[4 + 457] := $11;
        end;
        OutPos := 0;
        { A real drive takes far longer than the OS driver's 1 ms poll
          after the reply, so the driver waits for the BSY interrupt and
          finishes the request from it (it only completes a request from
          the interrupt: S2 then S6, S61 run at task level would leave
          the format waiting for ever). }
        StartWork(PROFILE_SLOW_TICKS);
        Phase := phIdle;
        Exit;
      end;
    { The end of a multi-block write: only the status is left. }
    phWDone:
      begin
        SetLength(OutBuf, 4);
        FillChar(OutBuf[0], 4, 0);
        OutPos := 0;
      end;
  end;
  Phase := phIdle;
  StartWork(PROFILE_READY_TICKS);
end;

{ CMD has been asserted: choose the response for this phase. }
procedure TProFile.BeginResponse;
var i: Integer;
begin
  WNative := False;
  case Phase of
    phCommand:
      if Widget and (Length(InBuf) > 0) and (InBuf[0] shr 4 in [1, 2]) then
        NativeResponse
      else
      begin
        { A ProFile command: exactly six bytes, missing ones taken as 0. }
        for i := 0 to 5 do
          if i < Length(InBuf) then Command[i] := InBuf[i] else Command[i] := 0;
        Response := Command[0] + 2;
      end;
    phData: Response := $06;
    phWRead: begin WNative := True; Response := $22; end;
    phWWrite: begin WNative := True; Response := $23; end;
    phWDone: begin WNative := True; Response := $27; end;
  else
    Response := $01;
  end;
  State := psResponding;
  Countdown := PROFILE_RESPONSE_TICKS;
end;

{ The CMD line changed. Asserting it asks for a response; releasing it says
  that the host has read it, and Reply is its answer. }
procedure TProFile.SetCmd(Asserted: Boolean; Reply: Byte);
var block: LongWord;
begin
  if Asserted = CmdAsserted then Exit;
  CmdAsserted := Asserted;
  if Asserted then
  begin
    if State = psIdle then BeginResponse;
  end
  else
  begin
    { CMD released before the drive answered (the OS's port set-up
      pulses it): the drive goes back to waiting [TBD]. }
    if State = psResponding then
    begin
      State := psIdle;
      Countdown := 0;
      Exit;
    end;
    if State <> psWaitReply then Exit;
    if Log then WriteLn(StdErr, Format('profile: response %.2x reply %.2x', [Response, Reply]));
    block := (LongWord(Command[1]) shl 16) or (LongWord(Command[2]) shl 8) or Command[3];
    { Any other reply than $55 calls the command off. }
    if Reply <> $55 then
    begin
      Phase := phIdle;
      WCount := 0;
      StartWork(PROFILE_READY_TICKS);
      Exit;
    end;
    { Go on according to the response that was accepted: $01 expects a
      command, $02 is a read, $03 and $04 a write or write-verify, $06 write
      data. }
    if WNative then
    begin
      NativeReply;
      Exit;
    end;
    case Response of
      $01:
        begin
          Phase := phCommand;
          SetLength(InBuf, 0);
          StartWork(PROFILE_READY_TICKS);
        end;
      $02:
        begin
          DoRead(block);
          Phase := phIdle;
          StartWork(PROFILE_DISK_TICKS);
        end;
      $03, $04:
        begin
          Phase := phData;
          SetLength(InBuf, 0);
          StartWork(PROFILE_READY_TICKS);
        end;
      $06:
        begin
          DoWrite(block);
          Phase := phIdle;
          StartWork(PROFILE_DISK_TICKS);
        end;
    else
      begin
        { [TBD] diagnostic commands: answered, nothing done. }
        SetLength(OutBuf, 4);
        FillChar(OutBuf[0], 4, 0);
        OutPos := 0;
        Phase := phIdle;
        StartWork(PROFILE_READY_TICKS);
      end;
    end;
  end;
end;

{ Collects a command or data byte. }
procedure TProFile.PutByte(Value: Byte);
begin
  SetLength(InBuf, Length(InBuf) + 1);
  InBuf[High(InBuf)] := Value;
end;

{ Gives the next byte; past the end it stays there and gives 0. }
function TProFile.TakeByte: Byte;
begin
  Result := Bus;
  if OutPos < Length(OutBuf) then Inc(OutPos);
end;

{ While a response is waiting it is on the bus; else the next data byte. }
function TProFile.Bus: Byte;
begin
  if State = psWaitReply then Exit(Response);
  if OutPos < Length(OutBuf) then Exit(OutBuf[OutPos]);
  Result := 0;
end;

{ The whole drive, its blocks with it: a state loaded later carries the
  disk as it was when the state was saved. Path stays as lisarun opened
  it, so the drive is saved there at the end of the run. }
procedure TProFile.SyncState(S: TStateIO);
var n, k: Integer;
begin
  S.Section('profile');
  S.Bool(Widget); S.L(Blocks);
  n := S.Len(Length(Data));
  if not S.Saving then SetLength(Data, n);
  if n > 0 then S.Block(Data[0], n);
  S.Bool(Dirty);
  { Enumerated types are saved as numbers. }
  k := Ord(State); S.I(k); State := TProFileState(k);
  k := Ord(Phase); S.I(k); Phase := TProFilePhase(k);
  S.Bool(Busy); S.B(Response); S.I(Countdown); S.Bool(CmdAsserted);
  n := S.Len(Length(InBuf));
  if not S.Saving then SetLength(InBuf, n);
  if n > 0 then S.Block(InBuf[0], n);
  n := S.Len(Length(OutBuf));
  if not S.Saving then SetLength(OutBuf, n);
  if n > 0 then S.Block(OutBuf[0], n);
  S.I(OutPos); S.Block(Command, SizeOf(Command));
  S.L(Reads); S.L(Writes);
  S.I(WCount); S.L(WBlock); S.Bool(WWrite); S.Bool(WNative);
  { The loaded blocks may differ from the file: save them at the end. }
  if not S.Saving then Dirty := True;
end;

end.
