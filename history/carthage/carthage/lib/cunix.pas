{ cunix.pas - the Unix interface for Carthage programs: system calls with
  Pascal strings, errno and its messages, the environment, signals, and
  a few helpers every command wants (number formatting, writing to a
  file descriptor). The system unit (carthage/rtl) does Pascal's own
  I/O; this is what a shell or ls needs beyond it.

  Every call returns -1 and sets errno when it fails, as in C.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit cunix;

{$mode objfpc}{$H-}{$R-}{$Q-}

interface

{ The call numbers, flags, error numbers and record layouts, shared with the
  kernel, so that the two cannot disagree. }
{$i sysent.inc}

type
  { A signal handler is called by the kernel's trampoline, with the C
    convention. }
  TSigHandler = procedure(sig: LongInt); cdecl;
  { argv and envp as the kernel wants them: an array of pointers to C strings,
    with nil at the end. }
  PPChar = ^PChar;
  TArgv = array[0..255] of PChar;
  PArgv = ^TArgv;

{ Set by the assembler part (carthage/rtl/crt0.s) when a call fails. }
var
  errno: LongInt; external name 'carthage_errno';

{ The trap itself: call number n with up to six arguments. The missing ones
  are 0, and the kernel does not look at them. }
function syscall(n: LongInt; a1: LongInt = 0; a2: LongInt = 0; a3: LongInt = 0;
  a4: LongInt = 0; a5: LongInt = 0; a6: LongInt = 0): LongInt; cdecl;
  external name 'carthage_syscall';

{ files }
{ 438 is octal 666: read and write for all, less the umask. }
function fdopen(const path: ShortString; flags: LongInt; mode: LongInt = 438): LongInt;
function fdclose(fd: LongInt): LongInt;
function fdread(fd: LongInt; var buf; n: LongInt): LongInt;
function fdwrite(fd: LongInt; const buf; n: LongInt): LongInt;
{ whence: 0 from the start, 1 from here, 2 from the end. }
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
{ "old" and "new" as in C: the existing file and the additional name. }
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
{ Raw directory entries, as many as fit in buf; opendir and readdir below are
  the easy way. }
function getdirentries(fd: LongInt; var buf; n: LongInt; var base: LongInt): LongInt;
function getfsstat(var info: array of LongInt): LongInt;
function sync: LongInt;
function getcwd: ShortString;

{ directories }
{ An open directory: its descriptor, and a buffer of entries being gone
  through. }
type
  TDir = record
    fd, len, pos, base: LongInt;
    buf: array[0..1023] of Byte;
  end;
function opendir(const path: ShortString; var d: TDir): Boolean;
{ The next name with its inode number and type (DT_...). False at the end. }
function readdir(var d: TDir; var name: ShortString; var ino: LongInt; var typ: LongInt): Boolean;
procedure closedir(var d: TDir);
function hostname: ShortString;

{ processes }
function fork: LongInt;
{ argv and envp end with nil. Comes back only when it failed. }
function execve(const path: ShortString; argv, envp: PPChar): LongInt;
function execv(const path: ShortString; argv: PPChar): LongInt;
{ options can be WNOHANG and WUNTRACED. }
function waitpid(pid: LongInt; var status: LongInt; options: LongInt): LongInt;
{ Ends the program at once: buffered output is not written and no exit
  procedures run. For a child after fork. }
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
{ Sets a handler and returns the old one. }
function signal(sig: LongInt; handler: TSigHandler): LongInt;
{ The same with a number: SIG_DFL, SIG_IGN or an address. }
function signalnum(sig: LongInt; h: LongWord): LongInt;
function sigprocmask(how: LongInt; mask: LongWord; var old: LongWord): LongInt;
function sigsuspend(mask: LongWord): LongInt;
function alarm(secs: LongInt): LongInt;
{ 60 ticks are a second. }
function sleepticks(ticks: LongInt): LongInt;
procedure sleepsec(secs: LongInt);
function reboot(how: LongInt): LongInt;
function kinfo(what: LongInt; var buf; len: LongInt): LongInt;
function unixtime: LongInt;
function settime(t: LongInt): LongInt;

{ These take apart what waitpid stored in status. The low seven bits are the
  signal that ended the process, or 0 for a normal exit, or $7F for a stopped
  one; the byte above has the exit code or the stopping signal. }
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
{ Is this descriptor a terminal? }
function isatty(fd: LongInt): Boolean;
{ The size of the terminal in characters. }
function winsize(fd: LongInt; var rows, cols: LongInt): Boolean;

{ errors }
function strerror(e: LongInt): ShortString;
{ Writes "program: what: reason" on descriptor 2, the reason from errno. }
procedure perror(const what: ShortString);

{ the environment }
function getenv(const name: ShortString): ShortString;
procedure setenv(const name, value: ShortString);
procedure unsetenv(const name: ShortString);
{ The environment as execve wants it. }
function environ: PPChar;
function envcount: LongInt;
{ The i-th "NAME=value". }
function envitem(i: LongInt): ShortString;

{ strings }
{ Copies a Pascal string into buf with a zero after it, and returns its
  address for a system call. Too long a string is cut. }
function cstr(const s: ShortString; var buf: array of Char): PChar;
function pstr(p: PChar): ShortString;
function itoa(n: LongInt): ShortString;
function utoa(n: LongWord): ShortString;
{ Pads with blanks on the left to w characters, for numbers. }
function padl(const s: ShortString; w: LongInt): ShortString;
{ The same on the right, for names. }
function padr(const s: ShortString; w: LongInt): ShortString;
{ Decimal text to number; False when it is not one. }
function atoi(const s: ShortString; var n: LongInt): Boolean;
{ Octal, for modes. }
function octal(const s: ShortString; var n: LongInt): Boolean;
function basename(const s: ShortString): ShortString;
function dirname(const s: ShortString): ShortString;
{ The mode as ls -l shows it, such as "-rwxr-xr-x". }
function modestr(mode: LongInt): ShortString;
{ "Dec 28 14:05", or with the year. }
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
    fd, len, pos: LongInt;            { file, bytes in buf, next one to give }
    eof: Boolean;
    buf: array[0..1023] of Char;
  end;
procedure lrinit(var r: TLineReader; fd: LongInt);
function lrread(var r: TLineReader; var line: ShortString): Boolean;
function lrgetc(var r: TLineReader; var c: Char): Boolean;

var
  { The name the program was called by, for its messages. }
  progname: ShortString;
  { What out has collected and not written yet. }
  outbuf: array[0..1023] of Char;
  outlen: LongInt;

implementation

{ The third argument of the program's start, stored by crt0.s. }
var
  envp: PPChar; external name 'operatingsystem_parameter_envp';
  { setenv keeps its own copy of the environment }
  envtab: array[0..63] of PChar;
  { The strings that envtab points at; at most 63 variables plus the nil. }
  envstore: array[0..63] of string[255];
  envn: LongInt;                        { variables in the table }
  envmine: Boolean;            { True once the table is used instead of envp }

{ The piece of code a handler returns to. It calls sigreturn (crt0.s). }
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
  { The numbers and addresses all travel as LongInt; both are 32 bits on this
    machine. }
  Result := syscall(SYS_open, LongInt(cstr(path, b)), flags, mode);
end;

function fdclose(fd: LongInt): LongInt;
begin Result := syscall(SYS_close, fd); end;

function fdread(fd: LongInt; var buf; n: LongInt): LongInt;
begin
  { A signal can break off a read. Carthage programs would only start it
    again, so it is done here. }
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
{ The kernel writes two LongInts; the open array is filled from a local copy. }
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
{ The kernel wants the length in bytes. }
begin Result := syscall(SYS_getfsstat, LongInt(@info[0]), (High(info) + 1) * 4); end;

function sync: LongInt;
begin Result := syscall(SYS_sync); end;

function getcwd: ShortString;
begin
  { Drive 0 is the current one. The system unit's GetDir does the work, with
    system calls (carthage/rtl/sysdir.inc). }
  GetDir(0, Result);
end;

function opendir(const path: ShortString; var d: TDir): Boolean;
begin
  d.fd := fdopen(path, O_RDONLY);
  d.len := 0;
  d.pos := 0;
  Result := d.fd >= 0;
  { A program started from here has no use for the open directory. }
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
    { A length of 0 would go round for ever; skip the rest of the buffer. }
    if e^.d_reclen = 0 then begin d.pos := d.len; Continue; end;
    Inc(d.pos, e^.d_reclen);
    { Inode 0 marks a deleted entry. }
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
  { Before a name is set, call it "lisa". }
  if kinfo(KINFO_HOST, b, SizeOf(b)) < 0 then Exit('lisa');
  b[63] := #0;
  Result := pstr(@b);
end;

function fork: LongInt;
begin Result := syscall(SYS_fork); end;

function execve(const path: ShortString; argv, envp: PPChar): LongInt;
var b: array[0..255] of Char;
begin Result := syscall(SYS_execve, LongInt(cstr(path, b)), LongInt(argv), LongInt(envp)); end;

{ The current environment, with what setenv has changed. }
function execv(const path: ShortString; argv: PPChar): LongInt;
begin Result := execve(path, argv, environ); end;

function waitpid(pid: LongInt; var status: LongInt; options: LongInt): LongInt;
begin
  repeat
    Result := syscall(SYS_wait4, pid, LongInt(@status), options, 0);
  { As with read, a signal is no reason to stop waiting. }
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
  { Restart the system call that the signal interrupted. }
  sa.sa_flags := SA_RESTART;
  { The fourth argument is Carthage's own: where the handler returns to. }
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
{ The kernel counts in ticks of the vertical retrace, 60 a second. }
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
{ A stopped process has $7F in the low bits and the signal above them. }
function WIFSTOPPED(s: LongInt): Boolean; begin Result := (s and $FF) = $7F; end;
function WSTOPSIG(s: LongInt): LongInt; begin Result := (s shr 8) and $FF; end;

function tcgetattr(fd: LongInt; var t: TTermios): LongInt;
begin Result := ioctl(fd, TIOCGETA, @t); end;

function tcsetattr(fd, how: LongInt; const t: TTermios): LongInt;
begin
  { At once, after the output has gone out, or that and throwing away what was
    typed but not read. }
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
{ Only a terminal has terminal settings to give. }
begin Result := tcgetattr(fd, t) >= 0; end;

{ False when it is not a terminal, and then the usual 24 by 80. }
function winsize(fd: LongInt; var rows, cols: LongInt): Boolean;
var w: TWinsize;
begin
  Result := ioctl(fd, TIOCGWINSZ, @w) >= 0;
  if Result then begin rows := w.ws_row; cols := w.ws_col; end
  else begin rows := 24; cols := 80; end;
end;

{ The wording is that of 4.4BSD. }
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

{ Makes a private copy of the environment the first time something is changed.
  Until then the strings on the stack are used as they are. }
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
  { The table always ends with nil, so it can be given to execve. }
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
    { PPChar is a pointer to pointers, so Inc moves on by four bytes. }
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
    { The name fits only if an equals sign comes right after it. }
    if (Length(s) > Length(name)) and (s[Length(name) + 1] = '=') and
       (Copy(s, 1, Length(name)) = name) then
      Exit(Copy(s, Length(name) + 2, 255));
    Inc(p);
  end;
end;

{ The place of a variable in the private table, or -1. }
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
  { A new variable, if there is room. }
  begin
    if envn >= High(envtab) then Exit;
    i := envn;
    Inc(envn);
    envtab[envn] := nil;
  end;
  { The zero has to fit into the string's 255 characters as well. }
  envstore[i] := Copy(name + '=' + value, 1, 254) + #0;
  envtab[i] := @envstore[i][1];
end;

procedure unsetenv(const name: ShortString);
var i, j: LongInt;
begin
  takeenv;
  i := envfind(name);
  if i < 0 then Exit;
  { Close the gap. The strings themselves move, so each pointer is set again. }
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
  { The digits come out last first. "repeat" so that 0 gives one digit. }
  repeat
    c := Chr(Ord('0') + n mod 10);
    Result := c + Result;
    n := n div 10;
  until n = 0;
end;

function itoa(n: LongInt): ShortString;
begin
  { The cast makes the most negative number come out right too: its negation
    is itself, and as an unsigned number that is 2147483648. }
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
  { A sign alone is not a number. }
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
  { Slashes at the end do not count: basename of "a/b/" is "b". }
  e := Length(s);
  while (e > 1) and (s[e] = '/') do Dec(e);
  i := e;
  while (i > 0) and (s[i] <> '/') do Dec(i);
  Result := Copy(s, i + 1, e - i);
  { Only slashes: give them back. }
  if Result = '' then Result := s;
end;

function dirname(const s: ShortString): ShortString;
var i: LongInt;
begin
  i := Length(s);
  { Off with the slashes at the end, then the last name, then the slashes
    before that. }
  while (i > 1) and (s[i] = '/') do Dec(i);
  while (i > 0) and (s[i] <> '/') do Dec(i);
  { No slash at all: the file is in the current directory. }
  if i = 0 then Exit('.');
  while (i > 1) and (s[i] = '/') do Dec(i);
  Result := Copy(s, 1, i);
end;

function modestr(mode: LongInt): ShortString;
const rwx: string[9] = 'rwxrwxrwx';
var i: LongInt;
begin
  { First the letter for the kind of file. }
  case mode and S_IFMT of
    S_IFDIR: Result := 'd';
    S_IFCHR: Result := 'c';
    S_IFBLK: Result := 'b';
    S_IFLNK: Result := 'l';
    S_IFIFO: Result := 'p';
  else Result := '-';
  end;
  { Then the nine permission bits, the owner's read bit (octal 400) first. }
  for i := 0 to 8 do
    if (mode and (1 shl (8 - i))) <> 0 then Result := Result + rwx[i + 1]
    else Result := Result + '-';
  { The special bits take the place of the x: small when x is set too, a
    capital when it is not. }
  if (mode and S_ISUID) <> 0 then
    if Result[4] = 'x' then Result[4] := 's' else Result[4] := 'S';
  if (mode and S_ISGID) <> 0 then
    if Result[7] = 'x' then Result[7] := 's' else Result[7] := 'S';
  if (mode and S_ISVTX) <> 0 then
    if Result[10] = 'x' then Result[10] := 't' else Result[10] := 'T';
end;

{ t is in seconds since 1970, and there are no time zones. }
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
  { Take off whole years, then whole months; what is left is the day. }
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
    { Hours and minutes with two digits. }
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
{ errputs is not buffered, so an error shows even if the program dies. }
end;

procedure flushout;
begin
  if outlen > 0 then fdwrite(1, outbuf, outlen);
  outlen := 0;
end;

procedure outc(c: Char);
begin
  { Flush first, so that there is always room. }
  if outlen >= SizeOf(outbuf) then flushout;
  outbuf[outlen] := c;
  Inc(outlen);
end;

procedure out(const s: ShortString);
var i: LongInt;
begin
  { A string is at most 255 characters and the buffer 1024, so after a flush
    it fits. }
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

{ One character from the buffer, which is filled again when it runs out. False
  at the end of the file, and on an error. }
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
      { Remember the end: on a terminal another read would wait for more. }
      r.eof := True;
      Exit(False);
    end;
  end;
  c := r.buf[r.pos];
  Inc(r.pos);
  Result := True;
end;

{ The next line without its line feed. False only when there was nothing left;
  a last line without a line feed is given as well. }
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
    { A Pascal string is full; the rest comes with the next call. }
    if Length(line) = 255 then Exit(True);
  end;
  Result := got;
end;

initialization
  progname := basename(ParamStr(0));
  outlen := 0;
{ Runs when the program ends normally, with Halt or at its last line, but not
  after _exit. }
finalization
  flushout;
end.
