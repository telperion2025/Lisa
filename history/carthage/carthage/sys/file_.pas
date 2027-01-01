{ file_.pas - open files and pipes (roadmap steps 932 and 935): the
  system's file table, each process's descriptors, and pipes, which are
  a 1024-byte ring in the kernel with a reader and writer count.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit file_;

{$mode objfpc}{$H-}{$R-}{$Q-}

interface

uses kern, sysent;

{ The open files of all processes. Descriptors that came from dup or fork
  share one entry, and so its offset. }
var
  files: array[0..NFILE - 1] of TFile;
  pipes: array[0..NPIPE - 1] of TPipe;

function falloc(var fd: LongInt; var fp: PFile): LongInt;
function fdalloc(start: LongInt; var fd: LongInt): LongInt;
function getf(fd: LongInt): PFile;
procedure closef(fp: PFile);
function fileread(fp: PFile; ua: LongWord; n: LongInt; var done: LongInt): LongInt;
function filewrite(fp: PFile; ua: LongWord; n: LongInt; var done: LongInt): LongInt;
function pipealloc(var rp, wp: PFile): LongInt;

implementation

uses machdep, ffs, dev;

{ The lowest free descriptor from start on. }
function fdalloc(start: LongInt; var fd: LongInt): LongInt;
var i: LongInt;
begin
  for i := start to NOFILE - 1 do
    if curproc^.ofile[i] = nil then
    begin
      fd := i;
      curproc^.ofileflags[i] := 0;
      Exit(0);
    end;
  Result := EMFILE;
end;

{ A free entry in the system's table. }
function newfile(var fp: PFile): LongInt;
var i: LongInt;
begin
  for i := 0 to NFILE - 1 do
    if files[i].count = 0 then
    begin
      fp := @files[i];
      bzero(fp, SizeOf(TFile));
      fp^.count := 1;
      Exit(0);
    end;
  Result := ENFILE;
end;

{ A new open file with a descriptor for it. }
function falloc(var fd: LongInt; var fp: PFile): LongInt;
begin
  Result := fdalloc(0, fd);
  if Result <> 0 then Exit;
  Result := newfile(fp);
  if Result <> 0 then Exit;
  curproc^.ofile[fd] := fp;
end;

{ The open file behind a descriptor, or nil. }
function getf(fd: LongInt): PFile;
begin
  if (fd < 0) or (fd >= NOFILE) then Exit(nil);
  Result := curproc^.ofile[fd];
end;

{ One user less; the last one really closes it. }
procedure closef(fp: PFile);
var pp: PPipe; ip: PInode;
begin
  if fp = nil then Exit;
  if fp^.count > 1 then
  begin
    Dec(fp^.count);
    Exit;
  end;
  fp^.count := 0;
  { Whoever waits at the other end must see that this end has gone. }
  if fp^.ftype = DTYPE_PIPE then
  begin
    pp := fp^.pipe;
    if (fp^.flag and FREAD) <> 0 then Dec(pp^.readers);
    if (fp^.flag and FWRITE) <> 0 then Dec(pp^.writers);
    wakeup(pp);
    if (pp^.readers <= 0) and (pp^.writers <= 0) then pp^.used := False;
  end
  else if fp^.ftype = DTYPE_INODE then
  begin
    ip := fp^.ip;
    { di_db[0] is a device's number. }
    if (ip^.din.di_mode and S_IFMT) = S_IFCHR then
      devclose(ip^.din.di_db[0], fp^.flag);
    iput(ip);
  end;
end;

{ Waits until there is something in the pipe, or nobody left who could write. }
function piperead(fp: PFile; ua: LongWord; n: LongInt; var done: LongInt): LongInt;
var pp: PPipe; cnt, chunk: LongInt;
begin
  pp := fp^.pipe;
  done := 0;
  while pp^.count = 0 do
  begin
    { No writers: the end of the file. }
    if pp^.writers <= 0 then Exit(0);
    if (fp^.flag and O_NONBLOCK) <> 0 then Exit(EAGAIN);
    Result := tsleep(pp, True, 0);
    if Result <> 0 then Exit;
  end;
  cnt := n;
  if cnt > pp^.count then cnt := pp^.count;
  { Two pieces if the ring wraps round. }
  while cnt > 0 do
  begin
    chunk := PIPESIZE - pp^.rpos;
    if chunk > cnt then chunk := cnt;
    Result := copyout(@pp^.buf[pp^.rpos], ua, chunk);
    if Result <> 0 then Exit;
    pp^.rpos := (pp^.rpos + chunk) mod PIPESIZE;
    Dec(pp^.count, chunk);
    Inc(ua, chunk);
    Inc(done, chunk);
    Dec(cnt, chunk);
  end;
  { There is room again. }
  wakeup(pp);
  Result := 0;
end;

{ Writes everything, waiting for room; with no reader left it is SIGPIPE. }
function pipewrite(fp: PFile; ua: LongWord; n: LongInt; var done: LongInt): LongInt;
var pp: PPipe; chunk: LongInt;
begin
  pp := fp^.pipe;
  done := 0;
  while n > 0 do
  begin
    if pp^.readers <= 0 then
    begin
      psignal(curproc, SIGPIPE);
      Exit(EPIPE);
    end;
    { Full: let the reader run. }
    if pp^.count = PIPESIZE then
    begin
      if (fp^.flag and O_NONBLOCK) <> 0 then
      begin
        if done > 0 then Exit(0);
        Exit(EAGAIN);
      end;
      wakeup(pp);
      Result := tsleep(pp, True, 0);
      if Result <> 0 then
      begin
        if done > 0 then Exit(0);
        Exit;
      end;
      Continue;
    end;
    chunk := PIPESIZE - pp^.wpos;
    if chunk > PIPESIZE - pp^.count then chunk := PIPESIZE - pp^.count;
    if chunk > n then chunk := n;
    Result := copyin(ua, @pp^.buf[pp^.wpos], chunk);
    if Result <> 0 then Exit;
    pp^.wpos := (pp^.wpos + chunk) mod PIPESIZE;
    Inc(pp^.count, chunk);
    Inc(ua, chunk);
    Inc(done, chunk);
    Dec(n, chunk);
    wakeup(pp);
  end;
  Result := 0;
end;

{ Reads from whatever the descriptor stands for. }
function fileread(fp: PFile; ua: LongWord; n: LongInt; var done: LongInt): LongInt;
var ip: PInode;
begin
  done := 0;
  if (fp^.flag and FREAD) = 0 then Exit(EBADF);
  if n <= 0 then Exit(0);
  if fp^.ftype = DTYPE_PIPE then Exit(piperead(fp, ua, n, done));
  ip := fp^.ip;
  if (ip^.din.di_mode and S_IFMT) = S_IFCHR then
  begin
    Result := devread(ip^.din.di_db[0], ua, n, fp^.offset, fp^.flag, done);
    Inc(fp^.offset, done);
    Exit;
  end;
  Result := readi(ip, ua, fp^.offset, n, True, done);
  Inc(fp^.offset, done);
end;

{ The same for writing. }
function filewrite(fp: PFile; ua: LongWord; n: LongInt; var done: LongInt): LongInt;
var ip: PInode;
begin
  done := 0;
  if (fp^.flag and FWRITE) = 0 then Exit(EBADF);
  if n <= 0 then Exit(0);
  if fp^.ftype = DTYPE_PIPE then Exit(pipewrite(fp, ua, n, done));
  ip := fp^.ip;
  if (ip^.din.di_mode and S_IFMT) = S_IFCHR then
  begin
    Result := devwrite(ip^.din.di_db[0], ua, n, fp^.offset, fp^.flag, done);
    Inc(fp^.offset, done);
    Exit;
  end;
  { O_APPEND: always at the end, wherever that is now. }
  if (fp^.flag and O_APPEND) <> 0 then fp^.offset := ip^.din.di_size;
  Result := writei(ip, ua, fp^.offset, n, True, done);
  Inc(fp^.offset, done);
end;

{ A pipe and an open file for each of its ends. }
function pipealloc(var rp, wp: PFile): LongInt;
var i: LongInt; pp: PPipe;
begin
  pp := nil;
  for i := 0 to NPIPE - 1 do
    if not pipes[i].used then
    begin
      pp := @pipes[i];
      Break;
    end;
  if pp = nil then Exit(ENFILE);
  Result := newfile(rp);
  if Result <> 0 then Exit;
  Result := newfile(wp);
  if Result <> 0 then
  begin
    rp^.count := 0;
    Exit;
  end;
  pp^.used := True;
  pp^.readers := 1;
  pp^.writers := 1;
  pp^.rpos := 0;
  pp^.wpos := 0;
  pp^.count := 0;
  rp^.ftype := DTYPE_PIPE;
  rp^.flag := FREAD;
  rp^.pipe := pp;
  wp^.ftype := DTYPE_PIPE;
  wp^.flag := FWRITE;
  wp^.pipe := pp;
end;

end.
