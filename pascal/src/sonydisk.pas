{ sonydisk.pas - Apple DiskCopy 4.2 images of Lisa Sony 3.5" disks.

  Port of lisa_emu/io/sony_disk.py. Geometry [C] from the Lisa OS source
  (OS/SOURCE-SONYASM.TEXT): 80 tracks per side, 12/11/10/9/8 sectors per
  track in zones of 16 tracks, 800 blocks per side, 512 data bytes and a
  12-byte tag per block.

  DC42 header (84 bytes, big-endian): name length, name[63], data size,
  tag size, data checksum, tag checksum, encoding, format, magic $0100.
  Data follows the header, then the tags.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit sonydisk;

{$mode objfpc}{$H+}{$R-}{$Q-}

interface

uses SysUtils, Classes;

const
  BYTES_PER_SECTOR = 512;
  TAG_BYTES = 12;
  TRACKS_PER_SIDE = 80;
  BLOCKS_PER_SIDE = 800;

type
  ESonyDisk = class(Exception);

  TSonyImage = class
  public
    Name: string;
    Data: array of Byte;
    Tags: array of Byte;
    constructor LoadFromFile(const Path: string);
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

function SectorsPerTrack(Track: Integer): Integer;
{ -1 when side, track or sector is out of range for the disk. }
function AddressToBlock(Side, Track, Sector, Sides: Integer): Integer;

implementation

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
  Result := Side * BLOCKS_PER_SIDE;
  for t := 0 to Track - 1 do Inc(Result, SectorsPerTrack(t));
  Inc(Result, Sector);
end;

function BE32(const B: array of Byte; Off: Integer): LongWord;
begin
  Result := (LongWord(B[Off]) shl 24) or (LongWord(B[Off + 1]) shl 16) or
            (LongWord(B[Off + 2]) shl 8) or B[Off + 3];
end;

constructor TSonyImage.LoadFromFile(const Path: string);
var f: TFileStream; raw: array of Byte; dataSize, tagSize: LongWord; n: Int64;
begin
  inherited Create;
  f := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
  try
    n := f.Size;
    SetLength(raw, n);
    if n > 0 then f.ReadBuffer(raw[0], n);
  finally
    f.Free;
  end;
  if (n >= 84) and (raw[82] = 1) and (raw[83] = 0) then
  begin
    if raw[0] > 63 then raise ESonyDisk.Create('DC42: bad name length');
    SetLength(Name, raw[0]);
    if raw[0] > 0 then Move(raw[1], Name[1], raw[0]);
    dataSize := BE32(raw, 64);
    tagSize := BE32(raw, 68);
    if n < 84 + Int64(dataSize) + tagSize then raise ESonyDisk.Create('DC42: truncated');
    if dataSize mod BYTES_PER_SECTOR <> 0 then raise ESonyDisk.Create('DC42: data not sector-aligned');
    SetLength(Data, dataSize);
    Move(raw[84], Data[0], dataSize);
    SetLength(Tags, tagSize);
    if tagSize > 0 then Move(raw[84 + dataSize], Tags[0], tagSize);
  end
  else
  begin
    { raw 400K/800K, optionally followed by 12-byte tags }
    Name := ExtractFileName(Path);
    case n of
      409600, 819200: begin dataSize := n; tagSize := 0; end;
      419200: begin dataSize := 409600; tagSize := 9600; end;
      838400: begin dataSize := 819200; tagSize := 19200; end;
    else
      raise ESonyDisk.CreateFmt('unsupported raw Sony image size: %d', [n]);
    end;
    SetLength(Data, dataSize);
    Move(raw[0], Data[0], dataSize);
    SetLength(Tags, tagSize);
    if tagSize > 0 then Move(raw[dataSize], Tags[0], tagSize);
  end;
end;

function TSonyImage.BlockCount: Integer;
begin
  Result := Length(Data) div BYTES_PER_SECTOR;
end;

function TSonyImage.Sides: Integer;
begin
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
  if Length(Tags) = 0 then Exit(True);
  Result := (Block >= 0) and (Block < BlockCount);
  if Result then Move(Tags[Block * TAG_BYTES], Buf[0], TAG_BYTES);
end;

function TSonyImage.WriteBlock(Block: Integer; const Buf, Tag: array of Byte): Boolean;
begin
  Result := (Block >= 0) and (Block < BlockCount);
  if not Result then Exit;
  Move(Buf[0], Data[Block * BYTES_PER_SECTOR], BYTES_PER_SECTOR);
  if Length(Tags) > 0 then Move(Tag[0], Tags[Block * TAG_BYTES], TAG_BYTES);
end;

end.
