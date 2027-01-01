{ sonydisk.pas - Apple DiskCopy 4.2 images of Lisa floppy disks: the
  Sony 3.5" disks of the Lisa 2 and the Twiggy (FileWare) 5.25" disks of
  the Lisa 1.

  Port of lisa_emu/io/sony_disk.py. Sony geometry [C] from the Lisa OS
  source (OS/SOURCE-SONYASM.TEXT): 80 tracks per side, 12/11/10/9/8
  sectors per track in zones of 16 tracks, 800 blocks per side, 512 data
  bytes and a 12-byte tag per block.

  Twiggy geometry [C] from the OS Twiggy driver (OS/source-twiggy.text,
  INIT_TWIGGLOB) and the loader's track table (OS/source-LDTWIG.TEXT,
  first_block): 46 tracks per side, two sides, 22 down to 15 sectors per
  track (tracks 0-3: 22, 4-10: 21, 11-16: 20, 17-22: 19, 23-28: 18,
  29-34: 17, 35-41: 16, 42-45: 15), 851 blocks per side, 1702 in all.
  A Twiggy image is 1702 blocks, in physical order: side 0 tracks 0-45,
  then side 1 tracks 0-45, sectors in order within a track [C: checked on
  the bitsavers images, whose tags give consecutive file pages under this
  order and not under the OS's block order; the OS sparing table is found
  on side 1 track 23 as the driver expects]. The OS numbers its blocks
  differently (side 1 tracks run 45 down to 0, track 23 of side 1 is kept
  for spares) and converts them to side/track/sector itself, so the
  controller and this unit only ever see physical addresses.

  DC42 header (84 bytes, big-endian): name length, name[63], data size,
  tag size, data checksum, tag checksum, encoding, format, magic $0100.
  Data follows the header, then the tags. The checksums [C: DiskCopy 4.2
  format notes; every TOSEC and bitsavers image checked]: for each
  big-endian word, add it to a 32-bit sum, then rotate the sum right one
  bit. The tag checksum leaves out the first 12 tag bytes (block 0's
  tag). Encoding: 0 for a 400K GCR disk, 1 for 800K, $54 a Twiggy (the
  bitsavers images); format: 2 one-sided, $22 two-sided.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit sonydisk;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

uses savestate, SysUtils, Classes;

const
  { The sizes of a sector, and the shape of the two kinds of disk. }
  BYTES_PER_SECTOR = 512;
  TAG_BYTES = 12;
  TRACKS_PER_SIDE = 80;
  BLOCKS_PER_SIDE = 800;
  TWIGGY_TRACKS = 46;
  TWIGGY_BLOCKS_PER_SIDE = 851;
  TWIGGY_BLOCKS = 2 * TWIGGY_BLOCKS_PER_SIDE;

