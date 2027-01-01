{
    Carthage's directory routines for the system unit. There is no
    getcwd system call: GetDir walks up through ".." as the V7 and 4.3BSD
    libraries' getwd did, matching each directory's inode in its parent.

    Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
}

procedure do_mkdir(const s: rawbytestring);
var b: shortstring;
begin
  { The system calls want a C string: put a zero after the name. 511 is octal
    777, less the umask. Errno2InOutRes turns the error into the number that
    Pascal's IOResult gives. }
  b := s + #0;
  if carthage_syscall(SYS_mkdir, LongInt(@b[1]), 511) = -1 then Errno2InOutRes else InOutRes := 0;
end;

procedure do_rmdir(const s: rawbytestring);
var b: shortstring;
begin
  b := s + #0;
  if carthage_syscall(SYS_rmdir, LongInt(@b[1])) = -1 then Errno2InOutRes else InOutRes := 0;
end;

procedure do_chdir(const s: rawbytestring);
var b: shortstring;
begin
  b := s + #0;
  if carthage_syscall(SYS_chdir, LongInt(@b[1])) = -1 then Errno2InOutRes else InOutRes := 0;
end;

{ Works out the full name of the current directory, from the last part to the
  first. }
function carthage_getwd(var dir: shortstring): boolean;
{ cur is "." with a "/.." more for each step up, and par the next one after
  it. st and pst are what stat says about the two. }
var
  cur, par: shortstring;
  st, pst: TStat;
  fd, n, base, o: longint;
  buf: array[0..511] of byte;
  de: PDirent;
  found: boolean;
  name: shortstring;
begin
  carthage_getwd := false;
  dir := '';
  cur := '.'#0;
  while true do
  begin
    if carthage_syscall(SYS_stat, LongInt(@cur[1]), LongInt(@st)) = -1 then exit;
    par := copy(cur, 1, length(cur) - 1) + '/..'#0;
    if carthage_syscall(SYS_stat, LongInt(@par[1]), LongInt(@pst)) = -1 then exit;
    { The root is its own parent: done. }
    if pst.st_ino = st.st_ino then break;
    { Read through the parent for the entry with this directory's inode
      number; that gives its name. }
    fd := carthage_syscall(SYS_open, LongInt(@par[1]), O_RDONLY, 0);
    if fd = -1 then exit;
    found := false;
    repeat
      n := carthage_syscall(SYS_getdirentries, fd, LongInt(@buf), 512, LongInt(@base));
      if n <= 0 then break;
      o := 0;
      while o < n do
      begin
        de := PDirent(@buf[o]);
        if de^.d_reclen = 0 then break;
        { Not "." and "..", which can have the same number. }
        if (de^.d_ino = LongWord(st.st_ino)) and not
           ((de^.d_namlen = 1) and (de^.d_name[0] = '.')) and not
           ((de^.d_namlen = 2) and (de^.d_name[0] = '.') and (de^.d_name[1] = '.')) then
        begin
          name[0] := chr(de^.d_namlen);
          move(de^.d_name[0], name[1], de^.d_namlen);
          found := true;
          break;
        end;
        o := o + de^.d_reclen;
      end;
    until found;
    carthage_syscall(SYS_close, fd);
    if not found then exit;
    { Would not fit into a Pascal string. }
    if length(dir) + length(name) + 1 > 255 then exit;
    { Put the name in front and go one step up. }
    dir := '/' + name + dir;
    cur := par;
  end;
  { No steps at all: we are in the root. }
  if dir = '' then dir := '/';
  carthage_getwd := true;
end;

{ What the standard GetDir calls. There are no drives, so DriveNr says
  nothing. }
procedure do_GetDir (DriveNr: byte; var Dir: RawByteString);
var d: shortstring;
begin
  if carthage_getwd(d) then
  begin
    Dir := d;
    InOutRes := 0;
  end
  else
  begin
    { A parent that cannot be read, or a directory that was removed. Say
      something usable and set the error. }
    Dir := '/';
    Errno2InOutRes;
  end;
end;
