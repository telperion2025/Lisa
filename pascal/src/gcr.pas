{ gcr.pas - the Sony 3.5" disk's GCR (6-and-2) coding, as the Lisa's
  disk controller writes and reads it: address fields, data fields and
  whole tracks. Python reference: lisa_emu/io/gcr.py.

  Source [C]: the Lisa I/O ROM 88 6504 source (images/roms/
  lisa_rom_collection/Lisa_IO_ROM_88_Sources.zip):
  - TABLES: Nibl, the 64 disk codes (the first 64 bytes of the disk
    controller ROMs 341-0290-B, 341-0281-D and 341-0138 hold the same).
  - CRECKSUM: the running checksum over the 524-byte buffer, three bytes
    a turn: C rotates left (bit 7 to bit 0 and carry); A += byte A +
    carry, byte A ^= C; B += byte B + carry, byte B ^= A; C += byte C +
    carry, byte C ^= B.
  - PRENIB/FR3TO1: one code holds the top two bits of the three bytes
    (00AABBCC), then one code for each byte's low six bits.
  - NEWRWADDR: address field D5 AA 96, track (low 6 bits), sector, side
    (bit 5 the side, bit 0 track bit 6), format, the XOR of those four,
    DE AA.
  - WRITE16: data field D5 AA AD, the sector number, the 524 bytes (tag
    first) in 699 codes, the checksum in 4 codes, DE AA.
  - VAR: format 2 for a one-sided disk, $22 for two-sided.
  - FORMAT (WriTrk): a track's sectors are laid down in 2:1 interleave,
    sector 0, then the one half a track on, then 1, and so on.

  The controller (floppyctl.pas) works on sectors, as the 6504's command
  interface does, and does not need the coding to boot; this unit is the
  coding itself, for tools and tests (pascal/tests/gcrtest.pas) and for a
  bit-level drive model later.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit gcr;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

uses SysUtils, sonydisk;

const
  { Sizes in codes (bytes on the disk) of the fields described above. }
  GCR_SECTOR_BYTES = 524;          { tag (12) + data (512) }
  GCR_DATA_CODES = 699;            { 174 groups of 4 codes + 1 of 3 }
  GCR_ADDR_FIELD = 10;             { marks 3, body 5, bit slip 2 }
  GCR_DATA_FIELD = 3 + 1 + GCR_DATA_CODES + 4 + 2;
  GCR_SYNC = $FF;                  { self-sync code between fields }
  FMT_ONE_SIDED = $02;
  FMT_TWO_SIDED = $22;
  { The 64 disk codes, by 6-bit value. Each has its top bit set and no long
    runs of zeros, which is what the drive can read reliably. }
  NIBL: array[0..63] of Byte = (
    $96, $97, $9A, $9B, $9D, $9E, $9F, $A6, $A7, $AB, $AC, $AD,
    $AE, $AF, $B2, $B3, $B4, $B5, $B6, $B7, $B9, $BA, $BB, $BC,
    $BD, $BE, $BF, $CB, $CD, $CE, $CF, $D3, $D6, $D7, $D9, $DA,
    $DB, $DC, $DD, $DE, $DF, $E5, $E6, $E7, $E9, $EA, $EB, $EC,
    $ED, $EE, $EF, $F2, $F3, $F4, $F5, $F6, $F7, $F9, $FA, $FB,
    $FC, $FD, $FE, $FF);

type
  { A sector as it is coded, tag first; and how decoding ended: good, start
    marks missing, a byte that is no code, a wrong checksum, end marks
    missing. }
  TGcrSector = array[0..GCR_SECTOR_BYTES - 1] of Byte;
  TGcrResult = (grOk, grMarks, grCode, grChecksum, grEndMarks);

{ The 6-bit value of a disk code, or -1 for a byte that is not one. }
function Denibble(Code: Byte): Integer;
procedure EncodeAddress(Track, Sector, Side, Fmt: Integer; var Codes: TBytes);
function DecodeAddress(const Codes: TBytes; Start: Integer;
  out Track, Sector, Side, Fmt: Integer): TGcrResult;
procedure EncodeData(Sector: Integer; const Buf: TGcrSector; var Codes: TBytes);
function DecodeData(const Codes: TBytes; Start: Integer;
  out Sector: Integer; out Buf: TGcrSector): TGcrResult;
{ The order a track's sectors are laid down in (FORMAT WriTrk, 2:1). }
procedure InterleaveOrder(Count: Integer; out Order: array of Integer);
{ A whole Sony track of Image: per sector a sync gap, the address field,
  a short gap and the data field, in interleave order. }
function EncodeTrack(Image: TSonyImage; Side, Track: Integer): TBytes;
{ Finds each address field in Codes and the data field after it, and
  writes the sectors found into Image (tags too). Returns the number of
  sectors decoded, or -1 on the first bad field. }
function DecodeTrack(const Codes: TBytes; Image: TSonyImage; Side, Track: Integer): Integer;

implementation

{ The reverse of NIBL, made at start-up; -1 for bytes that are no code. }
var
  DNibl: array[0..255] of SmallInt;

procedure InitTables;
var i: Integer;
begin
  for i := 0 to 255 do DNibl[i] := -1;
  for i := 0 to 63 do DNibl[NIBL[i]] := i;
end;

function Denibble(Code: Byte): Integer;
begin
  Result := DNibl[Code];
end;

{ Append one code. }
procedure Put(var Codes: TBytes; B: Byte);
begin
  SetLength(Codes, Length(Codes) + 1);
  Codes[High(Codes)] := B;
end;

{ The track's low six bits and its seventh, the latter in the side code. }
procedure EncodeAddress(Track, Sector, Side, Fmt: Integer; var Codes: TBytes);
var t, s, ck: Integer;
begin
  t := Track and $3F;
  s := ((Track shr 6) and 1);
  if Side <> 0 then s := s or $20;
  { The checksum is the exclusive or of the four values. }
  ck := t xor Sector xor s xor Fmt;
  Put(Codes, $D5); Put(Codes, $AA); Put(Codes, $96);
  Put(Codes, NIBL[t]); Put(Codes, NIBL[Sector and $3F]);
  Put(Codes, NIBL[s and $3F]); Put(Codes, NIBL[Fmt and $3F]);
  Put(Codes, NIBL[ck and $3F]);
  Put(Codes, $DE); Put(Codes, $AA);
end;

{ Reads the address field that starts at Start. }
function DecodeAddress(const Codes: TBytes; Start: Integer;
  out Track, Sector, Side, Fmt: Integer): TGcrResult;
var v: array[0..4] of Integer; i: Integer;
begin
  Track := 0; Sector := 0; Side := 0; Fmt := 0;
  if Start + GCR_ADDR_FIELD > Length(Codes) then Exit(grMarks);
  if (Codes[Start] <> $D5) or (Codes[Start + 1] <> $AA) or (Codes[Start + 2] <> $96) then
    Exit(grMarks);
  { Five codes to values, then the checksum and the end marks. }
  for i := 0 to 4 do
  begin
    v[i] := DNibl[Codes[Start + 3 + i]];
    if v[i] < 0 then Exit(grCode);
  end;
  if (v[0] xor v[1] xor v[2] xor v[3] xor v[4]) <> 0 then Exit(grChecksum);
  if (Codes[Start + 8] <> $DE) or (Codes[Start + 9] <> $AA) then Exit(grEndMarks);
  Track := v[0] or ((v[2] and 1) shl 6);
  Sector := v[1];
  if (v[2] and $20) <> 0 then Side := 1;
  Fmt := v[3];
  Result := grOk;
end;

{ Three bytes at a time become four codes. The three checksum bytes ca, cb and
  cc run along with the data and are also mixed into it, so an error shows
  even in the wrong place. }
procedure EncodeData(Sector: Integer; const Buf: TGcrSector; var Codes: TBytes);
var ca, cb, cc, va, vb, vc, s, carry, i: Integer; last: Boolean;
begin
  Put(Codes, $D5); Put(Codes, $AA); Put(Codes, $AD);
  Put(Codes, NIBL[Sector and $3F]);
  ca := 0; cb := 0; cc := 0;
  i := 0;
  while i < GCR_SECTOR_BYTES do
  begin
    { 524 is not a multiple of 3: the last group has two bytes. }
    last := i + 2 >= GCR_SECTOR_BYTES;
    va := Buf[i]; vb := Buf[i + 1];
    if last then vc := 0 else vc := Buf[i + 2];
    { The checksum step, as in CRECKSUM: rotate cc, then add each byte with
      the carry of the one before. }
    cc := (cc shl 1) or (cc shr 7);
    carry := cc and 1;
    cc := cc and $FF;
    s := ca + va + carry; ca := s and $FF; va := va xor cc;
    s := cb + vb + (s shr 8); cb := s and $FF; vb := vb xor ca;
    if not last then
    begin
      s := cc + vc + (s shr 8); cc := s and $FF; vc := vc xor cb;
    end;
    { The top two bits of the three bytes, then six bits of each. }
    Put(Codes, NIBL[((va shr 2) and $30) or ((vb shr 4) and $0C) or ((vc shr 6) and $03)]);
    Put(Codes, NIBL[va and $3F]);
    Put(Codes, NIBL[vb and $3F]);
    if not last then Put(Codes, NIBL[vc and $3F]);
    Inc(i, 3);
  end;
  { The checksum itself, coded the same way. }
  Put(Codes, NIBL[((ca shr 2) and $30) or ((cb shr 4) and $0C) or ((cc shr 6) and $03)]);
  Put(Codes, NIBL[ca and $3F]);
  Put(Codes, NIBL[cb and $3F]);
  Put(Codes, NIBL[cc and $3F]);
  Put(Codes, $DE); Put(Codes, $AA);
end;

{ The reverse: the same checksum steps, on the bytes as they come out. }
function DecodeData(const Codes: TBytes; Start: Integer;
  out Sector: Integer; out Buf: TGcrSector): TGcrResult;
var v: array[0..GCR_DATA_CODES + 3] of Integer;
    ca, cb, cc, va, vb, vc, s, carry, i, p, n, hi: Integer; last: Boolean;
begin
  Sector := 0;
  FillChar(Buf, SizeOf(Buf), 0);
  if Start + GCR_DATA_FIELD > Length(Codes) then Exit(grMarks);
  if (Codes[Start] <> $D5) or (Codes[Start + 1] <> $AA) or (Codes[Start + 2] <> $AD) then
    Exit(grMarks);
  Sector := DNibl[Codes[Start + 3]];
  if Sector < 0 then Exit(grCode);
  { Turn all the codes into values first; any bad one ends it. }
  for i := 0 to GCR_DATA_CODES + 3 do
  begin
    v[i] := DNibl[Codes[Start + 4 + i]];
    if v[i] < 0 then Exit(grCode);
  end;
  n := Start + 4 + GCR_DATA_CODES + 4;
  ca := 0; cb := 0; cc := 0;
  p := 0; i := 0;
  while i < GCR_SECTOR_BYTES do
  begin
    last := i + 2 >= GCR_SECTOR_BYTES;
    { hi holds the three bytes' top two bits. }
    hi := v[p];
    va := v[p + 1] or ((hi shl 2) and $C0);
    vb := v[p + 2] or ((hi shl 4) and $C0);
    if last then vc := 0 else vc := v[p + 3] or ((hi shl 6) and $C0);
    if last then Inc(p, 3) else Inc(p, 4);
    cc := (cc shl 1) or (cc shr 7);
    carry := cc and 1;
    cc := cc and $FF;
    { Undo the mixing before the byte goes into the sum. }
    va := va xor cc;
    s := ca + va + carry; ca := s and $FF;
    vb := vb xor ca;
    s := cb + vb + (s shr 8); cb := s and $FF;
    Buf[i] := va; Buf[i + 1] := vb;
    if not last then
    begin
      vc := vc xor cb;
      s := cc + vc + (s shr 8); cc := s and $FF;
      Buf[i + 2] := vc;
    end;
    Inc(i, 3);
  end;
  { Compare the running checksum with the one on the disk. }
  hi := v[p];
  if ((v[p + 1] or ((hi shl 2) and $C0)) <> ca) or
     ((v[p + 2] or ((hi shl 4) and $C0)) <> cb) or
     ((v[p + 3] or ((hi shl 6) and $C0)) <> cc) then Exit(grChecksum);
  if (Codes[n] <> $DE) or (Codes[n + 1] <> $AA) then Exit(grEndMarks);
  Result := grOk;
end;

procedure InterleaveOrder(Count: Integer; out Order: array of Integer);
var i, half: Integer;
begin
  { WriTrk: sector 0, sector half, sector 1, sector half+1, ... with half
    = the count / 2 rounded up }
  half := (Count + 1) div 2;
  for i := 0 to Count - 1 do
    if not Odd(i) then Order[i] := i div 2
    else Order[i] := half + i div 2;
end;

{ One whole track as the drive's head would see it. }
function EncodeTrack(Image: TSonyImage; Side, Track: Integer): TBytes;
var order: array[0..11] of Integer; n, i, k, blk, fmt: Integer;
    buf: TGcrSector; tag: array[0..TAG_BYTES - 1] of Byte;
    data: array[0..BYTES_PER_SECTOR - 1] of Byte;
begin
  Result := nil;
  n := SectorsPerTrack(Track);
  InterleaveOrder(n, order);
  if Image.Sides = 2 then fmt := FMT_TWO_SIDED else fmt := FMT_ONE_SIDED;
  for i := 0 to n - 1 do
  begin
    blk := Image.BlockAt(Side, Track, order[i]);
    { Tag and data together make the coded sector. }
    Image.ReadTag(blk, tag);
    Image.ReadBlock(blk, data);
    Move(tag[0], buf[0], TAG_BYTES);
    Move(data[0], buf[TAG_BYTES], BYTES_PER_SECTOR);
    for k := 1 to 6 do Put(Result, GCR_SYNC);
    EncodeAddress(Track, order[i], Side, fmt, Result);
    for k := 1 to 5 do Put(Result, GCR_SYNC);
    EncodeData(order[i], buf, Result);
  end;
end;

{ Reads a track back: look for the address marks, then for the data marks
  after them. }
function DecodeTrack(const Codes: TBytes; Image: TSonyImage; Side, Track: Integer): Integer;
var p, t, sec, sd, fmt, dsec, blk: Integer; buf: TGcrSector;
    data: array[0..BYTES_PER_SECTOR - 1] of Byte;
begin
  Result := 0;
  p := 0;
  while p + 2 < Length(Codes) do
  begin
    if (Codes[p] = $D5) and (Codes[p + 1] = $AA) and (Codes[p + 2] = $96) then
    begin
      if DecodeAddress(Codes, p, t, sec, sd, fmt) <> grOk then Exit(-1);
      Inc(p, GCR_ADDR_FIELD);
      while (p + 2 < Length(Codes)) and not ((Codes[p] = $D5) and (Codes[p + 1] = $AA) and (Codes[p + 2] = $AD)) do
        Inc(p);
      if DecodeData(Codes, p, dsec, buf) <> grOk then Exit(-1);
      { The sector must be the one its address promised, on this track. }
      if (dsec <> sec) or (t <> Track) or (sd <> Side) then Exit(-1);
      blk := Image.BlockAt(Side, Track, sec);
      if blk < 0 then Exit(-1);
      Move(buf[TAG_BYTES], data[0], BYTES_PER_SECTOR);
      { buf starts with the 12 tag bytes. }
      Image.WriteBlock(blk, data, buf);
      Inc(Result);
      Inc(p, GCR_DATA_FIELD);
    end
    else Inc(p);
  end;
end;

initialization
  InitTables;
end.
