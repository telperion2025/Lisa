{ gcrtest - the GCR codec (gcr.pas), one section per roadmap step "M3
  unit: GCR codec vectors N":
   1 the code table, against the disk controller ROMs
   2 address fields
   3-6 data fields of four buffers, against tests/fixtures/gcr_vectors.txt
       (made by the Python reference, lisa_emu/io/gcr.py) and back
   7 a changed code is caught (code or checksum error)
   8 every track of a real disk (TOSEC Office System disk 1, unpacked by
     the test runner to build/disks) and of a made-up two-sided disk
     encoded to codes and decoded back, tags and all

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program gcrtest;

{$mode objfpc}{$H+}

uses SysUtils, Classes, sonydisk, gcr;

var
  Failures: Integer = 0;
  Checks: Integer = 0;
  Section: string;

procedure Check(Cond: Boolean; const What: string);
begin
  Inc(Checks);
  if not Cond then
  begin
    WriteLn('FAIL [', Section, ']: ', What);
    Inc(Failures);
  end;
end;

function ReadBin(const Path: string): TBytes;
var f: TFileStream;
begin
  f := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Result, f.Size);
    if f.Size > 0 then f.ReadBuffer(Result[0], f.Size);
  finally
    f.Free;
  end;
end;

function HexToBytes(const S: string): TBytes;
var i: Integer;
begin
  SetLength(Result, Length(S) div 2);
  for i := 0 to High(Result) do Result[i] := StrToInt('$' + Copy(S, 2 * i + 1, 2));
end;

