{ disktest - floppy images (sonydisk.pas) and the controller's sector
  addressing (floppyctl.pas), one section per roadmap step:
    "M3 unit: DC42 header fields 2-8"
    "M3 unit: sector map consistency 4-8"
    "M3 unit: image write-back integrity 2-8"
  Real images: the TOSEC set unpacked to build/disks/tosec (make disktest
  does it) and, when present, the bitsavers MacWorks Plus 800K installer
  and Twiggy disks under $BITSAVERS (default ~/mirrors/bitsavers-lisa/bits).

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program disktest;

{$mode objfpc}{$H+}

uses SysUtils, Classes, sonydisk, floppyctl;

const
  TOSEC = 'build/disks/tosec/';

var
  Failures: Integer = 0;
  Checks: Integer = 0;
  Section: string;
  Bits: string;
  Tmp: string;
  F: TFloppyController;

{ Counts a check and reports it if it failed. }
procedure Check(Cond: Boolean; const What: string);
begin
  Inc(Checks);
  if not Cond then
  begin
    WriteLn('FAIL [', Section, ']: ', What);
    Inc(Failures);
  end;
end;

{ Something that could not be checked, or needs saying. }
procedure Note(const What: string);
begin
  WriteLn('note [', Section, ']: ', What);
end;

function ReadBin(const Path: string): TBytes;
var s: TFileStream;
begin
  s := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Result, s.Size);
    if s.Size > 0 then s.ReadBuffer(Result[0], s.Size);
  finally
    s.Free;
  end;
end;

procedure WriteBin(const Path: string; const B: TBytes);
var s: TFileStream;
begin
  s := TFileStream.Create(Path, fmCreate);
  try
    if Length(B) > 0 then s.WriteBuffer(B[0], Length(B));
  finally
    s.Free;
  end;
end;

{ Byte for byte the same. }
function SameFiles(const A, B: string): Boolean;
var x, y: TBytes;
begin
  x := ReadBin(A); y := ReadBin(B);
  Result := (Length(x) = Length(y)) and ((Length(x) = 0) or CompareMem(@x[0], @y[0], Length(x)));
end;

{ The unpacked TOSEC images, sorted by name. }
function TosecImages: TStringList;
var sr: TSearchRec;
begin
  Result := TStringList.Create;
  if FindFirst(TOSEC + '*.image', faAnyFile, sr) = 0 then
  begin
    repeat Result.Add(TOSEC + sr.Name) until FindNext(sr) <> 0;
    FindClose(sr);
  end;
  Result.Sort;
end;

{ True if loading these bytes as an image is refused. }
function LoadFails(const B: TBytes): Boolean;
var img: TSonyImage;
begin
  WriteBin(Tmp + 'bad.dc42', B);
  Result := False;
  try
    img := TSonyImage.LoadFromFile(Tmp + 'bad.dc42');
    img.Free;
  except
    on ESonyDisk do Result := True;
  end;
end;

{ ---- DC42 header fields ---- }

{ Each header field on every real disk, then with that field spoilt. }
procedure HeaderFields;
var list: TStringList; i: Integer; img: TSonyImage; raw, b: TBytes;
    allOk, allSize, allTags, allEnc, allName: Boolean; mw, tw: string;