type
  { Raised for a file that is not a usable image. }
  ESonyDisk = class(Exception);

  TSonyImage = class
  public
    { The disk's name from the header, its sectors one after the other, and
      their tags in the same order. }
    Name: string;
    Data: array of Byte;
    Tags: array of Byte;
    { A Twiggy disk (1702 blocks); otherwise a Sony disk. }
    Twiggy: Boolean;
    { Read from a DC42 file (else a raw image), with its header fields. }
    IsDC42: Boolean;
    DataChecksum, TagChecksum: LongWord;
    Encoding, Format: Byte;
    { The header as read (the name field's padding is kept as it was) and
      any bytes after the tags, so an image saved unchanged is the file
      read, byte for byte. }
    RawHeader: array[0..83] of Byte;
    HaveRawHeader: Boolean;
    Trailer: array of Byte;
    { The file it was read from (for saving it back), whether a block has
      been written since it was read or saved, and whether it is
      write-protected (the controller then refuses writes and formats,
      as a disk with its tab open). }
    Path: string;
    Dirty: Boolean;
    WriteProtected: Boolean;
    constructor LoadFromFile(const APath: string);
    { A blank (all zero) DC42 Sony disk: one side (400K) or two (800K). }
    constructor CreateBlank(ASides: Integer; const AName: string);
    { The header's checksums match the data and tags. }
    procedure SyncState(S: TStateIO);
    function ChecksumsOk: Boolean;
    { Writes the image back: a DC42 file (header rebuilt, checksums
      recomputed) when it was read from one, else raw data then tags.
      Written to a temporary file and renamed over FileName, so a failed write
      leaves the old file. }
    procedure SaveToFile(const FileName: string);
    { A blank Twiggy disk (all zeros), for tests. }
    constructor CreateTwiggy;
    { The block at side/track/sector in this disk's geometry, or -1. }
    function BlockAt(Side, Track, Sector: Integer): Integer;
    function BlockCount: Integer;
    function Sides: Integer;
    { False when the block is out of range. }
    function ReadBlock(Block: Integer; out Buf: array of Byte): Boolean;
    { Zeros when the image has no tags. }
    function ReadTag(Block: Integer; out Buf: array of Byte): Boolean;
    { Changes the image in memory only (the file is not rewritten). The
      tag is dropped when the image has no tags. }
    function WriteBlock(Block: Integer; const Buf, Tag: array of Byte): Boolean;
  end;

{ Sectors on a track of a Sony disk. }
function SectorsPerTrack(Track: Integer): Integer;
{ The DC42 checksum of Len bytes from B[Start]. }
function DC42Checksum(const B: array of Byte; Start, Len: Integer): LongWord;
{ -1 when side, track or sector is out of range for the disk. }
function AddressToBlock(Side, Track, Sector, Sides: Integer): Integer;
function TwiggySectorsPerTrack(Track: Integer): Integer;
{ -1 when side, track or sector is out of range. }
function TwiggyAddressToBlock(Side, Track, Sector: Integer): Integer;

implementation

{ The Twiggy drive turns slower near the edge, where a track is longer and
  holds more. }
function TwiggySectorsPerTrack(Track: Integer): Integer;
begin
  case Track of
    0..3: Result := 22;
    4..10: Result := 21;
    11..16: Result := 20;
    17..22: Result := 19;
    23..28: Result := 18;
    29..34: Result := 17;
    35..41: Result := 16;
    42..45: Result := 15;
  else
    Result := 0;
  end;
end;

{ Blocks count through side 0 from track 0, then through side 1. }
function TwiggyAddressToBlock(Side, Track, Sector: Integer): Integer;
var t: Integer;
begin
  if (Side < 0) or (Side > 1) then Exit(-1);
  if (Track < 0) or (Track >= TWIGGY_TRACKS) then Exit(-1);
  if (Sector < 0) or (Sector >= TwiggySectorsPerTrack(Track)) then Exit(-1);
  Result := Side * TWIGGY_BLOCKS_PER_SIDE;
  for t := 0 to Track - 1 do Inc(Result, TwiggySectorsPerTrack(t));
  Inc(Result, Sector);
end;

{ The Sony's five speed zones of 16 tracks. }
function SectorsPerTrack(Track: Integer): Integer;
begin
  if Track <= 15 then Result := 12
  else if Track <= 31 then Result := 11
  else if Track <= 47 then Result := 10
  else if Track <= 63 then Result := 9
  else Result := 8;
end;

function AddressToBlock(Side, Track, Sector, Sides: Integer): Integer;
var t: Integer;
begin
  if (Side < 0) or (Side > 1) or ((Sides = 1) and (Side <> 0)) then Exit(-1);
  if (Track < 0) or (Track >= TRACKS_PER_SIDE) then Exit(-1);
  if (Sector < 0) or (Sector >= SectorsPerTrack(Track)) then Exit(-1);
  { [S] A one-sided disk is track after track.  A two-sided (800K) one is
    in the Mac's order, the order of DiskCopy images: each cylinder's side 0
    then its side 1 (Inside Macintosh IV, "The Disk Driver"). }
  Result := 0;
  for t := 0 to Track - 1 do Inc(Result, Sides * SectorsPerTrack(t));
  Inc(Result, Side * SectorsPerTrack(Track) + Sector);
end;

{ Also used for the header fields of saved images. }
function DC42Checksum(const B: array of Byte; Start, Len: Integer): LongWord;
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

{ A big-endian 32-bit number. }
function BE32(const B: array of Byte; Off: Integer): LongWord;
begin
  Result := (LongWord(B[Off]) shl 24) or (LongWord(B[Off + 1]) shl 16) or
            (LongWord(B[Off + 2]) shl 8) or B[Off + 3];
end;

{ Reads a whole image file: DC42 if the magic number is there, else a raw
  image recognised by its size. }
constructor TSonyImage.LoadFromFile(const APath: string);
var f: TFileStream; raw: array of Byte; dataSize, tagSize: LongWord; n: Int64;
begin
  inherited Create;
  Path := APath;
  f := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
  try
    n := f.Size;
    SetLength(raw, n);
    if n > 0 then f.ReadBuffer(raw[0], n);
  finally
    f.Free;
  end;
  { The magic word $0100 at offset 82. }
  if (n >= 84) and (raw[82] = 1) and (raw[83] = 0) then
  begin
    if raw[0] > 63 then raise ESonyDisk.Create('DC42: bad name length');
    SetLength(Name, raw[0]);
    if raw[0] > 0 then Move(raw[1], Name[1], raw[0]);
    { The header's sizes and checksums. }
    dataSize := BE32(raw, 64);
    tagSize := BE32(raw, 68);
    IsDC42 := True;
    DataChecksum := BE32(raw, 72);
    TagChecksum := BE32(raw, 76);
    Encoding := raw[80];
    Format := raw[81];
    Move(raw[0], RawHeader[0], 84);
    HaveRawHeader := True;
    { Keep anything after the tags, to write it back unchanged. }
    if n > 84 + Int64(dataSize) + tagSize then
    begin
      SetLength(Trailer, n - (84 + Int64(dataSize) + tagSize));
      Move(raw[84 + dataSize + tagSize], Trailer[0], Length(Trailer));
    end;
    if n < 84 + Int64(dataSize) + tagSize then raise ESonyDisk.Create('DC42: truncated');
    if dataSize mod BYTES_PER_SECTOR <> 0 then raise ESonyDisk.Create('DC42: data not sector-aligned');
    { The sectors follow the header, the tags follow the sectors. }
    SetLength(Data, dataSize);
    Move(raw[84], Data[0], dataSize);
    SetLength(Tags, tagSize);
    if tagSize > 0 then Move(raw[84 + dataSize], Tags[0], tagSize);
    { encoding byte $54 marks a Twiggy image; 1702 blocks is a Twiggy disk
      whatever the header says }
    Twiggy := (dataSize = TWIGGY_BLOCKS * BYTES_PER_SECTOR) or (raw[80] = $54);
    if Twiggy and (dataSize <> TWIGGY_BLOCKS * BYTES_PER_SECTOR) then
      raise ESonyDisk.CreateFmt('DC42: Twiggy image of %d bytes, not %d',
        [dataSize, TWIGGY_BLOCKS * BYTES_PER_SECTOR]);
  end
  else
  begin
    { raw 400K/800K, optionally followed by 12-byte tags }
    Name := ExtractFileName(Path);
    { One-sided and two-sided Sony, and Twiggy, each without and with tags. }
    case n of
      409600, 819200: begin dataSize := n; tagSize := 0; end;
      419200: begin dataSize := 409600; tagSize := 9600; end;
      838400: begin dataSize := 819200; tagSize := 19200; end;
      871424: begin dataSize := 871424; tagSize := 0; Twiggy := True; end;
      891848: begin dataSize := 871424; tagSize := 20424; Twiggy := True; end;
    else
      raise ESonyDisk.CreateFmt('unsupported raw Sony image size: %d', [n]);
    end;
    SetLength(Data, dataSize);
    Move(raw[0], Data[0], dataSize);
    SetLength(Tags, tagSize);
    if tagSize > 0 then Move(raw[dataSize], Tags[0], tagSize);
  end;
end;

{ The tag checksum does not cover block 0's tag; a disk with no other tags has
  0 there. }
function TSonyImage.ChecksumsOk: Boolean;
begin
  if not IsDC42 then Exit(True);
  Result := DC42Checksum(Data, 0, Length(Data)) = DataChecksum;
  if Length(Tags) > TAG_BYTES then
    Result := Result and (DC42Checksum(Tags, TAG_BYTES, Length(Tags) - TAG_BYTES) = TagChecksum)
  else Result := Result and (TagChecksum = 0);
end;

procedure PutBE32(var B: array of Byte; Off: Integer; V: LongWord);
begin
  B[Off] := V shr 24; B[Off + 1] := V shr 16; B[Off + 2] := V shr 8; B[Off + 3] := V;
end;

{ Build the header, write everything to a new file, and rename that over the
  old one. }
procedure TSonyImage.SaveToFile(const FileName: string);
var hdr: array[0..83] of Byte; f: TFileStream; tmp: string; n: Integer;
begin
  tmp := FileName + '.saving';
  f := TFileStream.Create(tmp, fmCreate);
  try
    if IsDC42 then
    begin
      FillChar(hdr, SizeOf(hdr), 0);
      { The old name field is used as it was, unless the name changed. }
      if HaveRawHeader then Move(RawHeader[0], hdr[0], 64);
      n := Length(Name);
      if n > 63 then n := 63;
      if not HaveRawHeader or (n <> hdr[0]) or ((n > 0) and not CompareMem(@Name[1], @hdr[1], n)) then
      begin
        FillChar(hdr, 64, 0);
        hdr[0] := n;
        if n > 0 then Move(Name[1], hdr[1], n);
      end;
      { The checksums are made afresh from the contents. }
      DataChecksum := DC42Checksum(Data, 0, Length(Data));
      if Length(Tags) > TAG_BYTES then
        TagChecksum := DC42Checksum(Tags, TAG_BYTES, Length(Tags) - TAG_BYTES)
      else TagChecksum := 0;
      PutBE32(hdr, 64, Length(Data));
      PutBE32(hdr, 68, Length(Tags));
      PutBE32(hdr, 72, DataChecksum);
      PutBE32(hdr, 76, TagChecksum);
      hdr[80] := Encoding;
      hdr[81] := Format;
      hdr[82] := 1;
      hdr[83] := 0;
      f.WriteBuffer(hdr, SizeOf(hdr));
    end;
    if Length(Data) > 0 then f.WriteBuffer(Data[0], Length(Data));
    if Length(Tags) > 0 then f.WriteBuffer(Tags[0], Length(Tags));
    if IsDC42 and (Length(Trailer) > 0) then f.WriteBuffer(Trailer[0], Length(Trailer));
  finally
    f.Free;
  end;
  if FileExists(FileName) and not DeleteFile(FileName) then
    raise ESonyDisk.CreateFmt('cannot replace %s', [FileName]);
  if not RenameFile(tmp, FileName) then
    raise ESonyDisk.CreateFmt('cannot rename %s to %s', [tmp, FileName]);
  { Only saving to its own file makes the image clean. }
  if FileName = Path then Dirty := False;
end;

{ Marked as changed, so that a new disk is written to its file. }
constructor TSonyImage.CreateBlank(ASides: Integer; const AName: string);
begin
  inherited Create;
  Name := AName;
  IsDC42 := True;
  if ASides = 2 then
  begin
    Encoding := 1; Format := $22;            { 800K GCR, two-sided }
  end
  else
  begin
    ASides := 1; Encoding := 0; Format := 2; { 400K GCR, one-sided }
  end;
  SetLength(Data, ASides * BLOCKS_PER_SIDE * BYTES_PER_SECTOR);
  SetLength(Tags, ASides * BLOCKS_PER_SIDE * TAG_BYTES);
  Dirty := True;
end;

constructor TSonyImage.CreateTwiggy;
begin
  inherited Create;
  Name := 'blank Twiggy';
  Twiggy := True;
  SetLength(Data, TWIGGY_BLOCKS * BYTES_PER_SECTOR);
  SetLength(Tags, TWIGGY_BLOCKS * TAG_BYTES);
end;

{ Side, track and sector to block number, by the kind of disk. }
function TSonyImage.BlockAt(Side, Track, Sector: Integer): Integer;
begin
  if Twiggy then Result := TwiggyAddressToBlock(Side, Track, Sector)
  else Result := AddressToBlock(Side, Track, Sector, Sides);
end;

function TSonyImage.BlockCount: Integer;
begin
  Result := Length(Data) div BYTES_PER_SECTOR;
end;

{ One side of a Sony disk is 800 blocks. }
function TSonyImage.Sides: Integer;
begin
  if Twiggy then Exit(2);
  if BlockCount > BLOCKS_PER_SIDE then Result := 2 else Result := 1;
end;

function TSonyImage.ReadBlock(Block: Integer; out Buf: array of Byte): Boolean;
begin
  Result := (Block >= 0) and (Block < BlockCount);
  if Result then Move(Data[Block * BYTES_PER_SECTOR], Buf[0], BYTES_PER_SECTOR);
end;

function TSonyImage.ReadTag(Block: Integer; out Buf: array of Byte): Boolean;
begin
  FillChar(Buf[0], TAG_BYTES, 0);
  Result := (Block >= 0) and (Block < BlockCount);
  { a DC42 header can give fewer tag bytes than blocks; the rest read as 0 }
  if Result and (Int64(Block + 1) * TAG_BYTES <= Length(Tags)) then
    Move(Tags[Block * TAG_BYTES], Buf[0], TAG_BYTES);
end;

{ Tags are written only if the image has room for them. }
function TSonyImage.WriteBlock(Block: Integer; const Buf, Tag: array of Byte): Boolean;
begin
  Result := (Block >= 0) and (Block < BlockCount);
  if not Result then Exit;
  Move(Buf[0], Data[Block * BYTES_PER_SECTOR], BYTES_PER_SECTOR);
  if Int64(Block + 1) * TAG_BYTES <= Length(Tags) then
    Move(Tag[0], Tags[Block * TAG_BYTES], TAG_BYTES);
  Dirty := True;
end;

{ The whole disk is part of the state, with its file name. }
procedure TSonyImage.SyncState(S: TStateIO);
var n: Integer;
begin
  S.Section('floppy');
  S.Str(Name); S.Str(Path);
  n := S.Len(Length(Data));
  if not S.Saving then SetLength(Data, n);
  if n > 0 then S.Block(Data[0], n);
  n := S.Len(Length(Tags));
  if not S.Saving then SetLength(Tags, n);
  if n > 0 then S.Block(Tags[0], n);
  S.Bool(Twiggy); S.Bool(IsDC42); S.L(DataChecksum); S.L(TagChecksum);
  S.B(Encoding); S.B(Format);
  S.Block(RawHeader, SizeOf(RawHeader)); S.Bool(HaveRawHeader);
  n := S.Len(Length(Trailer));
  if not S.Saving then SetLength(Trailer, n);
  if n > 0 then S.Block(Trailer[0], n);
  S.Bool(Dirty); S.Bool(WriteProtected);
end;

end.