{ The table must be the one in Apple's own ROMs. }
procedure Vector1Table;
const ROMS: array[0..3] of string = (
  'images/roms/lisa/lisa2_5_disk_rom_290B.bin',
  'images/roms/lisa/lisa2_10_disk_rom_281D.bin',
  'images/roms/lisa/lisa1_io_rom_twiggy_0138E.bin',
  'images/roms/lisa/sun_xl_diskrom_800k_3A.bin');
var r: TBytes; i, k, b, zeros, ones: Integer; ok, adj: Boolean;
begin
  Section := 'GCR codec vectors 1';
  for k := 0 to High(ROMS) do
  begin
    if not FileExists(ROMS[k]) then begin Check(False, 'missing ' + ROMS[k]); Continue; end;
    r := ReadBin(ROMS[k]);
    ok := True;
    for i := 0 to 63 do if r[i] <> NIBL[i] then ok := False;
    Check(ok, 'code table = the first 64 bytes of ' + ExtractFileName(ROMS[k]));
  end;
  { every code: high bit set, at least one pair of adjacent 1s besides
    bit 7 and 6, no more than one pair of adjacent 0s (TABLES) }
  ok := True;
  for i := 0 to 63 do
  begin
    b := NIBL[i];
    if (b and $80) = 0 then ok := False;
    zeros := 0; ones := 0;
    for k := 0 to 6 do
    begin
      if ((b shr k) and 3) = 0 then Inc(zeros);
      if (k < 6) and (((b shr k) and 3) = 3) then Inc(ones);
    end;
    if (zeros > 1) or ((ones = 0) and (b <> $B7) and (b <> $96)) then ok := False;
    if (i > 0) and (b <= NIBL[i - 1]) then ok := False;
  end;
  Check(ok, '64 codes, ascending, high bit set, at most one 00 pair');
  adj := True;
  for i := 0 to 255 do
    if (Denibble(i) >= 0) <> ((i >= $96) and (Denibble(i) >= 0) and (NIBL[Denibble(i)] = i)) then adj := False;
  Check(adj, 'Denibble inverts the table');
  k := 0;
  for i := 0 to 255 do if Denibble(i) >= 0 then Inc(k);
  Check(k = 64, Format('exactly 64 bytes decode (%d)', [k]));
  Check((Denibble($D5) < 0) and (Denibble($AA) < 0), 'the marks $D5 and $AA are not data codes');
end;

{ Known address fields, and every address there and back. }
procedure Vector2Address;
var c: TBytes; t, s, sd, f, tr, sec, side, n: Integer; ok: Boolean;
const T0: array[0..9] of Byte = ($D5, $AA, $96, $96, $96, $96, $9A, $9A, $DE, $AA);
begin
  Section := 'GCR codec vectors 2';
  c := nil;
  EncodeAddress(0, 0, 0, FMT_ONE_SIDED, c);
  ok := Length(c) = 10;
  for n := 0 to 9 do if ok and (c[n] <> T0[n]) then ok := False;
  Check(ok, 'track 0 sector 0 side 0 format 2: D5 AA 96 96 96 96 9A 9A DE AA');
  c := nil;
  EncodeAddress(79, 7, 1, FMT_TWO_SIDED, c);
  { track 79: low bits 15 ($B3), side byte $21 ($D7), format $22 ($D9),
    checksum 15 xor 7 xor $21 xor $22 = $0B ($AD) }
  Check((c[3] = $B3) and (c[4] = $A6) and (c[5] = $D7) and (c[6] = $D9) and (c[7] = $AD),
    'track 79 sector 7 side 1 format $22: B3 A6 D7 D9 AD');
  ok := True;
  for tr := 0 to 79 do
    for side := 0 to 1 do
      for sec := 0 to SectorsPerTrack(tr) - 1 do
      begin
        c := nil;
        EncodeAddress(tr, sec, side, FMT_TWO_SIDED, c);
        if (DecodeAddress(c, 0, t, s, sd, f) <> grOk) or (t <> tr) or (s <> sec) or
           (sd <> side) or (f <> FMT_TWO_SIDED) then ok := False;
      end;
  Check(ok, 'every address of a two-sided disk decodes back');
  c := nil;
  EncodeAddress(5, 3, 0, FMT_ONE_SIDED, c);
  c[4] := NIBL[4];
  Check(DecodeAddress(c, 0, t, s, sd, f) = grChecksum, 'a wrong sector code fails the checksum');
  c[4] := $D5;
  Check(DecodeAddress(c, 0, t, s, sd, f) = grCode, 'a byte that is no code is caught');
end;

{ The Python reference made the codes; ours must be the same, and decode to
  the same data. }
procedure DataVectors;
var lines: TStringList; i, k, sec, dsec: Integer; name: string; want, got: TBytes;
    buf, back: TGcrSector; x: LongWord; ok: Boolean;
begin
  lines := TStringList.Create;
  try
    lines.LoadFromFile('tests/fixtures/gcr_vectors.txt');
    k := 0;
    i := 0;
    while i < lines.Count do
    begin
      if (lines[i] = '') or (lines[i][1] = '#') then begin Inc(i); Continue; end;
      Inc(k);
      Section := Format('GCR codec vectors %d', [k + 2]);
      name := Copy(lines[i], 1, Pos(' ', lines[i]) - 1);
      sec := StrToInt(Copy(lines[i], Pos(' ', lines[i]) + 1, 10));
      want := HexToBytes(lines[i + 1]);
      Inc(i, 2);
      if name = 'zero' then FillChar(buf, SizeOf(buf), 0)
      else if name = 'ones' then FillChar(buf, SizeOf(buf), $FF)
      else if name = 'ramp' then for x := 0 to 523 do buf[x] := Byte(x)
      { A simple generator for bytes without a pattern. }
      else if name = 'lcg' then
      begin
        x := 1984;
        for sec := 0 to 523 do
        begin
          x := (x * 1103515245 + 12345) and $7FFFFFFF;
          buf[sec] := (x shr 16) and $FF;
        end;
        sec := StrToInt(Copy(lines[i - 2], Pos(' ', lines[i - 2]) + 1, 10));
      end;
      got := nil;
      EncodeData(sec, buf, got);
      ok := Length(got) = Length(want);
      if ok then
        for x := 0 to High(got) do if got[x] <> want[x] then ok := False;
      Check(Length(got) = GCR_DATA_FIELD, Format('%s: %d codes in the field', [name, Length(got)]));
      Check(ok, name + ': codes match the Python reference');
      Check((DecodeData(got, 0, dsec, back) = grOk) and (dsec = sec) and
            CompareMem(@back, @buf, SizeOf(buf)), name + ': decodes back');
    end;
    Check(k = 4, 'four fixture vectors');
  finally
    lines.Free;
  end;
end;

{ Any change to a code must be found when the field is read. }
procedure Vector7Corruption;
var buf, back: TGcrSector; c: TBytes; i, p, sec, caught, tried, old: Integer; r: TGcrResult;
begin
  Section := 'GCR codec vectors 7';
  for i := 0 to 523 do buf[i] := Byte(i * 37 + 11);
  c := nil;
  EncodeData(9, buf, c);
  caught := 0; tried := 0;
  { change each data and checksum code: flip the value's bit 5 (in a
    group's first code that is bit 7 of its first byte; the low two bits
    of the last group's first code carry no byte, as the group has two) }
  for p := 4 to 4 + GCR_DATA_CODES + 3 do
  begin
    old := c[p];
    c[p] := NIBL[Denibble(old) xor $20];
    r := DecodeData(c, 0, sec, back);
    Inc(tried);
    if r = grChecksum then Inc(caught);
    c[p] := old;
  end;
  Check(caught = tried, Format('every one-code change fails the checksum (%d of %d)', [caught, tried]));
  c[100] := $AA;
  Check(DecodeData(c, 0, sec, back) = grCode, 'a byte that is no code is caught');
  c := nil;
  EncodeData(9, buf, c);
  c[High(c)] := $AB;
  Check(DecodeData(c, 0, sec, back) = grEndMarks, 'a bad bit slip mark is caught');
  c[0] := $D4;
  Check(DecodeData(c, 0, sec, back) = grMarks, 'a bad data mark is caught');
end;

{ A whole disk to codes and back again. }
procedure RoundTripDisk(Img: TSonyImage; const What: string);
var blank: TSonyImage; side, tr, n, total: Integer; codes: TBytes; ok: Boolean;
    order: array[0..11] of Integer;
begin
  blank := TSonyImage.Create;
  SetLength(blank.Data, Length(Img.Data));
  SetLength(blank.Tags, Length(Img.Tags));
  total := 0; ok := True;
  for side := 0 to Img.Sides - 1 do
    for tr := 0 to TRACKS_PER_SIDE - 1 do
    begin
      codes := EncodeTrack(Img, side, tr);
      n := DecodeTrack(codes, blank, side, tr);
      if n <> SectorsPerTrack(tr) then ok := False;
      Inc(total, n);
      { interleave: the second address field on the track is sector half }
      if (tr = 0) and (side = 0) then
      begin
        InterleaveOrder(12, order);
        Check((order[0] = 0) and (order[1] = 6) and (order[2] = 1) and (order[11] = 11),
          '12 sectors: 0 6 1 7 ... 5 11');
        InterleaveOrder(9, order);
        Check((order[1] = 5) and (order[8] = 4), '9 sectors: 0 5 1 6 2 7 3 8 4');
        { per sector: 6 sync, 10 address, 5 sync, the data field }
        Check(codes[6 + GCR_ADDR_FIELD + 5 + GCR_DATA_FIELD + 6 + 4] = NIBL[6],
          'the second sector laid down on track 0 is sector 6');
      end;
    end;
  Check(ok and (total = Img.BlockCount), Format('%s: %d sectors decoded', [What, total]));
  Check(CompareMem(@blank.Data[0], @Img.Data[0], Length(Img.Data)), What + ': data identical');
  if Length(Img.Tags) > 0 then
    Check(CompareMem(@blank.Tags[0], @Img.Tags[0], Length(Img.Tags)), What + ': tags identical');
  { a track of 12 sectors fits a revolution: the outer zone holds about
    12 x 730 codes at 2 us a bit (8 us a code) in 200 ms at 394 rpm }
  codes := EncodeTrack(Img, 0, 0);
  Check(Length(codes) * 8 < 152000, Format('track 0 is %d codes, under one revolution', [Length(codes)]));
  blank.Free;
end;

procedure Vector8Disks;
const DISK1 = 'build/disks/tosec/LisaOffice-Disk1of5.image';
var img: TSonyImage; i: Integer;
begin
  Section := 'GCR codec vectors 8';
  if FileExists(DISK1) then
  begin
    img := TSonyImage.LoadFromFile(DISK1);
    RoundTripDisk(img, 'Office System disk 1');
    img.Free;
  end
  else Check(False, 'missing ' + DISK1 + ' (run make gcrtest, which unpacks the TOSEC set)');
  img := TSonyImage.Create;
  SetLength(img.Data, 1600 * BYTES_PER_SECTOR);
  SetLength(img.Tags, 1600 * TAG_BYTES);
  for i := 0 to High(img.Data) do img.Data[i] := Byte(i * 131 + i shr 9);
  for i := 0 to High(img.Tags) do img.Tags[i] := Byte(i * 7);
  RoundTripDisk(img, 'two-sided 800K pattern disk');
  img.Free;
end;

begin
  Vector1Table;
  Vector2Address;
  DataVectors;
  Vector7Corruption;
  Vector8Disks;
  if Failures = 0 then WriteLn(Format('gcrtest: all %d checks passed', [Checks]))
  else
  begin
    WriteLn(Format('gcrtest: %d of %d checks failed', [Failures, Checks]));
    Halt(1);
  end;
end.