begin
  list := TosecImages;
  try
    Check(list.Count = 30, Format('the TOSEC set unpacked: 30 disks (%d)', [list.Count]));
    allOk := True; allSize := True; allTags := True; allEnc := True; allName := True;
    for i := 0 to list.Count - 1 do
    begin
      img := TSonyImage.LoadFromFile(list[i]);
      if not img.IsDC42 then allOk := False;
      if img.Name <> '-not a Macintosh disk-' then allName := False;
      if (Length(img.Data) <> 409600) or (img.BlockCount <> 800) then allSize := False;
      if Length(img.Tags) <> 800 * TAG_BYTES then allTags := False;
      if (img.Encoding <> 0) or (img.Format <> 2) then allEnc := False;
      if not img.ChecksumsOk then
      begin
        allOk := False;
        Note('checksum mismatch in ' + list[i]);
      end;
      img.Free;
    end;
    Section := 'DC42 header fields 2';
    Check(allName, 'name: the TOSEC Lisa disks are all "-not a Macintosh disk-"');
    raw := ReadBin(list[0]);
    b := Copy(raw);
    b[0] := 64;
    Check(LoadFails(b), 'name length over 63 is refused');
    b := Copy(raw);
    b[0] := 0;
    WriteBin(Tmp + 'noname.dc42', b);
    img := TSonyImage.LoadFromFile(Tmp + 'noname.dc42');
    Check((img.Name = '') and (img.BlockCount = 800), 'an empty name is fine');
    img.Free;

    Section := 'DC42 header fields 3';
    Check(allSize, 'data size: 409600 bytes, 800 blocks, on every TOSEC disk');
    b := Copy(raw);
    b[67] := 1;                                  { 409601 }
    Check(LoadFails(b), 'a data size not a multiple of 512 is refused');
    b := Copy(raw);
    b[65] := $10;                                { far beyond the file }
    Check(LoadFails(b), 'a data size past the end of the file is refused');

    Section := 'DC42 header fields 4';
    Check(allTags, 'tag size: 12 bytes a block (9600) on every TOSEC disk');
    b := Copy(raw, 0, 84 + 409600);
    b[68] := 0; b[69] := 0; b[70] := 0; b[71] := 0;
    b[76] := 0; b[77] := 0; b[78] := 0; b[79] := 0;
    WriteBin(Tmp + 'notags.dc42', b);
    img := TSonyImage.LoadFromFile(Tmp + 'notags.dc42');
    SetLength(b, TAG_BYTES);
    img.ReadTag(5, b);
    Check((Length(img.Tags) = 0) and (b[0] = 0) and (b[11] = 0) and img.ChecksumsOk,
      'no tags: tags read as zeros, checksums still match');
    img.Free;

    Section := 'DC42 header fields 5';
    Check(allOk, 'data checksum matches on all 30 TOSEC disks');
    b := Copy(raw);
    b[84 + 1000] := b[84 + 1000] xor $01;
    WriteBin(Tmp + 'flip.dc42', b);
    img := TSonyImage.LoadFromFile(Tmp + 'flip.dc42');
    Check(not img.ChecksumsOk, 'one bit changed in the data fails the checksum');
    img.Free;
    Check(DC42Checksum(raw, 84, 409600) = ((LongWord(raw[72]) shl 24) or (LongWord(raw[73]) shl 16) or
      (LongWord(raw[74]) shl 8) or raw[75]), 'DC42Checksum gives the header''s value');

    Section := 'DC42 header fields 6';
    b := Copy(raw);
    b[84 + 409600 + 3] := b[84 + 409600 + 3] xor $FF;   { block 0's tag }
    WriteBin(Tmp + 'tag0.dc42', b);
    img := TSonyImage.LoadFromFile(Tmp + 'tag0.dc42');
    Check(img.ChecksumsOk, 'the tag checksum leaves out the first 12 tag bytes');
    img.Free;
    b := Copy(raw);
    b[84 + 409600 + 12] := b[84 + 409600 + 12] xor $01; { block 1's tag }
    WriteBin(Tmp + 'tag1.dc42', b);
    img := TSonyImage.LoadFromFile(Tmp + 'tag1.dc42');
    Check(not img.ChecksumsOk, 'a change in block 1''s tag fails it');
    img.Free;

    Section := 'DC42 header fields 7';
    Check(allEnc, 'encoding 0 (400K GCR), format 2 (one-sided) on every TOSEC disk');
    mw := Bits + 'macworksPlus/macworksplus_install.dc42';
    if FileExists(mw) then
    begin
      img := TSonyImage.LoadFromFile(mw);
      Check((img.Encoding = 1) and (img.Format = $22) and (img.Sides = 2) and img.ChecksumsOk,
        'MacWorks Plus installer: encoding 1 (800K), format $22, two sides');
      img.Free;
    end
    else Note('no ' + mw + ': 800K header not checked');
    tw := Bits + 'twiggy/t001_Office_System_I.dc42';
    if FileExists(tw) then
    begin
      img := TSonyImage.LoadFromFile(tw);
      Check(img.Twiggy and (img.Encoding = $54) and (img.BlockCount = TWIGGY_BLOCKS),
        Format('Twiggy Office System I: encoding $54, 1702 blocks (enc %.2x fmt %.2x)', [img.Encoding, img.Format]));
      Check(img.ChecksumsOk, 'Twiggy image checksums match');
      img.Free;
    end
    else Note('no ' + tw + ': Twiggy header not checked');

    Section := 'DC42 header fields 8';
    b := Copy(raw);
    b[82] := 2;
    Check(LoadFails(b), 'magic not $0100: not taken as DC42 (and no raw size fits)');
    b := Copy(raw, 0, 84 + 409600 + 100);
    Check(LoadFails(b), 'a file cut short in the tags is refused');
    b := Copy(raw, 0, 60);
    Check(LoadFails(b), 'a file shorter than the header is refused');
  finally
    list.Free;
  end;
end;

{ ---- sector maps ---- }

{ The 6504's byte N is at offset 1 + 2N. }
procedure Poke(N: Integer; V: Byte);
begin
  F.Write(1 + 2 * N, V);
end;

function Peek(N: Integer): Byte;
begin
  Result := F.Read(1 + 2 * N);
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

{ Waits for the controller's interrupt. }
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

{ One disk command from start to end; True if there was no error. }
function Rwts(Cmd, Side, Sector, Track: Byte): Boolean;
begin
  Poke(IOB_COMMAND, Cmd);
  Poke(IOB_DRIVE, $80);
  Poke(IOB_SIDE, Side);
  Poke(IOB_SECTOR, Sector);
  Poke(IOB_TRACK, Track);
  Result := Go($81) and (Peek(IOB_ERRSTAT) = 0) and WaitFdir and (Peek(IOB_ERRSTAT) = 0);
  Poke(IOB_COMMAND, $FF);
  Go($85);
end;

{ An image whose block b starts with b (big-endian) and has b in its tag. }
function Patterned(Blocks: Integer): TSonyImage;
var b: Integer;
begin
  Result := TSonyImage.Create;
  SetLength(Result.Data, Blocks * BYTES_PER_SECTOR);
  SetLength(Result.Tags, Blocks * TAG_BYTES);
  for b := 0 to Blocks - 1 do
  begin
    Result.Data[b * 512] := b shr 8; Result.Data[b * 512 + 1] := Byte(b);
    Result.Data[b * 512 + 511] := Byte(not b);
    Result.Tags[b * 12 + 4] := b shr 8; Result.Tags[b * 12 + 5] := Byte(b);
  end;
end;

{ Every address of each format must give a different block, and none may be
  left over. }
procedure SectorMaps;
var seen: array of Boolean; side, tr, sec, b, n, sides, total: Integer; ok: Boolean;
    img: TSonyImage;
begin
  Section := 'sector map consistency 4';
  SetLength(seen, 800);
  ok := True; n := 0;
  for tr := 0 to 79 do
    for sec := 0 to SectorsPerTrack(tr) - 1 do
    begin
      b := AddressToBlock(0, tr, sec, 1);
      if (b < 0) or (b >= 800) or seen[b] then ok := False else seen[b] := True;
      if b <> n then ok := False;           { one-sided: track after track }
      Inc(n);
    end;
  Check(ok and (n = 800), '400K: the 800 addresses map 1:1 onto blocks 0-799, in order');
  Check((AddressToBlock(0, 16, 0, 1) = 192) and (AddressToBlock(0, 32, 0, 1) = 368) and
        (AddressToBlock(0, 48, 0, 1) = 528) and (AddressToBlock(0, 64, 0, 1) = 672),
    'zone starts 192, 368, 528, 672 (OS SONYASM SNYENDT)');

  Section := 'sector map consistency 5';
  SetLength(seen, 0); SetLength(seen, 1600);
  ok := True; n := 0;
  for tr := 0 to 79 do
    for side := 0 to 1 do
      for sec := 0 to SectorsPerTrack(tr) - 1 do
      begin
        b := AddressToBlock(side, tr, sec, 2);
        if (b < 0) or (b >= 1600) or seen[b] or (b <> n) then ok := False else seen[b] := True;
        Inc(n);
      end;
  Check(ok and (n = 1600), '800K: cylinder by cylinder, side 0 then side 1, 1:1 onto 0-1599');
  Check((AddressToBlock(0, 80, 0, 2) = -1) and (AddressToBlock(2, 0, 0, 2) = -1) and
        (AddressToBlock(0, 79, 8, 2) = -1), 'out-of-range addresses give -1');

  Section := 'sector map consistency 6';
  SetLength(seen, 0); SetLength(seen, TWIGGY_BLOCKS);
  ok := True; total := 0;
  for side := 0 to 1 do
    for tr := 0 to TWIGGY_TRACKS - 1 do
      for sec := 0 to TwiggySectorsPerTrack(tr) - 1 do
      begin
        b := TwiggyAddressToBlock(side, tr, sec);
        if (b < 0) or (b >= TWIGGY_BLOCKS) or seen[b] or (b <> total) then ok := False else seen[b] := True;
        Inc(total);
      end;
  Check(ok and (total = TWIGGY_BLOCKS), 'Twiggy: 1702 addresses 1:1, side 0 then side 1');
  n := 0;
  for tr := 0 to TWIGGY_TRACKS - 1 do Inc(n, TwiggySectorsPerTrack(tr));
  Check(n = TWIGGY_BLOCKS_PER_SIDE, '851 blocks a side');

  Section := 'sector map consistency 7';
  img := Patterned(800);
  F := TFloppyController.Create;
  try
    F.Reset;
    F.InsertDisk(img);
    Poke(IOB_COMMAND, $80);
    Go($86);
    ok := True; n := 0;
    for tr := 0 to 79 do
      for sec := 0 to SectorsPerTrack(tr) - 1 do
      begin
        b := AddressToBlock(0, tr, sec, 1);
        if not Rwts(0, 0, sec, tr) then ok := False
        else if (Peek(BUF_DATA) <> b shr 8) or (Peek(BUF_DATA + 1) <> Byte(b)) or
                (Peek(BUF_DATA + 511) <> Byte(not b)) or (Peek(BUF_TAG + 5) <> Byte(b)) then ok := False;
        Inc(n);
      end;
    Check(ok and (n = 800), 'all 800 sectors read through the controller give their blocks, tags too');
  finally
    F.Free;
    img.Free;
  end;

  Section := 'sector map consistency 8';
  img := Patterned(1600);
  F := TFloppyController.Create;
  try
    F.DoubleSided := True;
    F.Reset;
    F.InsertDisk(img);
    Poke(IOB_COMMAND, $80);
    Go($86);
    ok := True; n := 0;
    for side := 0 to 1 do
      for tr := 0 to 79 do
        for sec := 0 to SectorsPerTrack(tr) - 1 do
        begin
          b := AddressToBlock(side, tr, sec, 2);
          if not Rwts(0, side, sec, tr) then ok := False
          else if (Peek(BUF_DATA) <> b shr 8) or (Peek(BUF_DATA + 1) <> Byte(b)) then ok := False;
          Inc(n);
        end;
    Check(ok and (n = 1600), 'all 1600 sectors of an 800K disk read through the controller');
    sides := img.Sides;
    Check(sides = 2, 'an 1600-block image is two-sided');
  finally
    F.Free;
    img.Free;
  end;
end;

{ ---- write-back ---- }

{ Load, save and compare: an image must come back as it was, or with just the
  change made to it. }
procedure WriteBack;
var list: TStringList; i: Integer; img, img2: TSonyImage; ok: Boolean;
    data, tag, back: array of Byte; raw: TBytes; path: string;
begin
  list := TosecImages;
  try
    Section := 'image write-back integrity 2';
    ok := list.Count > 0;
    for i := 0 to list.Count - 1 do
    begin
      img := TSonyImage.LoadFromFile(list[i]);
      img.SaveToFile(Tmp + 'same.dc42');
      img.Free;
      if not SameFiles(list[i], Tmp + 'same.dc42') then
      begin
        ok := False;
        Note('differs after save: ' + list[i]);
      end;
    end;
    Check(ok, 'every TOSEC disk saved unchanged is byte-identical to the file read');

    Section := 'image write-back integrity 3';
    img := TSonyImage.LoadFromFile(list[0]);
    SetLength(data, 512); SetLength(tag, 12); SetLength(back, 512);
    for i := 0 to 511 do data[i] := Byte(i * 3 + 1);
    for i := 0 to 11 do tag[i] := $A0 + i;
    Check(img.WriteBlock(437, data, tag), 'block 437 written in memory');
    Check(not img.WriteBlock(800, data, tag), 'block 800 refused');
    img.SaveToFile(Tmp + 'w.dc42');
    img2 := TSonyImage.LoadFromFile(Tmp + 'w.dc42');
    img2.ReadBlock(437, back);
    Check(CompareMem(@back[0], @data[0], 512), 'the block is in the saved file');
    img2.ReadTag(437, back);
    Check(CompareMem(@back[0], @tag[0], 12), 'and its tag');
    Check(img2.ChecksumsOk, 'the saved header''s checksums are recomputed and match');
    Check(CompareMem(@img2.Data[0], @img.Data[0], Length(img.Data)), 'every other block unchanged');
    Check((img2.Name = img.Name) and (img2.Encoding = img.Encoding) and (img2.Format = img.Format),
      'name, encoding and format kept');
    img.Free; img2.Free;

    Section := 'image write-back integrity 4';
    SetLength(raw, 419200);
    for i := 0 to High(raw) do raw[i] := Byte(i * 7 + i shr 12);
    WriteBin(Tmp + 'raw.img', raw);
    img := TSonyImage.LoadFromFile(Tmp + 'raw.img');
    img.SaveToFile(Tmp + 'raw2.img');
    Check(SameFiles(Tmp + 'raw.img', Tmp + 'raw2.img'), 'raw 400K with tags: saved byte-identical');
    img.Free;
    SetLength(raw, 409600);
    WriteBin(Tmp + 'raw.img', raw);
    img := TSonyImage.LoadFromFile(Tmp + 'raw.img');
    img.SaveToFile(Tmp + 'raw2.img');
    Check(SameFiles(Tmp + 'raw.img', Tmp + 'raw2.img') and not img.IsDC42,
      'raw 400K without tags: saved byte-identical, no header added');
    img.Free;

    Section := 'image write-back integrity 5';
    path := Bits + 'macworksPlus/macworksplus_install.dc42';
    if FileExists(path) then
    begin
      img := TSonyImage.LoadFromFile(path);
      img.SaveToFile(Tmp + 'mw.dc42');
      Check(SameFiles(path, Tmp + 'mw.dc42'), '800K DC42 (MacWorks Plus installer) saved byte-identical');
      img.Free;
    end
    else
    begin
      img := Patterned(1600);
      img.IsDC42 := True; img.Encoding := 1; img.Format := $22; img.Name := 'pattern';
      img.SaveToFile(Tmp + 'mw.dc42');
      img2 := TSonyImage.LoadFromFile(Tmp + 'mw.dc42');
      img2.SaveToFile(Tmp + 'mw2.dc42');
      Check(SameFiles(Tmp + 'mw.dc42', Tmp + 'mw2.dc42') and img2.ChecksumsOk, '800K DC42 saved and resaved identical');
      img.Free; img2.Free;
    end;

    Section := 'image write-back integrity 6';
    path := Bits + 'twiggy/t001_Office_System_I.dc42';
    if FileExists(path) then
    begin
      img := TSonyImage.LoadFromFile(path);
      img.SaveToFile(Tmp + 'tw.dc42');
      Check(SameFiles(path, Tmp + 'tw.dc42'), 'Twiggy DC42 (Office System I) saved byte-identical');
      img.Free;
    end
    else
    begin
      img := TSonyImage.CreateTwiggy;
      img.SaveToFile(Tmp + 'tw.img');
      img2 := TSonyImage.LoadFromFile(Tmp + 'tw.img');
      Check(img2.Twiggy and (img2.BlockCount = TWIGGY_BLOCKS), 'blank Twiggy saved raw and read back');
      img.Free; img2.Free;
    end;

    Section := 'image write-back integrity 7';
    img := TSonyImage.LoadFromFile(list[0]);
    F := TFloppyController.Create;
    try
      F.Reset;
      F.InsertDisk(img);
      Poke(IOB_COMMAND, $80);
      Go($86);
      for i := 0 to 511 do Poke(BUF_DATA + i, Byte(i xor $5A));
      for i := 0 to 11 do Poke(BUF_TAG + i, Byte($30 + i));
      Check(Rwts(1, 0, 3, 40), 'controller write: track 40 sector 3');
      img.SaveToFile(Tmp + 'ctl.dc42');
      img2 := TSonyImage.LoadFromFile(Tmp + 'ctl.dc42');
      img2.ReadBlock(AddressToBlock(0, 40, 3, 1), back);
      ok := True;
      for i := 0 to 511 do if back[i] <> Byte(i xor $5A) then ok := False;
      Check(ok and img2.ChecksumsOk, 'the sector the 6504 wrote is in the saved image, checksums good');
      img2.ReadTag(AddressToBlock(0, 40, 3, 1), back);
      Check((back[0] = $30) and (back[11] = $3B), 'with its tag');
      img2.Free;
    finally
      F.Free;
      img.Free;
    end;

    Section := 'image write-back integrity 8';
    { a save replaces the whole file, never appends or leaves a tail }
    SetLength(raw, 2000000);
    WriteBin(Tmp + 'big.dc42', raw);
    img := TSonyImage.LoadFromFile(list[1]);
    img.SaveToFile(Tmp + 'big.dc42');
    Check(SameFiles(list[1], Tmp + 'big.dc42'), 'saving over a larger file leaves exactly the image');
    Check(not FileExists(Tmp + 'big.dc42.saving'), 'no temporary file left behind');
    ok := False;
    try
      img.SaveToFile(Tmp + 'no/such/dir/x.dc42');
    except
      on Exception do ok := True;
    end;
    Check(ok and not FileExists(Tmp + 'no/such/dir/x.dc42'), 'a save that cannot be written raises');
    img.Free;
  finally
    list.Free;
  end;
end;

{ Where the real images are, and a folder of our own for the files made here. }
begin
  Bits := GetEnvironmentVariable('BITSAVERS');
  if Bits = '' then Bits := GetEnvironmentVariable('HOME') + '/mirrors/bitsavers-lisa/bits';
  Bits := IncludeTrailingPathDelimiter(Bits);
  Tmp := IncludeTrailingPathDelimiter(GetTempDir) + 'disktest-' + IntToStr(GetProcessID) + '/';
  ForceDirectories(Tmp);
  HeaderFields;
  SectorMaps;
  WriteBack;
  if Failures = 0 then WriteLn(Format('disktest: all %d checks passed', [Checks]))
  else
  begin
    WriteLn(Format('disktest: %d of %d checks failed', [Failures, Checks]));
    Halt(1);
  end;
end.
