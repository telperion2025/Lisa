{ cunix.pas - the Unix interface for Carthage programs: system calls with
  Pascal strings, errno and its messages, the environment, signals, and
  a few helpers every command wants (number formatting, writing to a
  file descriptor). The system unit (carthage/rtl) does Pascal's own
  I/O; this is what a shell or ls needs beyond it.

  Every call returns -1 and sets errno when it fails, as in C.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit cunix;

{$mode objfpc}{$H-}{$R-}{$Q-}

interface

{$i sysent.inc}

type
  TSigHandler = procedure(sig: LongInt); cdecl;
  PPChar = ^PChar;
  TArgv = array[0..255] of PChar;
  PArgv = ^TArgv;

var
  errno: LongInt; external name 'carthage_errno';

function syscall(n: LongInt; a1: LongInt = 0; a2: LongInt = 0; a3: LongInt = 0;
  a4: LongInt = 0; a5: LongInt = 0; a6: LongInt = 0): LongInt; cdecl;
  external name 'carthage_syscall';

{ files }
function fdopen(const path: ShortString; flags: LongInt; mode: LongInt = 438): LongInt;
function fdclose(fd: LongInt): LongInt;
function fdread(fd: LongInt; var buf; n: LongInt): LongInt;
function fdwrite(fd: LongInt; const buf; n: LongInt): LongInt;
function fdseek(fd, off, whence: LongInt): LongInt;
function fddup(fd: LongInt): LongInt;
function fddup2(fd, fd2: LongInt): LongInt;
function fdpipe(var fds: array of LongInt): LongInt;
function fcntl(fd, cmd, arg: LongInt): LongInt;
function ioctl(fd: LongInt; cmd: LongWord; arg: Pointer): LongInt;
function fstat(fd: LongInt; var st: TStat): LongInt;
function stat(const path: ShortString; var st: TStat): LongInt;
function lstat(const path: ShortString; var st: TStat): LongInt;
function access(const path: ShortString; mode: LongInt): LongInt;
function unlink(const path: ShortString): LongInt;
function link(const old, new: ShortString): LongInt;
function symlink(const target, path: ShortString): LongInt;
function readlink(const path: ShortString; var target: ShortString): LongInt;
function rename(const old, new: ShortString): LongInt;
function mkdir(const path: ShortString; mode: LongInt): LongInt;
function rmdir(const path: ShortString): LongInt;
function chdir(const path: ShortString): LongInt;
function chmod(const path: ShortString; mode: LongInt): LongInt;
function chown(const path: ShortString; uid, gid: LongInt): LongInt;
function mknod(const path: ShortString; mode, dev: LongInt): LongInt;
function umask(mask: LongInt): LongInt;
function getdirentries(fd: LongInt; var buf; n: LongInt; var base: LongInt): LongInt;
function getfsstat(var info: array of LongInt): LongInt;
function sync: LongInt;
function getcwd: ShortString;

{ directories }
type
  TDir = record
    fd, len, pos, base: LongInt;
    buf: array[0..1023] of Byte;
  end;
function opendir(const path: ShortString; var d: TDir): Boolean;
function readdir(var d: TDir; var name: ShortString; var ino: LongInt; var typ: LongInt): Boolean;
procedure closedir(var d: TDir);
function hostname: ShortString;

{ processes }
function fork: LongInt;
function execve(const path: ShortString; argv, envp: PPChar): LongInt;
function execv(const path: ShortString; argv: PPChar): LongInt;
function waitpid(pid: LongInt; var status: LongInt; options: LongInt): LongInt;
procedure _exit(code: LongInt);
function getpid: LongInt;
function getppid: LongInt;
function getuid: LongInt;
function geteuid: LongInt;
function getgid: LongInt;
function getegid: LongInt;
function setuid(uid: LongInt): LongInt;
function setgid(gid: LongInt): LongInt;
function getpgrp: LongInt;
function setpgid(pid, pgrp: LongInt): LongInt;
function setsid: LongInt;
function setlogin(const name: ShortString): LongInt;
function getlogin: ShortString;
function kill(pid, sig: LongInt): LongInt;
function signal(sig: LongInt; handler: TSigHandler): LongInt;
function signalnum(sig: LongInt; h: LongWord): LongInt;
function sigprocmask(how: LongInt; mask: LongWord; var old: LongWord): LongInt;
function sigsuspend(mask: LongWord): LongInt;
function alarm(secs: LongInt): LongInt;
function sleepticks(ticks: LongInt): LongInt;
procedure sleepsec(secs: LongInt);
function reboot(how: LongInt): LongInt;
function kinfo(what: LongInt; var buf; len: LongInt): LongInt;
function unixtime: LongInt;
function settime(t: LongInt): LongInt;

{ wait status }
function WIFEXITED(s: LongInt): Boolean;
function WEXITSTATUS(s: LongInt): LongInt;
function WIFSIGNALED(s: LongInt): Boolean;
function WTERMSIG(s: LongInt): LongInt;
function WIFSTOPPED(s: LongInt): Boolean;
function WSTOPSIG(s: LongInt): LongInt;

{ terminals }
function tcgetattr(fd: LongInt; var t: TTermios): LongInt;
function tcsetattr(fd, how: LongInt; const t: TTermios): LongInt;
function tcgetpgrp(fd: LongInt): LongInt;
function tcsetpgrp(fd, pgrp: LongInt): LongInt;
function isatty(fd: LongInt): Boolean;
function winsize(fd: LongInt; var rows, cols: LongInt): Boolean;

{ errors }
function strerror(e: LongInt): ShortString;
procedure perror(const what: ShortString);

{ the environment }
function getenv(const name: ShortString): ShortString;
procedure setenv(const name, value: ShortString);
procedure unsetenv(const name: ShortString);
function environ: PPChar;
function envcount: LongInt;
function envitem(i: LongInt): ShortString;

{ strings }
function cstr(const s: ShortString; var buf: array of Char): PChar;
function pstr(p: PChar): ShortString;
function itoa(n: LongInt): ShortString;
function utoa(n: LongWord): ShortString;
function padl(const s: ShortString; w: LongInt): ShortString;
function padr(const s: ShortString; w: LongInt): ShortString;
function atoi(const s: ShortString; var n: LongInt): Boolean;
function octal(const s: ShortString; var n: LongInt): Boolean;
function basename(const s: ShortString): ShortString;
function dirname(const s: ShortString): ShortString;
function modestr(mode: LongInt): ShortString;
function datestr(t: LongInt; withyear: Boolean): ShortString;

{ output on a descriptor, unbuffered: for messages and errors }
procedure fdputs(fd: LongInt; const s: ShortString);
procedure errputs(const s: ShortString);
procedure progerr(const msg: ShortString);   { "prog: msg" on fd 2 }

{ buffered standard output: flushed when full, by flushout, and when the
  program ends normally }
procedure out(const s: ShortString);
procedure outc(c: Char);
procedure outln(const s: ShortString);
procedure flushout;

{ reading lines from a descriptor; a line longer than 255 characters
  comes back in pieces }
type
  TLineReader = record
    fd, len, pos: LongInt;
    eof: Boolean;
    buf: array[0..1023] of Char;
  end;
procedure lrinit(var r: TLineReader; fd: LongInt);
function lrread(var r: TLineReader; var line: ShortString): Boolean;
function lrgetc(var r: TLineReader; var c: Char): Boolean;

var
  progname: ShortString;
  outbuf: array[0..1023] of Char;
  outlen: LongInt;

implementation

var
  envp: PPChar; external name 'operatingsystem_parameter_envp';
  { setenv keeps its own copy of the environment }
  envtab: array[0..63] of PChar;
  envstore: array[0..63] of string[255];
  envn: LongInt;
  envmine: Boolean;

procedure sigtramp; external name 'carthage_sigtramp';

function cstr(const s: ShortString; var buf: array of Char): PChar;
var n: LongInt;
begin
  n := Length(s);
  if n > High(buf) then n := High(buf);
  if n > 0 then Move(s[1], buf[0], n);
  buf[n] := #0;
  Result := @buf[0];
end;

function pstr(p: PChar): ShortString;
var n: LongInt;
begin
  n := 0;
  if p <> nil then
    while (n < 255) and (p[n] <> #0) do Inc(n);
  SetLength(Result, n);
  if n > 0 then Move(p^, Result[1], n);
end;

function fdopen(const path: ShortString; flags: LongInt; mode: LongInt): LongInt;
var b: array[0..255] of Char;
begin
  Result := syscall(SYS_open, LongInt(cstr(path, b)), flags, mode);
end;

function fdclose(fd: LongInt): LongInt;
begin Result := syscall(SYS_close, fd); end;

function fdread(fd: LongInt; var buf; n: LongInt): LongInt;
begin
  repeat
    Result := syscall(SYS_read, fd, LongInt(@buf), n);
  until (Result >= 0) or (errno <> EINTR);
end;

function fdwrite(fd: LongInt; const buf; n: LongInt): LongInt;
begin
  repeat
    Result := syscall(SYS_write, fd, LongInt(@buf), n);
  until (Result >= 0) or (errno <> EINTR);
end;

function fdseek(fd, off, whence: LongInt): LongInt;
begin Result := syscall(SYS_lseek, fd, off, whence); end;

function fddup(fd: LongInt): LongInt;
begin Result := syscall(SYS_dup, fd); end;

function fddup2(fd, fd2: LongInt): LongInt;
begin Result := syscall(SYS_dup2, fd, fd2); end;

function fdpipe(var fds: array of LongInt): LongInt;
var f: array[0..1] of LongInt;
begin
  Result := syscall(SYS_pipe, LongInt(@f));
  if Result >= 0 then begin fds[0] := f[0]; fds[1] := f[1]; Result := 0; end;
end;

function fcntl(fd, cmd, arg: LongInt): LongInt;
begin Result := syscall(SYS_fcntl, fd, cmd, arg); end;

function ioctl(fd: LongInt; cmd: LongWord; arg: Pointer): LongInt;
begin Result := syscall(SYS_ioctl, fd, LongInt(cmd), LongInt(arg)); end;

function fstat(fd: LongInt; var st: TStat): LongInt;
begin Result := syscall(SYS_fstat, fd, LongInt(@st)); end;

function stat(const path: ShortString; var st: TStat): LongInt;
var b: array[0..255] of Char;
begin Result := syscall(SYS_stat, LongInt(cstr(path, b)), LongInt(@st)); end;

function lstat(const path: ShortString; var st: TStat): LongInt;
var b: array[0..255] of Char;
begin Result := syscall(SYS_lstat, LongInt(cstr(path, b)), LongInt(@st)); end;

function access(const path: ShortString; mode: LongInt): LongInt;
var b: array[0..255] of Char;
begin Result := syscall(SYS_access, LongInt(cstr(path, b)), mode); end;

function unlink(const path: ShortString): LongInt;
var b: array[0..255] of Char;
begin Result := syscall(SYS_unlink, LongInt(cstr(path, b))); end;

function link(const old, new: ShortString): LongInt;
var b, c: array[0..255] of Char;
begin Result := syscall(SYS_link, LongInt(cstr(old, b)), LongInt(cstr(new, c))); end;

function symlink(const target, path: ShortString): LongInt;
var b, c: array[0..255] of Char;
begin Result := syscall(SYS_symlink, LongInt(cstr(target, b)), LongInt(cstr(path, c))); end;

function readlink(const path: ShortString; var target: ShortString): LongInt;
var b, c: array[0..255] of Char;
begin
  Result := syscall(SYS_readlink, LongInt(cstr(path, b)), LongInt(@c), 255);
  if Result >= 0 then
  begin
    SetLength(target, Result);
    if Result > 0 then Move(c, target[1], Result);
  end;
end;

function rename(const old, new: ShortString): LongInt;
var b, c: array[0..255] of Char;
begin Result := syscall(SYS_rename, LongInt(cstr(old, b)), LongInt(cstr(new, c))); end;

function mkdir(const path: ShortString; mode: LongInt): LongInt;
var b: array[0..255] of Char;
begin Result := syscall(SYS_mkdir, LongInt(cstr(path, b)), mode); end;

function rmdir(const path: ShortString): LongInt;
var b: array[0..255] of Char;
begin Result := syscall(SYS_rmdir, LongInt(cstr(path, b))); end;

function chdir(const path: ShortString): LongInt;
var b: array[0..255] of Char;
begin Result := syscall(SYS_chdir, LongInt(cstr(path, b))); end;

function chmod(const path: ShortString; mode: LongInt): LongInt;
var b: array[0..255] of Char;
begin Result := syscall(SYS_chmod, LongInt(cstr(path, b)), mode); end;

function chown(const path: ShortString; uid, gid: LongInt): LongInt;
var b: array[0..255] of Char;
begin Result := syscall(SYS_chown, LongInt(cstr(path, b)), uid, gid); end;

function mknod(const path: ShortString; mode, dev: LongInt): LongInt;
var b: array[0..255] of Char;
begin Result := syscall(SYS_mknod, LongInt(cstr(path, b)), mode, dev); end;

function umask(mask: LongInt): LongInt;
begin Result := syscall(SYS_umask, mask); end;

function getdirentries(fd: LongInt; var buf; n: LongInt; var base: LongInt): LongInt;
begin Result := syscall(SYS_getdirentries, fd, LongInt(@buf), n, LongInt(@base)); end;

function getfsstat(var info: array of LongInt): LongInt;
begin Result := syscall(SYS_getfsstat, LongInt(@info[0]), (High(info) + 1) * 4); end;

function sync: LongInt;
begin Result := syscall(SYS_sync); end;

function getcwd: ShortString;
begin
  GetDir(0, Result);
end;

function opendir(const path: ShortString; var d: TDir): Boolean;
begin
  d.fd := fdopen(path, O_RDONLY);
  d.len := 0;
  d.pos := 0;
  Result := d.fd >= 0;
  if Result then fcntl(d.fd, F_SETFD, FD_CLOEXEC);
end;

function readdir(var d: TDir; var name: ShortString; var ino: LongInt; var typ: LongInt): Boolean;
var e: PDirent;
begin
  while True do
  begin
    if d.pos >= d.len then
    begin
      d.len := getdirentries(d.fd, d.buf, SizeOf(d.buf), d.base);
      d.pos := 0;
      if d.len <= 0 then Exit(False);
    end;
    e := PDirent(@d.buf[d.pos]);
    if e^.d_reclen = 0 then begin d.pos := d.len; Continue; end;
    Inc(d.pos, e^.d_reclen);
    if e^.d_ino <> 0 then
    begin
      SetLength(name, e^.d_namlen);
      if e^.d_namlen > 0 then Move(e^.d_name[0], name[1], e^.d_namlen);
      ino := e^.d_ino;
      typ := e^.d_type;
      Exit(True);
    end;
  end;
end;

procedure closedir(var d: TDir);
begin
  if d.fd >= 0 then fdclose(d.fd);
  d.fd := -1;
end;

function hostname: ShortString;
var b: array[0..63] of Char;
begin
  if kinfo(KINFO_HOST, b, SizeOf(b)) < 0 then Exit('lisa');
  b[63] := #0;
  Result := pstr(@b);
end;

function fork: LongInt;
begin Result := syscall(SYS_fork); end;

function execve(const path: ShortString; argv, envp: PPChar): LongInt;
var b: array[0..255] of Char;
begin Result := syscall(SYS_execve, LongInt(cstr(path, b)), LongInt(argv), LongInt(envp)); end;

function execv(const path: ShortString; argv: PPChar): LongInt;
begin Result := execve(path, argv, environ); end;

function waitpid(pid: LongInt; var status: LongInt; options: LongInt): LongInt;
begin
  repeat
    Result := syscall(SYS_wait4, pid, LongInt(@status), options, 0);
  until (Result >= 0) or (errno <> EINTR);
end;

procedure _exit(code: LongInt);
begin
  syscall(SYS_exit, code);
end;

function getpid: LongInt; begin Result := syscall(SYS_getpid); end;
function getppid: LongInt; begin Result := syscall(SYS_getppid); end;
function getuid: LongInt; begin Result := syscall(SYS_getuid); end;
function geteuid: LongInt; begin Result := syscall(SYS_geteuid); end;
function getgid: LongInt; begin Result := syscall(SYS_getgid); end;
function getegid: LongInt; begin Result := syscall(SYS_getegid); end;
function setuid(uid: LongInt): LongInt; begin Result := syscall(SYS_setuid, uid); end;
function setgid(gid: LongInt): LongInt; begin Result := syscall(SYS_setgid, gid); end;
function getpgrp: LongInt; begin Result := syscall(SYS_getpgrp); end;
function setpgid(pid, pgrp: LongInt): LongInt; begin Result := syscall(SYS_setpgid, pid, pgrp); end;
function setsid: LongInt; begin Result := syscall(SYS_setsid); end;

function setlogin(const name: ShortString): LongInt;
var b: array[0..255] of Char;
begin Result := syscall(SYS_setlogin, LongInt(cstr(name, b))); end;

function getlogin: ShortString;
var b: array[0..31] of Char;
begin
  if syscall(SYS_getlogin, LongInt(@b), 32) < 0 then Exit('');
  b[31] := #0;
  Result := pstr(@b);
end;

function kill(pid, sig: LongInt): LongInt;
begin Result := syscall(SYS_kill, pid, sig); end;

function signalnum(sig: LongInt; h: LongWord): LongInt;
var sa, osa: TSigaction;
begin
  sa.sa_handler := h;
  sa.sa_mask := 0;
  sa.sa_flags := SA_RESTART;
  Result := syscall(SYS_sigaction, sig, LongInt(@sa), LongInt(@osa), LongInt(@sigtramp));
  if Result >= 0 then Result := osa.sa_handler;
end;

function signal(sig: LongInt; handler: TSigHandler): LongInt;
begin
  Result := signalnum(sig, LongWord(Pointer(handler)));
end;

function sigprocmask(how: LongInt; mask: LongWord; var old: LongWord): LongInt;
begin Result := syscall(SYS_sigprocmask, how, LongInt(mask), LongInt(@old)); end;

function sigsuspend(mask: LongWord): LongInt;
begin Result := syscall(SYS_sigsuspend, LongInt(mask)); end;

function alarm(secs: LongInt): LongInt; begin Result := syscall(SYS_alarm, secs); end;
function sleepticks(ticks: LongInt): LongInt; begin Result := syscall(SYS_sleep, ticks); end;
procedure sleepsec(secs: LongInt); begin syscall(SYS_sleep, secs * 60); end;
function reboot(how: LongInt): LongInt; begin Result := syscall(SYS_reboot, how); end;

function kinfo(what: LongInt; var buf; len: LongInt): LongInt;
begin Result := syscall(SYS_kinfo, what, LongInt(@buf), len); end;

function unixtime: LongInt;
var tv: TTimeval;
begin
  if syscall(SYS_gettimeofday, LongInt(@tv), 0) < 0 then Exit(0);
  Result := tv.tv_sec;
end;

function settime(t: LongInt): LongInt;
var tv: TTimeval;
begin
  tv.tv_sec := t;
  tv.tv_usec := 0;
  Result := syscall(SYS_settimeofday, LongInt(@tv), 0);
end;

function WIFEXITED(s: LongInt): Boolean; begin Result := (s and $7F) = 0; end;
function WEXITSTATUS(s: LongInt): LongInt; begin Result := (s shr 8) and $FF; end;
function WIFSIGNALED(s: LongInt): Boolean; begin Result := ((s and $7F) <> 0) and ((s and $7F) <> $7F); end;
function WTERMSIG(s: LongInt): LongInt; begin Result := s and $7F; end;
function WIFSTOPPED(s: LongInt): Boolean; begin Result := (s and $FF) = $7F; end;
function WSTOPSIG(s: LongInt): LongInt; begin Result := (s shr 8) and $FF; end;

function tcgetattr(fd: LongInt; var t: TTermios): LongInt;
begin Result := ioctl(fd, TIOCGETA, @t); end;

function tcsetattr(fd, how: LongInt; const t: TTermios): LongInt;
begin
  case how of
    TCSADRAIN: Result := ioctl(fd, TIOCSETAW, @t);
    TCSAFLUSH: Result := ioctl(fd, TIOCSETAF, @t);
  else Result := ioctl(fd, TIOCSETA, @t);
  end;
end;

function tcgetpgrp(fd: LongInt): LongInt;
var pg: LongInt;
begin
  if ioctl(fd, TIOCGPGRP, @pg) < 0 then Exit(-1);
  Result := pg;
end;

function tcsetpgrp(fd, pgrp: LongInt): LongInt;
begin Result := ioctl(fd, TIOCSPGRP, @pgrp); end;

function isatty(fd: LongInt): Boolean;
var t: TTermios;
begin Result := tcgetattr(fd, t) >= 0; end;

function winsize(fd: LongInt; var rows, cols: LongInt): Boolean;
var w: TWinsize;
begin
  Result := ioctl(fd, TIOCGWINSZ, @w) >= 0;
  if Result then begin rows := w.ws_row; cols := w.ws_col; end
  else begin rows := 24; cols := 80; end;
end;

function strerror(e: LongInt): ShortString;
begin
  case e of
    EPERM: Result := 'Operation not permitted';
    ENOENT: Result := 'No such file or directory';
    ESRCH: Result := 'No such process';
    EINTR: Result := 'Interrupted system call';
    EIO: Result := 'Input/output error';
    ENXIO: Result := 'Device not configured';
    E2BIG: Result := 'Argument list too long';
    ENOEXEC: Result := 'Exec format error';
    EBADF: Result := 'Bad file descriptor';
    ECHILD: Result := 'No child processes';
    EDEADLK: Result := 'Resource deadlock avoided';
    ENOMEM: Result := 'Cannot allocate memory';
    EACCES: Result := 'Permission denied';
    EFAULT: Result := 'Bad address';
    EBUSY: Result := 'Device busy';
    EEXIST: Result := 'File exists';
    EXDEV: Result := 'Cross-device link';
    ENODEV: Result := 'Operation not supported by device';
    ENOTDIR: Result := 'Not a directory';
    EISDIR: Result := 'Is a directory';
    EINVAL: Result := 'Invalid argument';
    ENFILE: Result := 'Too many open files in system';
    EMFILE: Result := 'Too many open files';
    ENOTTY: Result := 'Inappropriate ioctl for device';
    ETXTBSY: Result := 'Text file busy';
    EFBIG: Result := 'File too large';
    ENOSPC: Result := 'No space left on device';
    ESPIPE: Result := 'Illegal seek';
    EROFS: Result := 'Read-only file system';
    EMLINK: Result := 'Too many links';
    EPIPE: Result := 'Broken pipe';
    EDOM: Result := 'Numerical argument out of domain';
    ERANGE: Result := 'Result too large';
    EAGAIN: Result := 'Resource temporarily unavailable';
    ELOOP: Result := 'Too many levels of symbolic links';
    ENAMETOOLONG: Result := 'File name too long';
    ENOTEMPTY: Result := 'Directory not empty';
    ENOSYS: Result := 'Function not implemented';
  else
    Result := 'Error ' + itoa(e);
  end;
end;

procedure perror(const what: ShortString);
begin
  if what <> '' then errputs(what + ': ' + strerror(errno) + #10)
  else errputs(strerror(errno) + #10);
end;

{ ---- the environment ---- }

procedure takeenv;
var p: PPChar;
begin
  if envmine then Exit;
  envmine := True;
  envn := 0;
  p := envp;
  if p <> nil then
    while (p^ <> nil) and (envn < High(envtab)) do
    begin
      envstore[envn] := pstr(p^) + #0;
      envtab[envn] := @envstore[envn][1];
      Inc(envn);
      Inc(p);
    end;
  envtab[envn] := nil;
end;

function environ: PPChar;
begin
  if envmine then Result := @envtab[0] else Result := envp;
end;

function envcount: LongInt;
var p: PPChar;
begin
  Result := 0;
  p := environ;
  if p <> nil then
    while p^ <> nil do begin Inc(Result); Inc(p); end;
end;

function envitem(i: LongInt): ShortString;
var p: PPChar;
begin
  p := environ;
  Inc(p, i);
  Result := pstr(p^);
end;

function getenv(const name: ShortString): ShortString;
var p: PPChar; s: ShortString;
begin
  Result := '';
  p := environ;
  if p = nil then Exit;
  while p^ <> nil do
  begin
    s := pstr(p^);
    if (Length(s) > Length(name)) and (s[Length(name) + 1] = '=') and
       (Copy(s, 1, Length(name)) = name) then
      Exit(Copy(s, Length(name) + 2, 255));
    Inc(p);
  end;
end;

function envfind(const name: ShortString): LongInt;
var i: LongInt;
begin
  for i := 0 to envn - 1 do
    if (Copy(envstore[i], 1, Length(name) + 1) = name + '=') then Exit(i);
  Result := -1;
end;

procedure setenv(const name, value: ShortString);
var i: LongInt;
begin
  takeenv;
  i := envfind(name);
  if i < 0 then
  begin
    if envn >= High(envtab) then Exit;
    i := envn;
    Inc(envn);
    envtab[envn] := nil;
  end;
  envstore[i] := Copy(name + '=' + value, 1, 254) + #0;
  envtab[i] := @envstore[i][1];
end;

procedure unsetenv(const name: ShortString);
var i, j: LongInt;
begin
  takeenv;
  i := envfind(name);
  if i < 0 then Exit;
  for j := i to envn - 2 do
  begin
    envstore[j] := envstore[j + 1];
    envtab[j] := @envstore[j][1];
  end;
  Dec(envn);
  envtab[envn] := nil;
end;

{ ---- strings ---- }

function utoa(n: LongWord): ShortString;
var c: Char;
begin
  Result := '';
  repeat
    c := Chr(Ord('0') + n mod 10);
    Result := c + Result;
    n := n div 10;
  until n = 0;
end;

function itoa(n: LongInt): ShortString;
begin
  if n < 0 then Result := '-' + utoa(LongWord(-n)) else Result := utoa(n);
end;

function padl(const s: ShortString; w: LongInt): ShortString;
begin
  Result := s;
  while Length(Result) < w do Result := ' ' + Result;
end;

function padr(const s: ShortString; w: LongInt): ShortString;
begin
  Result := s;
  while Length(Result) < w do Result := Result + ' ';
end;

function atoi(const s: ShortString; var n: LongInt): Boolean;
var i: LongInt; neg: Boolean;
begin
  n := 0;
  i := 1;
  neg := False;
  if (s <> '') and (s[1] in ['-', '+']) then begin neg := s[1] = '-'; i := 2; end;
  Result := i <= Length(s);
  while i <= Length(s) do
  begin
    if not (s[i] in ['0'..'9']) then Exit(False);
    n := n * 10 + Ord(s[i]) - Ord('0');
    Inc(i);
  end;
  if neg then n := -n;
end;

function octal(const s: ShortString; var n: LongInt): Boolean;
var i: LongInt;
begin
  n := 0;
  Result := s <> '';
  for i := 1 to Length(s) do
  begin
    if not (s[i] in ['0'..'7']) then Exit(False);
    n := n * 8 + Ord(s[i]) - Ord('0');
  end;
end;

function basename(const s: ShortString): ShortString;
var i, e: LongInt;
begin
  e := Length(s);
  while (e > 1) and (s[e] = '/') do Dec(e);
  i := e;
  while (i > 0) and (s[i] <> '/') do Dec(i);
  Result := Copy(s, i + 1, e - i);
  if Result = '' then Result := s;
end;

function dirname(const s: ShortString): ShortString;
var i: LongInt;
begin
  i := Length(s);
  while (i > 1) and (s[i] = '/') do Dec(i);
  while (i > 0) and (s[i] <> '/') do Dec(i);
  if i = 0 then Exit('.');
  while (i > 1) and (s[i] = '/') do Dec(i);
  Result := Copy(s, 1, i);
end;

function modestr(mode: LongInt): ShortString;
const rwx: string[9] = 'rwxrwxrwx';
var i: LongInt;
begin
  case mode and S_IFMT of
    S_IFDIR: Result := 'd';
    S_IFCHR: Result := 'c';
    S_IFBLK: Result := 'b';
    S_IFLNK: Result := 'l';
    S_IFIFO: Result := 'p';
  else Result := '-';
  end;
  for i := 0 to 8 do
    if (mode and (1 shl (8 - i))) <> 0 then Result := Result + rwx[i + 1]
    else Result := Result + '-';
  if (mode and S_ISUID) <> 0 then
    if Result[4] = 'x' then Result[4] := 's' else Result[4] := 'S';
  if (mode and S_ISGID) <> 0 then
    if Result[7] = 'x' then Result[7] := 's' else Result[7] := 'S';
  if (mode and S_ISVTX) <> 0 then
    if Result[10] = 'x' then Result[10] := 't' else Result[10] := 'T';
end;

function datestr(t: LongInt; withyear: Boolean): ShortString;
const
  mon: array[0..11] of string[3] = ('Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec');
  mdays: array[0..11] of LongInt = (31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31);
var days, secs, y, m, dl: LongInt;
    two: string[2];
begin
  if t < 0 then t := 0;
  days := t div 86400;
  secs := t mod 86400;
  y := 1970;
  while True do
  begin
    if (y mod 4 = 0) and ((y mod 100 <> 0) or (y mod 400 = 0)) then dl := 366 else dl := 365;
    if days < dl then Break;
    Dec(days, dl);
    Inc(y);
  end;
  m := 0;
  while True do
  begin
    dl := mdays[m];
    if (m = 1) and (y mod 4 = 0) and ((y mod 100 <> 0) or (y mod 400 = 0)) then dl := 29;
    if days < dl then Break;
    Dec(days, dl);
    Inc(m);
  end;
  Result := mon[m] + ' ' + padl(itoa(days + 1), 2) + ' ';
  if withyear then Result := Result + ' ' + itoa(y)
  else
  begin
    two := itoa(secs div 3600);
    if Length(two) < 2 then two := '0' + two;
    Result := Result + two + ':';
    two := itoa((secs div 60) mod 60);
    if Length(two) < 2 then two := '0' + two;
    Result := Result + two;
  end;
end;

procedure fdputs(fd: LongInt; const s: ShortString);
begin
  if s <> '' then fdwrite(fd, s[1], Length(s));
end;

procedure errputs(const s: ShortString);
begin
  fdputs(2, s);
end;

procedure progerr(const msg: ShortString);
begin
  errputs(progname + ': ' + msg + #10);
end;

procedure flushout;
begin
  if outlen > 0 then fdwrite(1, outbuf, outlen);
  outlen := 0;
end;

procedure outc(c: Char);
begin
  if outlen >= SizeOf(outbuf) then flushout;
  outbuf[outlen] := c;
  Inc(outlen);
end;

procedure out(const s: ShortString);
var i: LongInt;
begin
  if outlen + Length(s) > SizeOf(outbuf) then flushout;
  for i := 1 to Length(s) do
  begin
    outbuf[outlen] := s[i];
    Inc(outlen);
  end;
end;

procedure outln(const s: ShortString);
begin
  out(s);
  outc(#10);
end;

procedure lrinit(var r: TLineReader; fd: LongInt);
begin
  r.fd := fd;
  r.len := 0;
  r.pos := 0;
  r.eof := False;
end;

function lrgetc(var r: TLineReader; var c: Char): Boolean;
begin
  if r.pos >= r.len then
  begin
    if r.eof then Exit(False);
    r.len := fdread(r.fd, r.buf, SizeOf(r.buf));
    r.pos := 0;
    if r.len <= 0 then
    begin
      r.len := 0;
      r.eof := True;
      Exit(False);
    end;
  end;
  c := r.buf[r.pos];
  Inc(r.pos);
  Result := True;
end;

function lrread(var r: TLineReader; var line: ShortString): Boolean;
var c: Char; got: Boolean;
begin
  line := '';
  got := False;
  while lrgetc(r, c) do
  begin
    got := True;
    if c = #10 then Exit(True);
    line := line + c;
    if Length(line) = 255 then Exit(True);
  end;
  Result := got;
end;

initialization
  progname := basename(ParamStr(0));
  outlen := 0;
finalization
  flushout;
end.
