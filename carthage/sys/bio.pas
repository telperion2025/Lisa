{ bio.pas - the buffer cache (roadmap step 930): file system blocks of
  1024 bytes (two ProFile sectors) kept in memory, least recently used
  first out, with delayed writes that sync (every 30 seconds, and at
  shutdown) puts on the disk.

  The disk driver polls and never sleeps, so a block is never half read
  when another process looks at it, and the cache needs no busy flag.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit bio;

{$mode objfpc}{$H-}{$R-}{$Q-}

interface

uses kern;

type
  PBuf = ^TBuf;
  TBuf = record
    blkno: LongInt;           { file system block, -1 none }
    valid, dirty: Boolean;
    refs: LongInt;
    lru: LongWord;
    data: array[0..BSIZE - 1] of Byte;
  end;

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

function bioerror: Boolean;
begin
  Result := ioerr;
  ioerr := False;
end;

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

function getblk(blk: LongInt): PBuf;
var i, victim: LongInt; bp: PBuf;
begin
  Inc(lruclock);
  for i := 0 to NBUF - 1 do
    if bufs[i].blkno = blk then
    begin
      bp := @bufs[i];
      Inc(bp^.refs);
      bp^.lru := lruclock;
      Exit(bp);
    end;
  victim := -1;
  for i := 0 to NBUF - 1 do
    if (bufs[i].refs = 0) and ((victim < 0) or (bufs[i].lru < bufs[victim].lru)) then
      victim := i;
  if victim < 0 then panic('no free buffers');
  bp := @bufs[victim];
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

procedure bdwrite(bp: PBuf);
begin
  bp^.valid := True;
  bp^.dirty := True;
  brelse(bp);
end;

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
