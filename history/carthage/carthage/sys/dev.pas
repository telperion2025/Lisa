{ dev.pas - the character device switch. A device inode keeps its device
  number (major * 256 + minor) in its first block pointer.

    0  console        /dev/console (the screen and keyboard)
    1  serial ports   /dev/ttya (minor 0), /dev/ttyb (minor 1)
    2  memory         /dev/mem (0), /dev/null (2), /dev/zero (3)
    3  hard disk      /dev/rhd0: the file system, in 1024-byte blocks
    4  /dev/tty       the process's controlling terminal
    5  printer        /dev/lp: serial port A, bytes sent as they are

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit dev;

{$mode objfpc}{$H-}{$R-}{$Q-}

interface

uses kern, sysent;

function devopen(rdev: LongInt; flag: LongInt): LongInt;
procedure devclose(rdev: LongInt; flag: LongInt);
function devread(rdev: LongInt; ua: LongWord; n, off, flag: LongInt; var done: LongInt): LongInt;
function devwrite(rdev: LongInt; ua: LongWord; n, off, flag: LongInt; var done: LongInt): LongInt;
function devioctl(rdev: LongInt; cmd: LongWord; ua: LongWord): LongInt;
function devtty(rdev: LongInt): PTty;

implementation

uses machdep, tty, bio;

var
  zeros: array[0..255] of Byte;

{ The terminal a device number stands for, or nil. }
function devtty(rdev: LongInt): PTty;
begin
  case rdev shr 8 of
    0: Result := @ttys[TTY_CONSOLE];
    1: if (rdev and $FF) = 0 then Result := @ttys[TTY_A] else Result := @ttys[TTY_B];
    4: Result := curproc^.ttyp;
  else
    Result := nil;
  end;
end;

{ Checks that the device exists; only terminals have anything to open. }
function devopen(rdev: LongInt; flag: LongInt): LongInt;
var tp: PTty;
begin
  Result := 0;
  case rdev shr 8 of
    0, 1:
      begin
        tp := devtty(rdev);
        if tp = nil then Exit(ENXIO);
        Result := ttopen(tp, flag);
      end;
    2: if (rdev and $FF) > 3 then Result := ENXIO;
    3: if (rdev and $FF) <> 0 then Result := ENXIO;
    4: if curproc^.ttyp = nil then Result := ENXIO;
    5: ;
  else
    Result := ENXIO;
  end;
end;

procedure devclose(rdev: LongInt; flag: LongInt);
begin
end;

{ Reads or writes the file system's part of the disk through the buffer cache,
  a block at a time. This is how fsck sees it. }
function hdrw(ua: LongWord; n, off: LongInt; write: Boolean; var done: LongInt): LongInt;
var blk, o, cnt: LongInt; bp: PBuf;
begin
  done := 0;
  Result := 0;
  while n > 0 do
  begin
    blk := off shr BSHIFT;
    if blk * SECPERBLK >= dlabel.dl_fssize then Exit;
    o := off and (BSIZE - 1);
    { At most to the end of this block. }
    cnt := BSIZE - o;
    if cnt > n then cnt := n;
    bp := bread(blk);
    if write then
    begin
      Result := copyin(ua, @bp^.data[o], cnt);
      if Result = 0 then bwrite(bp) else brelse(bp);
    end
    else
    begin
      Result := copyout(@bp^.data[o], ua, cnt);
      brelse(bp);
    end;
    if Result <> 0 then Exit;
    Inc(ua, cnt);
    Inc(off, cnt);
    Inc(done, cnt);
    Dec(n, cnt);
  end;
end;

{ Reading by the major number. }
function devread(rdev: LongInt; ua: LongWord; n, off, flag: LongInt; var done: LongInt): LongInt;
var tp: PTty; cnt: LongInt;
begin
  done := 0;
  Result := 0;
  case rdev shr 8 of
    0, 1, 4:
      begin
        tp := devtty(rdev);
        if tp = nil then Exit(ENXIO);
        Result := ttread(tp, ua, n, flag, done);
      end;
    2:
      case rdev and $FF of
        0, 1:
          begin
            { Kernel addresses start at 0, so off is the address itself. }
            if (off < 0) or (LongWord(off) + LongWord(n) > physmem) then Exit(EFAULT);
            Result := copyout(Pointer(off), ua, n);
            if Result = 0 then done := n;
          end;
        { /dev/null is always at its end. }
        2: ;
        3:
          while done < n do
          begin
            cnt := n - done;
            if cnt > SizeOf(zeros) then cnt := SizeOf(zeros);
            Result := copyout(@zeros, ua + LongWord(done), cnt);
            if Result <> 0 then Exit;
            Inc(done, cnt);
          end;
      end;
    3: Result := hdrw(ua, n, off, False, done);
  else
    Result := ENXIO;
  end;
end;

function devwrite(rdev: LongInt; ua: LongWord; n, off, flag: LongInt; var done: LongInt): LongInt;
var tp: PTty; buf: array[0..127] of Char; cnt, i: LongInt;
begin
  done := 0;
  Result := 0;
  case rdev shr 8 of
    0, 1, 4:
      begin
        tp := devtty(rdev);
        if tp = nil then Exit(ENXIO);
        Result := ttwrite(tp, ua, n, done);
      end;
    { Writes to the memory devices are thrown away. }
    2: done := n;
    3: Result := hdrw(ua, n, off, True, done);
    { The printer gets its bytes just as they are, through a buffer on the
      kernel's stack. }
    5:
      while done < n do
      begin
        cnt := n - done;
        if cnt > SizeOf(buf) then cnt := SizeOf(buf);
        Result := copyin(ua + LongWord(done), @buf, cnt);
        if Result <> 0 then Exit;
        for i := 0 to cnt - 1 do
          if not sccsend(0, buf[i]) then Exit(EIO);
        Inc(done, cnt);
      end;
  else
    Result := ENXIO;
  end;
end;

{ Only terminals have ioctls. }
function devioctl(rdev: LongInt; cmd: LongWord; ua: LongWord): LongInt;
var tp: PTty;
begin
  tp := devtty(rdev);
  if tp = nil then Exit(ENOTTY);
  Result := ttioctl(tp, cmd, ua);
end;

end.
