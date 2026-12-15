{ sysfile.pas - the file system calls: open, read, write, close, lseek,
  stat, link, unlink, mkdir, rmdir, rename, symlink, readlink, mknod,
  chmod, chown, access, chdir, chroot, umask, sync, dup, dup2, pipe,
  fcntl, ioctl and getdirentries, with 4.4BSD's arguments.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit sysfile;

{$mode objfpc}{$H-}{$R-}{$Q-}

interface

uses kern, sysent;

type
  TSysArgs = array[0..5] of LongWord;

function sc_read(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_write(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_open(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_close(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_lseek(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_stat(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_lstat(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_fstat(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_link(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_unlink(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_mkdir(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_rmdir(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_rename(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_symlink(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_readlink(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_mknod(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_chmod(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_chown(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_access(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_chdir(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_fchdir(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_chroot(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_umask(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_sync(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_fsync(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_dup(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_dup2(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_pipe(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_fcntl(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_ioctl(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_getdirentries(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_getfsstat(var a: TSysArgs; var rv: LongInt): LongInt;

implementation

uses machdep, cons, ffs, file_, dev, bio;

function getpath(ua: LongWord; var s: ShortString): LongInt;
begin
  Result := copyinstr(ua, s);
  if (Result = 0) and (Length(s) = 0) then Result := ENOENT;
end;

function owner(ip: PInode): Boolean;
begin
  Result := (curproc^.euid = 0) or (LongWord(curproc^.euid) = ip^.din.di_uid);
end;

{ may the caller take ip out of directory dp? It needs write permission
  on dp and, when dp is sticky (/tmp), to own ip or dp or be root }
function canremove(dp, ip: PInode): LongInt;
var uid: LongWord;
begin
  Result := iaccess(dp, W_OK);
  if Result <> 0 then Exit;
  uid := LongWord(curproc^.euid);
  if ((dp^.din.di_mode and S_ISVTX) <> 0) and (uid <> 0) and
     (uid <> dp^.din.di_uid) and (uid <> ip^.din.di_uid) then Result := EPERM;
end;

function sc_read(var a: TSysArgs; var rv: LongInt): LongInt;
var fp: PFile;
begin
  fp := getf(a[0]);
  if fp = nil then Exit(EBADF);
  Result := fileread(fp, a[1], a[2], rv);
  if (Result = EINTR) and (rv > 0) then Result := 0;
end;

function sc_write(var a: TSysArgs; var rv: LongInt): LongInt;
var fp: PFile;
begin
  fp := getf(a[0]);
  if fp = nil then Exit(EBADF);
  Result := filewrite(fp, a[1], a[2], rv);
  if (Result = EINTR) and (rv > 0) then Result := 0;
end;

function sc_open(var a: TSysArgs; var rv: LongInt): LongInt;
var
  path: ShortString;
  nd: TNamei;
  flags, mode, fd: LongInt;
  ip: PInode;
  fp: PFile;
  m: Word;
  err: LongInt;
  created: Boolean;
begin
  Result := getpath(a[0], path);
  if Result <> 0 then Exit;
  flags := a[1];
  mode := a[2];
  created := False;
  if (flags and O_CREAT) <> 0 then
  begin
    Result := namei(path, NCREATE, (flags and O_EXCL) = 0, nd);
    if Result <> 0 then Exit;
    if nd.ip = nil then
    begin
      Result := iaccess(nd.dp, W_OK);
      if Result <> 0 then
      begin
        ndrelease(nd);
        Exit;
      end;
      ip := ialloc(nd.dp, S_IFREG or (mode and $FFF and not curproc^.cmask), err);
      if ip = nil then
      begin
        ndrelease(nd);
        Exit(err);
      end;
      ip^.din.di_nlink := 1;
      iupdat(ip);
      Result := direnter(nd.dp, nd.name, ip^.ino, DT_REG);
      if Result <> 0 then
      begin
        ip^.din.di_nlink := 0;
        iput(ip);
        ndrelease(nd);
        Exit;
      end;
      iput(nd.dp);
      created := True;
      flags := flags and not O_TRUNC;
    end
    else
    begin
      ip := nd.ip;
      iput(nd.dp);
      if (flags and O_EXCL) <> 0 then
      begin
        iput(ip);
        Exit(EEXIST);
      end;
      if (ip^.din.di_mode and S_IFMT) = S_IFLNK then
      begin
        { O_CREAT through a symbolic link: look it up again, following it }
        iput(ip);
        Result := namei(path, NLOOKUP, True, nd);
        if Result <> 0 then Exit;
        ip := nd.ip;
      end;
    end;
  end
  else
  begin
    Result := namei(path, NLOOKUP, True, nd);
    if Result <> 0 then Exit;
    ip := nd.ip;
  end;
  m := ip^.din.di_mode and S_IFMT;
  { a file that was there already (O_CREAT or not) needs the permission
    the open asks for; only one just made is the caller's without asking }
  if not created then
  begin
    Result := 0;
    if (flags and O_ACCMODE) <> O_WRONLY then Result := iaccess(ip, R_OK);
    if (Result = 0) and ((flags and O_ACCMODE) <> O_RDONLY) then
    begin
      if m = S_IFDIR then Result := EISDIR
      else Result := iaccess(ip, W_OK);
    end;
    if Result <> 0 then
    begin
      iput(ip);
      Exit;
    end;
  end;
  if ((flags and O_TRUNC) <> 0) and (m = S_IFREG) and ((flags and O_ACCMODE) <> O_RDONLY) then
    itrunc(ip);
  if m = S_IFCHR then
  begin
    Result := devopen(ip^.din.di_db[0], flags);
    if Result <> 0 then
    begin
      iput(ip);
      Exit;
    end;
  end;
  Result := falloc(fd, fp);
  if Result <> 0 then
  begin
    iput(ip);
    Exit;
  end;
  fp^.ftype := DTYPE_INODE;
  fp^.ip := ip;
  fp^.offset := 0;
  case flags and O_ACCMODE of
    O_RDONLY: fp^.flag := FREAD;
    O_WRONLY: fp^.flag := FWRITE;
  else
    fp^.flag := FREAD or FWRITE;
  end;
  fp^.flag := fp^.flag or (flags and (O_APPEND or O_NONBLOCK));
  rv := fd;
end;

function sc_close(var a: TSysArgs; var rv: LongInt): LongInt;
var fp: PFile;
begin
  fp := getf(a[0]);
  if fp = nil then Exit(EBADF);
  curproc^.ofile[a[0]] := nil;
  closef(fp);
  Result := 0;
end;

function sc_lseek(var a: TSysArgs; var rv: LongInt): LongInt;
var fp: PFile; off: LongInt;
begin
  fp := getf(a[0]);
  if fp = nil then Exit(EBADF);
  if fp^.ftype = DTYPE_PIPE then Exit(ESPIPE);
  off := LongInt(a[1]);
  case a[2] of
    SEEK_SET: ;
    SEEK_CUR: Inc(off, fp^.offset);
    SEEK_END: Inc(off, fp^.ip^.din.di_size);
  else
    Exit(EINVAL);
  end;
  if off < 0 then Exit(EINVAL);
  fp^.offset := off;
  rv := off;
  Result := 0;
end;

function dostat(ua: LongWord; follow: Boolean; sta: LongWord): LongInt;
var path: ShortString; nd: TNamei; st: TStat;
begin
  Result := getpath(ua, path);
  if Result <> 0 then Exit;
  Result := namei(path, NLOOKUP, follow, nd);
  if Result <> 0 then Exit;
  stati(nd.ip, st);
  iput(nd.ip);
  Result := copyout(@st, sta, SizeOf(st));
end;

function sc_stat(var a: TSysArgs; var rv: LongInt): LongInt;
begin
  Result := dostat(a[0], True, a[1]);
end;

function sc_lstat(var a: TSysArgs; var rv: LongInt): LongInt;
begin
  Result := dostat(a[0], False, a[1]);
end;

function sc_fstat(var a: TSysArgs; var rv: LongInt): LongInt;
var fp: PFile; st: TStat;
begin
  fp := getf(a[0]);
  if fp = nil then Exit(EBADF);
  if fp^.ftype = DTYPE_PIPE then
  begin
    bzero(@st, SizeOf(st));
    st.st_mode := S_IFIFO or $180;
    st.st_size := fp^.pipe^.count;
    st.st_blksize := PIPESIZE;
  end
  else stati(fp^.ip, st);
  Result := copyout(@st, a[1], SizeOf(st));
end;

function sc_link(var a: TSysArgs; var rv: LongInt): LongInt;
var p1, p2: ShortString; nd, nd2: TNamei; ip: PInode;
begin
  Result := getpath(a[0], p1);
  if Result = 0 then Result := getpath(a[1], p2);
  if Result <> 0 then Exit;
  Result := namei(p1, NLOOKUP, True, nd);
  if Result <> 0 then Exit;
  ip := nd.ip;
  if isdir(ip) and (curproc^.euid <> 0) then
  begin
    iput(ip);
    Exit(EPERM);
  end;
  Result := namei(p2, NCREATE, False, nd2);
  if Result <> 0 then
  begin
    iput(ip);
    Exit;
  end;
  if nd2.ip <> nil then
  begin
    ndrelease(nd2);
    iput(ip);
    Exit(EEXIST);
  end;
  Result := iaccess(nd2.dp, W_OK);
  if Result = 0 then
    Result := direnter(nd2.dp, nd2.name, ip^.ino, dtypeof(ip^.din.di_mode));
  if Result = 0 then
  begin
    Inc(ip^.din.di_nlink);
    itouch(ip, ICHG);
  end;
  iput(nd2.dp);
  iput(ip);
end;

function sc_unlink(var a: TSysArgs; var rv: LongInt): LongInt;
var path: ShortString; nd: TNamei;
begin
  Result := getpath(a[0], path);
  if Result <> 0 then Exit;
  Result := namei(path, NDELETE, False, nd);
  if Result <> 0 then Exit;
  if isdir(nd.ip) then
  begin
    ndrelease(nd);
    Exit(EPERM);
  end;
  Result := canremove(nd.dp, nd.ip);
  if Result = 0 then Result := dirremove(nd.dp, nd.name);
  if Result = 0 then
  begin
    Dec(nd.ip^.din.di_nlink);
    itouch(nd.ip, ICHG);
  end;
  ndrelease(nd);
end;

function makedir(dp: PInode; const name: ShortString; mode: LongInt): LongInt;
var ip: PInode; err, done: LongInt; blk: array[0..DIRBLKSIZ - 1] of Byte; de: PDirect;
begin
  ip := ialloc(dp, S_IFDIR or (mode and $FFF and not curproc^.cmask), err);
  if ip = nil then Exit(err);
  bzero(@blk, DIRBLKSIZ);
  de := PDirect(@blk[0]);
  de^.d_ino := ip^.ino; de^.d_reclen := 12; de^.d_type := DT_DIR; de^.d_namlen := 1;
  de^.d_name[0] := '.';
  de := PDirect(@blk[12]);
  de^.d_ino := dp^.ino; de^.d_reclen := DIRBLKSIZ - 12; de^.d_type := DT_DIR; de^.d_namlen := 2;
  de^.d_name[0] := '.'; de^.d_name[1] := '.';
  ip^.din.di_nlink := 2;
  Result := writei(ip, LongWord(@blk), 0, DIRBLKSIZ, False, done);
  if Result = 0 then Result := direnter(dp, name, ip^.ino, DT_DIR);
  if Result <> 0 then
  begin
    ip^.din.di_nlink := 0;
    iput(ip);
    Exit;
  end;
  Inc(dp^.din.di_nlink);
  itouch(dp, ICHG);
  iput(ip);
end;

function sc_mkdir(var a: TSysArgs; var rv: LongInt): LongInt;
var path: ShortString; nd: TNamei;
begin
  Result := getpath(a[0], path);
  if Result <> 0 then Exit;
  Result := namei(path, NCREATE, False, nd);
  if Result <> 0 then Exit;
  if nd.ip <> nil then
  begin
    ndrelease(nd);
    Exit(EEXIST);
  end;
  Result := iaccess(nd.dp, W_OK);
  if Result = 0 then Result := makedir(nd.dp, nd.name, a[1]);
  iput(nd.dp);
end;

function sc_rmdir(var a: TSysArgs; var rv: LongInt): LongInt;
var path: ShortString; nd: TNamei;
begin
  Result := getpath(a[0], path);
  if Result <> 0 then Exit;
  Result := namei(path, NDELETE, False, nd);
  if Result <> 0 then Exit;
  if not isdir(nd.ip) then Result := ENOTDIR
  else if (nd.ip = rootip) or (nd.ip = curproc^.cdir) then Result := EBUSY
  else if not dirempty(nd.ip) then Result := ENOTEMPTY
  else Result := canremove(nd.dp, nd.ip);
  if Result = 0 then Result := dirremove(nd.dp, nd.name);
  if Result = 0 then
  begin
    Dec(nd.dp^.din.di_nlink);
    itouch(nd.dp, ICHG);
    nd.ip^.din.di_nlink := 0;
    itrunc(nd.ip);
  end;
  ndrelease(nd);
end;

{ is ino an ancestor of (or the same as) directory dp? }
function ancestor(ino: LongInt; dp: PInode): Boolean;
var ip, np: PInode; parent: LongInt;
begin
  Result := False;
  ip := dp;
  iref(ip);
  while True do
  begin
    if LongInt(ip^.ino) = ino then
    begin
      Result := True;
      Break;
    end;
    if ip^.ino = ROOTINO then Break;
    if not dirlookup(ip, '..', parent) then Break;
    np := iget(parent);
    iput(ip);
    if np = nil then Exit;
    ip := np;
  end;
  iput(ip);
end;

function sc_rename(var a: TSysArgs; var rv: LongInt): LongInt;
var
  p1, p2: ShortString;
  fnd, tnd: TNamei;
  ip: PInode;
  dirmove: Boolean;
begin
  Result := getpath(a[0], p1);
  if Result = 0 then Result := getpath(a[1], p2);
  if Result <> 0 then Exit;
  Result := namei(p1, NDELETE, False, fnd);
  if Result <> 0 then Exit;
  ip := fnd.ip;
  dirmove := isdir(ip);
  Result := namei(p2, NCREATE, False, tnd);
  if Result <> 0 then
  begin
    ndrelease(fnd);
    Exit;
  end;
  { both directories change, and a directory that moves to another
    parent has its '..' rewritten }
  Result := canremove(fnd.dp, ip);
  if (Result = 0) and (tnd.dp <> fnd.dp) then Result := iaccess(tnd.dp, W_OK);
  if (Result = 0) and (tnd.ip <> nil) and (tnd.ip <> ip) then Result := canremove(tnd.dp, tnd.ip);
  if (Result = 0) and dirmove and (tnd.dp <> fnd.dp) then Result := iaccess(ip, W_OK);
  if (Result = 0) and dirmove and (tnd.dp <> fnd.dp) and ancestor(ip^.ino, tnd.dp) then
    Result := EINVAL;
  if (Result = 0) and (tnd.ip <> nil) then
  begin
    if tnd.ip = ip then
    begin
      ndrelease(tnd);
      ndrelease(fnd);
      Exit(0);
    end;
    if isdir(tnd.ip) then
    begin
      if not dirmove then Result := EISDIR
      else if not dirempty(tnd.ip) then Result := ENOTEMPTY;
    end
    else if dirmove then Result := ENOTDIR;
    if Result = 0 then
    begin
      Result := dirrewrite(tnd.dp, tnd.name, ip^.ino);
      if Result = 0 then
      begin
        if isdir(tnd.ip) then
        begin
          tnd.ip^.din.di_nlink := 0;
          Dec(tnd.dp^.din.di_nlink);
        end
        else Dec(tnd.ip^.din.di_nlink);
        itouch(tnd.ip, ICHG);
      end;
    end;
  end
  else if Result = 0 then
    Result := direnter(tnd.dp, tnd.name, ip^.ino, dtypeof(ip^.din.di_mode));
  if Result = 0 then
  begin
    Result := dirremove(fnd.dp, fnd.name);
    if dirmove and (tnd.dp <> fnd.dp) then
    begin
      dirrewrite(ip, '..', tnd.dp^.ino);
      Dec(fnd.dp^.din.di_nlink);
      Inc(tnd.dp^.din.di_nlink);
      itouch(fnd.dp, ICHG);
      itouch(tnd.dp, ICHG);
    end;
  end;
  ndrelease(tnd);
  ndrelease(fnd);
end;

function sc_symlink(var a: TSysArgs; var rv: LongInt): LongInt;
var target, path: ShortString; nd: TNamei; ip: PInode; err, done: LongInt;
begin
  Result := copyinstr(a[0], target);
  if Result = 0 then Result := getpath(a[1], path);
  if Result <> 0 then Exit;
  Result := namei(path, NCREATE, False, nd);
  if Result <> 0 then Exit;
  if nd.ip <> nil then
  begin
    ndrelease(nd);
    Exit(EEXIST);
  end;
  Result := iaccess(nd.dp, W_OK);
  if Result <> 0 then
  begin
    iput(nd.dp);
    Exit;
  end;
  ip := ialloc(nd.dp, S_IFLNK or $1FF, err);
  if ip = nil then
  begin
    iput(nd.dp);
    Exit(err);
  end;
  ip^.din.di_nlink := 1;
  Result := writei(ip, LongWord(@target[1]), 0, Length(target), False, done);
  if Result = 0 then Result := direnter(nd.dp, nd.name, ip^.ino, DT_LNK);
  if Result <> 0 then ip^.din.di_nlink := 0;
  iput(ip);
  iput(nd.dp);
end;

function sc_readlink(var a: TSysArgs; var rv: LongInt): LongInt;
var path: ShortString; nd: TNamei; n: LongInt;
begin
  Result := getpath(a[0], path);
  if Result <> 0 then Exit;
  Result := namei(path, NLOOKUP, False, nd);
  if Result <> 0 then Exit;
  if (nd.ip^.din.di_mode and S_IFMT) <> S_IFLNK then
    Result := EINVAL
  else
  begin
    n := a[2];
    Result := readi(nd.ip, a[1], 0, n, True, rv);
  end;
  iput(nd.ip);
end;

function sc_mknod(var a: TSysArgs; var rv: LongInt): LongInt;
var path: ShortString; nd: TNamei; ip: PInode; err: LongInt;
begin
  if curproc^.euid <> 0 then Exit(EPERM);
  Result := getpath(a[0], path);
  if Result <> 0 then Exit;
  Result := namei(path, NCREATE, False, nd);
  if Result <> 0 then Exit;
  if nd.ip <> nil then
  begin
    ndrelease(nd);
    Exit(EEXIST);
  end;
  ip := ialloc(nd.dp, Word(a[1]), err);
  if ip = nil then
  begin
    iput(nd.dp);
    Exit(err);
  end;
  ip^.din.di_nlink := 1;
  ip^.din.di_db[0] := a[2];
  Result := direnter(nd.dp, nd.name, ip^.ino, dtypeof(ip^.din.di_mode));
  if Result <> 0 then ip^.din.di_nlink := 0;
  iput(ip);
  iput(nd.dp);
end;

function sc_chmod(var a: TSysArgs; var rv: LongInt): LongInt;
var path: ShortString; nd: TNamei;
begin
  Result := getpath(a[0], path);
  if Result <> 0 then Exit;
  Result := namei(path, NLOOKUP, True, nd);
  if Result <> 0 then Exit;
  if not owner(nd.ip) then Result := EPERM
  else
  begin
    nd.ip^.din.di_mode := (nd.ip^.din.di_mode and S_IFMT) or (a[1] and $FFF);
    itouch(nd.ip, ICHG);
  end;
  iput(nd.ip);
end;

function sc_chown(var a: TSysArgs; var rv: LongInt): LongInt;
var path: ShortString; nd: TNamei;
begin
  Result := getpath(a[0], path);
  if Result <> 0 then Exit;
  Result := namei(path, NLOOKUP, True, nd);
  if Result <> 0 then Exit;
  if curproc^.euid <> 0 then Result := EPERM
  else
  begin
    if LongInt(a[1]) <> -1 then nd.ip^.din.di_uid := a[1];
    if LongInt(a[2]) <> -1 then nd.ip^.din.di_gid := a[2];
    itouch(nd.ip, ICHG);
  end;
  iput(nd.ip);
end;

function sc_access(var a: TSysArgs; var rv: LongInt): LongInt;
var path: ShortString; nd: TNamei; svuid, svgid: LongInt;
begin
  Result := getpath(a[0], path);
  if Result <> 0 then Exit;
  svuid := curproc^.euid;
  svgid := curproc^.egid;
  curproc^.euid := curproc^.uid;
  curproc^.egid := curproc^.gid;
  Result := namei(path, NLOOKUP, True, nd);
  if Result = 0 then
  begin
    if (a[1] and 7) <> 0 then Result := iaccess(nd.ip, a[1] and 7);
    iput(nd.ip);
  end;
  curproc^.euid := svuid;
  curproc^.egid := svgid;
end;

function setdir(ua: LongWord; root: Boolean): LongInt;
var path: ShortString; nd: TNamei;
begin
  Result := getpath(ua, path);
  if Result <> 0 then Exit;
  Result := namei(path, NLOOKUP, True, nd);
  if Result <> 0 then Exit;
  if not isdir(nd.ip) then Result := ENOTDIR
  else Result := iaccess(nd.ip, X_OK);
  if Result <> 0 then
  begin
    iput(nd.ip);
    Exit;
  end;
  if root then
  begin
    if curproc^.rdir <> nil then iput(curproc^.rdir);
    curproc^.rdir := nd.ip;
  end
  else
  begin
    if curproc^.cdir <> nil then iput(curproc^.cdir);
    curproc^.cdir := nd.ip;
  end;
end;

function sc_chdir(var a: TSysArgs; var rv: LongInt): LongInt;
begin
  Result := setdir(a[0], False);
end;

function sc_fchdir(var a: TSysArgs; var rv: LongInt): LongInt;
var fp: PFile;
begin
  fp := getf(a[0]);
  if (fp = nil) or (fp^.ftype <> DTYPE_INODE) then Exit(EBADF);
  if not isdir(fp^.ip) then Exit(ENOTDIR);
  Result := iaccess(fp^.ip, X_OK);
  if Result <> 0 then Exit;
  iref(fp^.ip);
  if curproc^.cdir <> nil then iput(curproc^.cdir);
  curproc^.cdir := fp^.ip;
  Result := 0;
end;

function sc_chroot(var a: TSysArgs; var rv: LongInt): LongInt;
begin
  if curproc^.euid <> 0 then Exit(EPERM);
  Result := setdir(a[0], True);
end;

function sc_umask(var a: TSysArgs; var rv: LongInt): LongInt;
begin
  rv := curproc^.cmask;
  curproc^.cmask := a[0] and $1FF;
  Result := 0;
end;

function sc_sync(var a: TSysArgs; var rv: LongInt): LongInt;
begin
  fssync(False);
  Result := 0;
end;

function sc_fsync(var a: TSysArgs; var rv: LongInt): LongInt;
begin
  if getf(a[0]) = nil then Exit(EBADF);
  fssync(False);
  Result := 0;
end;

function sc_dup(var a: TSysArgs; var rv: LongInt): LongInt;
var fp: PFile; fd: LongInt;
begin
  fp := getf(a[0]);
  if fp = nil then Exit(EBADF);
  Result := fdalloc(0, fd);
  if Result <> 0 then Exit;
  curproc^.ofile[fd] := fp;
  Inc(fp^.count);
  rv := fd;
end;

function sc_dup2(var a: TSysArgs; var rv: LongInt): LongInt;
var fp: PFile; fd: LongInt;
begin
  fp := getf(a[0]);
  if fp = nil then Exit(EBADF);
  fd := a[1];
  if (fd < 0) or (fd >= NOFILE) then Exit(EBADF);
  rv := fd;
  if fd = LongInt(a[0]) then Exit(0);
  if curproc^.ofile[fd] <> nil then closef(curproc^.ofile[fd]);
  curproc^.ofile[fd] := fp;
  curproc^.ofileflags[fd] := 0;
  Inc(fp^.count);
  Result := 0;
end;

function sc_pipe(var a: TSysArgs; var rv: LongInt): LongInt;
var rf, wf: PFile; fds: array[0..1] of LongInt;
begin
  Result := pipealloc(rf, wf);
  if Result <> 0 then Exit;
  Result := fdalloc(0, fds[0]);
  if Result = 0 then
  begin
    curproc^.ofile[fds[0]] := rf;
    Result := fdalloc(0, fds[1]);
    if Result = 0 then curproc^.ofile[fds[1]] := wf
    else curproc^.ofile[fds[0]] := nil;
  end;
  if Result <> 0 then
  begin
    closef(rf);
    closef(wf);
    Exit;
  end;
  Result := copyout(@fds, a[0], 8);
end;

function sc_fcntl(var a: TSysArgs; var rv: LongInt): LongInt;
var fp: PFile; fd: LongInt;
begin
  fp := getf(a[0]);
  if fp = nil then Exit(EBADF);
  Result := 0;
  case a[1] of
    F_DUPFD:
      begin
        { the kernel runs without range checks: a start outside the table
          would reach past ofile }
        if (LongInt(a[2]) < 0) or (LongInt(a[2]) >= NOFILE) then Exit(EINVAL);
        Result := fdalloc(a[2], fd);
        if Result <> 0 then Exit;
        curproc^.ofile[fd] := fp;
        Inc(fp^.count);
        rv := fd;
      end;
    F_GETFD: rv := curproc^.ofileflags[a[0]];
    F_SETFD: curproc^.ofileflags[a[0]] := a[2] and FD_CLOEXEC;
    F_GETFL:
      begin
        case fp^.flag and (FREAD or FWRITE) of
          FREAD: rv := O_RDONLY;
          FWRITE: rv := O_WRONLY;
        else
          rv := O_RDWR;
        end;
        rv := rv or (fp^.flag and (O_APPEND or O_NONBLOCK));
      end;
    F_SETFL:
      fp^.flag := (fp^.flag and (FREAD or FWRITE)) or (a[2] and (O_APPEND or O_NONBLOCK));
  else
    Result := EINVAL;
  end;
end;

function sc_ioctl(var a: TSysArgs; var rv: LongInt): LongInt;
var fp: PFile; v: LongInt;
begin
  fp := getf(a[0]);
  if fp = nil then Exit(EBADF);
  if fp^.ftype = DTYPE_PIPE then
  begin
    if a[1] = FIONREAD then
    begin
      v := fp^.pipe^.count;
      Exit(copyout(@v, a[2], 4));
    end;
    Exit(ENOTTY);
  end;
  if (fp^.ip^.din.di_mode and S_IFMT) <> S_IFCHR then Exit(ENOTTY);
  Result := devioctl(fp^.ip^.din.di_db[0], a[1], a[2]);
end;

function sc_getdirentries(var a: TSysArgs; var rv: LongInt): LongInt;
var fp: PFile; n, base: LongInt;
begin
  fp := getf(a[0]);
  if (fp = nil) or (fp^.ftype <> DTYPE_INODE) then Exit(EBADF);
  if not isdir(fp^.ip) then Exit(ENOTDIR);
  n := LongInt(a[2]) and not (DIRBLKSIZ - 1);
  if n <= 0 then Exit(EINVAL);
  fp^.offset := fp^.offset and not (DIRBLKSIZ - 1);
  base := fp^.offset;
  Result := readi(fp^.ip, a[1], fp^.offset, n, True, rv);
  Inc(fp^.offset, rv);
  if (Result = 0) and (a[3] <> 0) then Result := copyout(@base, a[3], 4);
end;

function sc_getfsstat(var a: TSysArgs; var rv: LongInt): LongInt;
var info: array[0..7] of LongInt; n: LongWord;
begin
  { Carthage's own: total blocks, free blocks, total inodes, free
    inodes, block size, directories, 1 if it was clean when mounted,
    the time it was mounted }
  info[0] := sb.fs_size;
  info[1] := sb.fs_nbfree;
  info[2] := sb.fs_ncg * sb.fs_ipg;
  info[3] := sb.fs_nifree;
  info[4] := BSIZE;
  info[5] := sb.fs_ndir;
  if fswasclean then info[6] := 1 else info[6] := 0;
  info[7] := sb.fs_time;
  n := a[1];
  if (n = 0) or (n > SizeOf(info)) then n := SizeOf(info);
  if a[0] <> 0 then Result := copyout(@info, a[0], n) else Result := 0;
  rv := 1;
end;

end.
