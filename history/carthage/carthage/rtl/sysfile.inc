{
    Carthage's low level file routines for the system unit, over the
    kernel's system calls. Reads and writes that a signal interrupts
    (EINTR: a job control stop, a handler that returned) are tried again.

    Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
}

{ The RTL's Close, for text files and files of records alike. }
procedure do_close(handle : longint);
begin
  if carthage_syscall(SYS_close, handle) = -1 then Errno2InOutRes;
end;

{ The names arrive as C strings already. The pchangeable flags are for systems
  that have to turn slashes round. }
procedure do_erase(p : pchar; pchangeable: boolean);
begin
  if carthage_syscall(SYS_unlink, LongInt(p)) = -1 then Errno2InOutRes else InOutRes := 0;
end;

procedure do_rename(p1,p2 : pchar; p1changeable, p2changeable: boolean);
begin
  if carthage_syscall(SYS_rename, LongInt(p1), LongInt(p2)) = -1 then Errno2InOutRes else InOutRes := 0;
end;

{ Returns how much was written. On an error InOutRes is set, and the answer is
  0. }
function do_write(h: longint; addr: pointer; len: longint) : longint;
var r: longint;
begin
  repeat
    r := carthage_syscall(SYS_write, h, LongInt(addr), len);
  until (r <> -1) or (errno <> EINTR);
  if r = -1 then
  begin
    Errno2InOutRes;
    r := 0;
  end
  else InOutRes := 0;
  do_write := r;
end;

{ Returns how much was read, 0 at the end of the file. }
function do_read(h: longint; addr: pointer; len: longint) : longint;
var r: longint;
begin
  repeat
    r := carthage_syscall(SYS_read, h, LongInt(addr), len);
  until (r <> -1) or (errno <> EINTR);
  if r = -1 then
  begin
    Errno2InOutRes;
    r := 0;
  end
  else InOutRes := 0;
  do_read := r;
end;

{ FilePos: seeking 0 bytes from here tells where we are. }
function do_filepos(handle: longint) : longint;
var r: longint;
begin
  r := carthage_syscall(SYS_lseek, handle, 0, SEEK_CUR);
  if r = -1 then Errno2InOutRes else InOutRes := 0;
  do_filepos := r;
end;

procedure do_seek(handle, pos: longint);
begin
  if carthage_syscall(SYS_lseek, handle, pos, SEEK_SET) = -1 then Errno2InOutRes else InOutRes := 0;
end;

{ To the end, for Append. Returns the place. }
function do_seekend(handle: longint):longint;
var r: longint;
begin
  r := carthage_syscall(SYS_lseek, handle, 0, SEEK_END);
  if r = -1 then Errno2InOutRes else InOutRes := 0;
  do_seekend := r;
end;

function do_filesize(handle : longint) : longint;
var st: TStat;
begin
  if carthage_syscall(SYS_fstat, handle, LongInt(@st)) = -1 then
  begin
    Errno2InOutRes;
    do_filesize := -1;
  end
  else
  begin
    InOutRes := 0;
    do_filesize := st.st_size;
  end;
end;

{ The kernel has no call to shorten a file (only O_TRUNC when opening). }
procedure do_truncate(handle, pos: longint);
begin
  { only truncation to the current end is possible: nothing to do }
  InOutRes := 0;
end;

{ Reset, Rewrite and Append all come here. The low two bits of flags are 0 to
  read, 1 to write and 2 for both; $100 is append, $1000 create or empty, and
  $10000 says not to close the file first. }
procedure do_open(var f;p:PFileTextRecChar;flags:longint; pchangeable: boolean);
var oflags, h: longint;
begin
  { close first if opened }
  if ((flags and $10000) = 0) then
  begin
    case FileRec(f).mode of
      fminput, fmoutput, fminout: do_close(FileRec(f).Handle);
      fmclosed: ;
    else
      begin
        { 102 is Pascal's "file not assigned". }
        InOutRes := 102;
        exit;
      end;
    end;
  end;
  FileRec(f).handle := UnusedHandle;
  case (flags and 3) of
    0: begin oflags := O_RDONLY; FileRec(f).mode := fminput; end;
    1: begin oflags := O_WRONLY; FileRec(f).mode := fmoutput; end;
  else
    begin oflags := O_RDWR; FileRec(f).mode := fminout; end;
  end;
  if (flags and $1000) = $1000 then oflags := oflags or O_CREAT or O_TRUNC
  else if (flags and $100) = $100 then oflags := oflags or O_APPEND;
  { An empty name stands for standard input or output. }
  if p[0] = #0 then
  begin
    case FileRec(f).mode of
      fminput: FileRec(f).Handle := StdInputHandle;
      fminout, fmoutput: FileRec(f).Handle := StdOutputHandle;
      fmappend:
        begin
          FileRec(f).Handle := StdOutputHandle;
          FileRec(f).mode := fmOutput;
        end;
    end;
    exit;
  end;
  { 438 is octal 666, less the umask. }
  h := carthage_syscall(SYS_open, LongInt(p), oflags, 438);
  { Reset asks for reading and writing by default, which a directory refuses.
    Try again for reading only. }
  if (h = -1) and (errno = EISDIR) and ((oflags and O_ACCMODE) = O_RDWR) then
  begin
    oflags := (oflags and not O_ACCMODE) or O_RDONLY;
    h := carthage_syscall(SYS_open, LongInt(p), oflags, 438);
  end;
  FileRec(f).Handle := h;
  if h = -1 then
  begin
    Errno2InOutRes;
    FileRec(f).mode := fmclosed;
  end
  else InOutRes := 0;
end;
