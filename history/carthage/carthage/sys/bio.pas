{ bio.pas - the buffer cache (roadmap step 930): file system blocks of
  1024 bytes (two ProFile sectors) kept in memory, least recently used
  first out, with delayed writes that sync (every 30 seconds, and at
  shutdown) puts on the disk.

  The disk driver polls and never sleeps, so a block is never half read
  when another process looks at it, and the cache needs no busy flag.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit bio;

{$mode objfpc}{$H-}{$R-}{$Q-}

interface

uses kern;

type
  PBuf = ^TBuf;
  TBuf = record
    blkno: LongInt;           { file system block, -1 none }
    { valid: data holds what the block should; dirty: the disk does not have
      it yet. }
    valid, dirty: Boolean;
    { How many have the buffer in use; it can be given away only at 0. }
    refs: LongInt;
    { When it was last asked for, by lruclock. }
    lru: LongWord;
    data: array[0..BSIZE - 1] of Byte;
  end;

{ Set up the cache; read a block; get a buffer without reading; give it back;
  write now; write later; write everything. }
procedure binit;
function bread(blk: LongInt): PBuf;
function getblk(blk: LongInt): PBuf;
procedure brelse(bp: PBuf);
procedure bwrite(bp: PBuf);
procedure bdwrite(bp: PBuf);
procedure bflush;
function bioerror: Boolean;

var
  bufs: array[0..NBUF - 1] of TBuf;
  bufhits, bufmisses: LongInt;

implementation

uses machdep, hd, cons;

var
  lruclock: LongWord;
  ioerr: Boolean;

procedure binit;
var i: LongInt;
begin
  for i := 0 to NBUF - 1 do
  begin
    bufs[i].blkno := -1;
    bufs[i].valid := False;
    bufs[i].dirty := False;
    bufs[i].refs := 0;
  end;
end;

{ Was there a disk error since the last time this was asked? }
function bioerror: Boolean;
begin
  Result := ioerr;
  ioerr := False;
end;

{ One block is two sectors of the drive. }
procedure diskio(bp: PBuf; write: Boolean);
var sec: LongInt; r: LongInt;
begin
  sec := dlabel.dl_fsstart + bp^.blkno * SECPERBLK;
  if write then
  begin
    r := hdwrite(sec, @bp^.data[0]);
    if r = 0 then r := hdwrite(sec + 1, @bp^.data[512]);
  end
  else
  begin
    r := hdread(sec, @bp^.data[0]);
    if r = 0 then r := hdread(sec + 1, @bp^.data[512]);
  end;
  if r <> 0 then
  begin
    ioerr := True;
    kputs('hd: error on block ');
    kputdec(bp^.blkno);
    kputs(#10);
  end;
end;

{ The buffer for block blk, without reading the disk: the caller is going to
  fill it, or bread will. }
function getblk(blk: LongInt): PBuf;
var i, victim: LongInt; bp: PBuf;
begin
  Inc(lruclock);
  { Is it in the cache already? }
  for i := 0 to NBUF - 1 do
    if bufs[i].blkno = blk then
    begin
      bp := @bufs[i];
      Inc(bp^.refs);
      bp^.lru := lruclock;
      Exit(bp);
    end;
  { If not, take the buffer nobody has used for the longest time. }
  victim := -1;
  for i := 0 to NBUF - 1 do
    if (bufs[i].refs = 0) and ((victim < 0) or (bufs[i].lru < bufs[victim].lru)) then
      victim := i;
  if victim < 0 then panic('no free buffers');
  bp := @bufs[victim];
  { Its old contents must reach the disk first. }
  if bp^.dirty then
  begin
    diskio(bp, True);
    bp^.dirty := False;
  end;
  bp^.blkno := blk;
  bp^.valid := False;
  bp^.refs := 1;
  bp^.lru := lruclock;
  Result := bp;
end;

{ The block's contents, from the cache or from the disk. }
function bread(blk: LongInt): PBuf;
begin
  if (blk < 0) or (blk * SECPERBLK >= dlabel.dl_fssize) then
  begin
    kputs('bread: block ');
    kputdec(blk);
    panic(' out of range');
  end;
  Result := getblk(blk);
  if Result^.valid then
  begin
    Inc(bufhits);
    Exit;
  end;
  Inc(bufmisses);
  diskio(Result, False);
  Result^.valid := True;
end;

{ The caller is done with the buffer. }
procedure brelse(bp: PBuf);
begin
  if bp^.refs > 0 then Dec(bp^.refs);
end;

procedure bwrite(bp: PBuf);
begin
  bp^.valid := True;
  diskio(bp, True);
  bp^.dirty := False;
  brelse(bp);
end;

{ Only marked: the block is written by bflush or when its buffer is needed. }
procedure bdwrite(bp: PBuf);
begin
  bp^.valid := True;
  bp^.dirty := True;
  brelse(bp);
end;

{ Writes every changed block, for sync and shutdown. }
procedure bflush;
var i: LongInt;
begin
  for i := 0 to NBUF - 1 do
    if bufs[i].dirty then
    begin
      diskio(@bufs[i], True);
      bufs[i].dirty := False;
    end;
end;

end.
