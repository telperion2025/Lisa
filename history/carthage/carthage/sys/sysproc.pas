{ sysproc.pas - the process system calls (roadmap steps 928 and 935):
  fork, execve, exit, wait4, signals, process groups and sessions, the
  break, time, reboot and Carthage's kinfo.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit sysproc;

{$mode objfpc}{$H-}{$R-}{$Q-}

interface

uses kern, sysent, sysfile, machdep;

function sc_fork(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_execve(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_exit(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_wait4(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_getpid(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_getppid(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_getuid(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_geteuid(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_getgid(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_getegid(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_setuid(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_setgid(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_kill(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_sigaction(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_sigprocmask(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_sigsuspend(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_sigreturn(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_getpgrp(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_setpgid(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_setsid(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_gettimeofday(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_settimeofday(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_reboot(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_break(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_alarm(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_sleep(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_kinfo(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_getlogin(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_setlogin(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_getrusage(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_nosys(var a: TSysArgs; var rv: LongInt): LongInt;
function sc_nop(var a: TSysArgs; var rv: LongInt): LongInt;

function kexec(const path: ShortString; const arg0: ShortString): LongInt;
procedure shutdown(how: LongInt);

implementation

uses cons, hd, ffs, file_, tty, bio;

type
  { The header of a program file. }
  TAout = packed record
    a_magic: LongWord;
    a_text, a_data, a_bss, a_entry: LongWord;
    a_stack: LongWord;
    a_spare: array[0..1] of LongWord;
  end;

var
  { The arguments and environment on their way to the new program, and space
    to rearrange them for a script. }
  execbuf: array[0..ARGMAX - 1] of Char;
  tmp: array[0..ARGMAX - 1] of Char;

{ Up to a whole page of the MMU. }
function round512(n: LongWord): LongWord; inline;
begin
  Result := (n + 511) and not LongWord(511);
end;

{ ---- fork ---- }

{ fork: a second process with the same memory, files and signals. }
function sc_fork(var a: TSysArgs; var rv: LongInt): LongInt;
var
  p, np: PProc;
  i: LongInt;
  sz, addr, daddr: LongWord;
  tf: PTrapFrame;
  sp: PLongWord;
begin
  p := curproc;
  np := allocproc;
  if np = nil then Exit(EAGAIN);
  { Inherit everything but the pending signals and the times. }
  np^.ppid := p^.pid;
  np^.pgrp := p^.pgrp;
  np^.session := p^.session;
  np^.uid := p^.uid; np^.euid := p^.euid;
  np^.gid := p^.gid; np^.egid := p^.egid;
  np^.sigmask := p^.sigmask;
  np^.sigignore := p^.sigignore;
  np^.sigcatch := p^.sigcatch;
  np^.sighand := p^.sighand;
  np^.sigsamask := p^.sigsamask;
  np^.sigflags := p^.sigflags;
  np^.sigtramp := p^.sigtramp;
  np^.cmask := p^.cmask;
  np^.ttyp := p^.ttyp;
  np^.comm := p^.comm;
  np^.logname := p^.logname;
  { The directories and files get one more user each. }
  np^.cdir := p^.cdir;
  if np^.cdir <> nil then iref(np^.cdir);
  np^.rdir := p^.rdir;
  if np^.rdir <> nil then iref(np^.rdir);
  for i := 0 to NOFILE - 1 do
  begin
    np^.ofile[i] := p^.ofile[i];
    np^.ofileflags[i] := p^.ofileflags[i];
    if np^.ofile[i] <> nil then Inc(np^.ofile[i]^.count);
  end;
  np^.tsize := p^.tsize;
  np^.dsize := p^.dsize;
  np^.ssize := p^.ssize;
  { memory: a copy of the parent, or straight to swap if there is no room }
  sz := imagesize(p);
  addr := procmalloc(sz, p, np);
  if addr <> 0 then
  begin
    bcopy(Pointer(p^.paddr), Pointer(addr), sz);
    np^.paddr := addr;
    np^.flag := SLOAD;
  end
  else
  begin
    daddr := rmalloc(swapmap, sz shr 9);
    { No memory and no swap either: undo everything. }
    if daddr = 0 then
    begin
      np^.tsize := 0; np^.dsize := 0; np^.ssize := 0;
      np^.flag := SLOAD;
      for i := 0 to NOFILE - 1 do
        if np^.ofile[i] <> nil then closef(np^.ofile[i]);
      if np^.cdir <> nil then iput(np^.cdir);
      if np^.rdir <> nil then iput(np^.rdir);
      np^.stat := SNONE;
      Exit(ENOMEM);
    end;
    for i := 0 to LongInt(sz shr 9) - 1 do
      hdwrite(LongInt(daddr) + i, Pointer(p^.paddr + LongWord(i) * 512));
    np^.swaddr := LongInt(daddr);
    np^.flag := 0;
    Inc(nswapout);
  end;
  { the child's kernel stack: a copy of this trap frame, returning 0,
    under a return address that resume takes to forkret }
  tf := PTrapFrame(@np^.kstk[KSTACK - SizeOf(TTrapFrame)]);
  tf^ := p^.tf^;
  tf^.d[0] := 0;
  tf^.sr := tf^.sr and not 1;
  np^.tf := tf;
  sp := PLongWord(Pointer(LongWord(tf) - 4));
  sp^ := LongWord(@forkret_addr);
  np^.ctx.a[7] := LongWord(sp);
  np^.ctx.sr := $2000;
  np^.stat := SRUN;
  rv := np^.pid;
  Result := 0;
end;

{ ---- exec ---- }

{ execbuf holds argc strings then envc strings, each ending in NUL }
{ Replaces the current process's program. Up to the point marked below an
  error leaves the old program running. }
function doexec(const path: ShortString; argc, envc, nbytes: LongInt): LongInt;
var
  nd: TNamei;
  ip: PInode;
  hdr: TAout;
  done, i, n, k: LongInt;
  p: PProc;
  tsz, dsz, ssz, addr, sp, strbase, ua, pa: LongWord;
  interp, iarg, line: ShortString;
  tlen, skip: LongInt;
  tf: PTrapFrame;
  loops: LongInt;
begin
  p := curproc;
  loops := 0;
  interp := path;
  { A script takes one more turn, for its interpreter. }
  while True do
  begin
    Result := namei(interp, NLOOKUP, True, nd);
    if Result <> 0 then Exit;
    ip := nd.ip;
    if (ip^.din.di_mode and S_IFMT) <> S_IFREG then
    begin
      iput(ip);
      Exit(EACCES);
    end;
    Result := iaccess(ip, X_OK);
    if Result <> 0 then
    begin
      iput(ip);
      Exit;
    end;
    bzero(@hdr, SizeOf(hdr));
    Result := readi(ip, LongWord(@hdr), 0, SizeOf(hdr), False, done);
    if Result <> 0 then
    begin
      iput(ip);
      Exit;
    end;
    { "#!" at the start of a file. }
    if (done >= 2) and (PChar(@hdr)[0] = '#') and (PChar(@hdr)[1] = '!') and (loops = 0) then
    begin
      { #! interpreter [arg]: run it with the script's path in place of argv[0] }
      Inc(loops);
      readi(ip, LongWord(@line[1]), 2, 200, False, done);
      iput(ip);
      line[0] := Chr(done);
      i := Pos(#10, line);
      if i > 0 then line[0] := Chr(i - 1);
      { The interpreter's path, then one argument at most. }
      while (Length(line) > 0) and (line[1] in [' ', #9]) do Delete(line, 1, 1);
      i := 1;
      while (i <= Length(line)) and not (line[i] in [' ', #9]) do Inc(i);
      interp := Copy(line, 1, i - 1);
      iarg := Copy(line, i, 255);
      while (Length(iarg) > 0) and (iarg[1] in [' ', #9]) do Delete(iarg, 1, 1);
      while (Length(iarg) > 0) and (iarg[Length(iarg)] in [' ', #9, #13]) do Delete(iarg, Length(iarg), 1);
      if Length(interp) = 0 then Exit(ENOEXEC);
      { rebuild: interp [iarg] path argv[1..] env }
      skip := 0;
      { Leave out argv[0], and put the new ones in front. }
      while execbuf[skip] <> #0 do Inc(skip);
      Inc(skip);
      tlen := 0;
      for k := 1 to Length(interp) do begin tmp[tlen] := interp[k]; Inc(tlen); end;
      tmp[tlen] := #0; Inc(tlen);
      if Length(iarg) > 0 then
      begin
        for k := 1 to Length(iarg) do begin tmp[tlen] := iarg[k]; Inc(tlen); end;
        tmp[tlen] := #0; Inc(tlen);
        Inc(argc);
      end;
      for k := 1 to Length(path) do begin tmp[tlen] := path[k]; Inc(tlen); end;
      tmp[tlen] := #0; Inc(tlen);
      if tlen + nbytes - skip > ARGMAX then Exit(E2BIG);
      Move(execbuf[skip], tmp[tlen], nbytes - skip);
      nbytes := tlen + nbytes - skip;
      Inc(argc);
      Move(tmp, execbuf, nbytes);
      Continue;
    end;
    Break;
  end;
  { Not a program for Carthage. }
  if (done < SizeOf(hdr)) or (hdr.a_magic <> AOUT_MAGIC) then
  begin
    iput(ip);
    Exit(ENOEXEC);
  end;
  tsz := round512(hdr.a_text);
  dsz := round512(hdr.a_data + hdr.a_bss);
  if hdr.a_stack <> 0 then ssz := round512(hdr.a_stack) else ssz := SSIZE;
  { The stack is at least 4 KB and at most one segment. }
  if ssz < 4096 then ssz := 4096;
  if ssz > $20000 then ssz := $20000;
  if (tsz > $100000) or (dsz > MAXDSIZE) or (LongWord(nbytes) + LongWord(argc + envc + 4) * 4 > ssz div 2) then
  begin
    iput(ip);
    Exit(ENOMEM);
  end;
  { past here there is no going back: the old image goes }
  procfree(p);
  addr := procmalloc(tsz + dsz + ssz, p, nil);
  if addr = 0 then
  begin
    iput(ip);
    kputs('exec: no memory for ');
    kputs(path);
    kputs(#10);
    exit1(p, SIGKILL);
  end;
  p^.paddr := addr;
  p^.tsize := tsz;
  p^.dsize := dsz;
  p^.ssize := ssz;
  p^.flag := p^.flag or SLOAD;
  bzero(Pointer(addr), tsz + dsz + ssz);
  { The file has the header, the text and the data; the rest of the data is
    the BSS and stays zero. }
  readi(ip, addr, SizeOf(hdr), hdr.a_text, False, done);
  readi(ip, addr + tsz, SizeOf(hdr) + hdr.a_text, hdr.a_data, False, done);
  { set-user-id and set-group-id }
  if (ip^.din.di_mode and S_ISUID) <> 0 then p^.euid := LongInt(ip^.din.di_uid);
  if (ip^.din.di_mode and S_ISGID) <> 0 then p^.egid := LongInt(ip^.din.di_gid);
  iput(ip);
  { the stack: argc, argv[], NULL, envp[], NULL, then the strings }
  strbase := (USRSTACK - LongWord(nbytes)) and not LongWord(3);
  pa := addr + tsz + dsz + ssz - (USRSTACK - strbase);
  { The strings go to the very top of the stack, as the program will see it. }
  Move(execbuf, Pointer(pa)^, nbytes);
  sp := strbase - LongWord(argc + envc + 3) * 4;
  pa := addr + tsz + dsz + ssz - (USRSTACK - sp);
  PLongWord(Pointer(pa))^ := LongWord(argc);
  Inc(pa, 4);
  ua := strbase;
  n := 0;
  { Each pointer is the string's address in the user's space. }
  for i := 0 to argc + envc - 1 do
  begin
    if i = argc then
    begin
      PLongWord(Pointer(pa))^ := 0;
      Inc(pa, 4);
    end;
    PLongWord(Pointer(pa))^ := ua;
    Inc(pa, 4);
    while execbuf[n] <> #0 do
    begin
      Inc(n);
      Inc(ua);
    end;
    Inc(n);
    Inc(ua);
  end;
  if envc = 0 then
  begin
    PLongWord(Pointer(pa))^ := 0;
    Inc(pa, 4);
  end;
  PLongWord(Pointer(pa))^ := 0;
  { the name ps shows }
  i := Length(path);
  while (i > 0) and (path[i] <> '/') do Dec(i);
  p^.comm := Copy(path, i + 1, 15);
  { signals that were caught go back to the default; close-on-exec files }
  p^.sigcatch := 0;
  for i := 1 to NSIG - 1 do
    { A caught signal's handler is no longer there; ignored ones stay ignored. }
    if (p^.sigignore and sigbit(i)) = 0 then p^.sighand[i] := SIG_DFL;
  for i := 0 to NOFILE - 1 do
    if (p^.ofile[i] <> nil) and ((p^.ofileflags[i] and FD_CLOEXEC) <> 0) then
    begin
      closef(p^.ofile[i]);
      p^.ofile[i] := nil;
    end;
  p^.flag := p^.flag or SEXEC;
  { the frame: start at the entry point in user mode }
  tf := p^.tf;
  for i := 0 to 7 do tf^.d[i] := 0;
  for i := 0 to 6 do tf^.a[i] := 0;
  tf^.usp := sp;
  tf^.pc := hdr.a_entry;
  tf^.sr := 0;
  invalctx(p);
  { The frame is ready, so syscall must not put a result in it. }
  Result := EJUSTRETURN;
end;

{ execve(path, argv, envp): gathers all the strings before the old memory
  goes. }
function sc_execve(var a: TSysArgs; var rv: LongInt): LongInt;
var
  path: ShortString;
  argc, envc, nbytes, k: LongInt;
  ptr, sptr: LongWord;
  s: ShortString;
  list: LongWord;
  pass: LongInt;
begin
  Result := copyinstr(a[0], path);
  if Result <> 0 then Exit;
  if Length(path) = 0 then Exit(ENOENT);
  argc := 0;
  envc := 0;
  nbytes := 0;
  { First the arguments, then the environment. }
  for pass := 0 to 1 do
  begin
    if pass = 0 then list := a[1] else list := a[2];
    if list = 0 then Continue;
    ptr := list;
    while True do
    begin
      Result := fuword(ptr, sptr);
      if Result <> 0 then Exit;
      if sptr = 0 then Break;
      Result := copyinstr(sptr, s);
      if Result <> 0 then Exit;
      if nbytes + Length(s) + 1 > ARGMAX then Exit(E2BIG);
      for k := 1 to Length(s) do
      begin
        execbuf[nbytes] := s[k];
        Inc(nbytes);
      end;
      execbuf[nbytes] := #0;
      Inc(nbytes);
      if pass = 0 then Inc(argc) else Inc(envc);
      Inc(ptr, 4);
    end;
  end;
  Result := doexec(path, argc, envc, nbytes);
end;

{ exec from the kernel: init's first program }
function kexec(const path: ShortString; const arg0: ShortString): LongInt;
var n, k: LongInt;
const
  env: array[0..1] of string[24] = ('PATH=/bin:/usr/bin:/sbin', 'HOME=/');
begin
  { The one argument and the environment, in the form sc_execve makes. }
  n := 0;
  for k := 1 to Length(arg0) do begin execbuf[n] := arg0[k]; Inc(n); end;
  execbuf[n] := #0; Inc(n);
  for k := 1 to Length(env[0]) do begin execbuf[n] := env[0][k]; Inc(n); end;
  execbuf[n] := #0; Inc(n);
  for k := 1 to Length(env[1]) do begin execbuf[n] := env[1][k]; Inc(n); end;
  execbuf[n] := #0; Inc(n);
  Result := doexec(path, 1, 2, n);
end;

{ ---- exit and wait ---- }

{ The status is in the second byte, as wait expects. }
function sc_exit(var a: TSysArgs; var rv: LongInt): LongInt;
begin
  exit1(curproc, (a[0] and $FF) shl 8);
  Result := 0;
end;

{ wait4(pid, status, options): the pid may also mean any child or a process
  group. }
function sc_wait4(var a: TSysArgs; var rv: LongInt): LongInt;
var
  p, q: PProc;
  i, pid, status, nfound: LongInt;
  opts: LongInt;
begin
  p := curproc;
  pid := LongInt(a[0]);
  opts := a[2];
  while True do
  begin
    nfound := 0;
    for i := 0 to NPROC - 1 do
    begin
      q := @proc[i];
      { Only the caller's children, and those of them it asked for. }
      if (q^.stat = SNONE) or (q^.ppid <> p^.pid) or (q = p) then Continue;
      if (pid > 0) and (q^.pid <> pid) then Continue;
      if (pid = 0) and (q^.pgrp <> p^.pgrp) then Continue;
      if (pid < -1) and (q^.pgrp <> -pid) then Continue;
      Inc(nfound);
      { One that has ended: hand over its status and free the slot. }
      if q^.stat = SZOMB then
      begin
        rv := q^.pid;
        status := q^.xstat;
        Inc(p^.cutime, q^.utime + q^.cutime);
        Inc(p^.cstime, q^.stime + q^.cstime);
        q^.stat := SNONE;
        q^.pid := 0;
        if a[1] <> 0 then Exit(copyout(@status, a[1], 4));
        Exit(0);
      end;
      { One that was stopped, reported once. }
      if (q^.stat = SSTOP) and ((q^.flag and SWAITED) = 0) and ((opts and WUNTRACED) <> 0) then
      begin
        q^.flag := q^.flag or SWAITED;
        rv := q^.pid;
        status := (q^.xstat shl 8) or $7F;
        if a[1] <> 0 then Exit(copyout(@status, a[1], 4));
        Exit(0);
      end;
    end;
    { No such child. }
    if nfound = 0 then Exit(ECHILD);
    if (opts and WNOHANG) <> 0 then
    begin
      rv := 0;
      Exit(0);
    end;
    { psignal's caller wakes the parent by its own address. }
    Result := tsleep(p, True, 0);
    if Result <> 0 then Exit;
  end;
end;

{ ---- ids ---- }

{ The ids: each call only hands out or sets a field. }
function sc_getpid(var a: TSysArgs; var rv: LongInt): LongInt;
begin rv := curproc^.pid; Result := 0; end;

function sc_getppid(var a: TSysArgs; var rv: LongInt): LongInt;
begin rv := curproc^.ppid; Result := 0; end;

function sc_getuid(var a: TSysArgs; var rv: LongInt): LongInt;
begin rv := curproc^.uid; Result := 0; end;

function sc_geteuid(var a: TSysArgs; var rv: LongInt): LongInt;
begin rv := curproc^.euid; Result := 0; end;

function sc_getgid(var a: TSysArgs; var rv: LongInt): LongInt;
begin rv := curproc^.gid; Result := 0; end;

function sc_getegid(var a: TSysArgs; var rv: LongInt): LongInt;
begin rv := curproc^.egid; Result := 0; end;

{ Root may become anyone; others may only go back to their real id. }
function sc_setuid(var a: TSysArgs; var rv: LongInt): LongInt;
var p: PProc;
begin
  p := curproc;
  if (p^.euid <> 0) and (LongInt(a[0]) <> p^.uid) then Exit(EPERM);
  p^.uid := a[0];
  p^.euid := a[0];
  Result := 0;
end;

function sc_setgid(var a: TSysArgs; var rv: LongInt): LongInt;
var p: PProc;
begin
  p := curproc;
  if (p^.euid <> 0) and (LongInt(a[0]) <> p^.gid) then Exit(EPERM);
  p^.gid := a[0];
  p^.egid := a[0];
  Result := 0;
end;

function sc_getlogin(var a: TSysArgs; var rv: LongInt): LongInt;
var s: string[16];
begin
  { With the zero that ends it. }
  s := curproc^.logname + #0;
  if a[1] < LongWord(Length(s)) then Exit(ERANGE);
  Result := copyout(@s[1], a[0], Length(s));
end;

function sc_setlogin(var a: TSysArgs; var rv: LongInt): LongInt;
var s: ShortString; i: LongInt;
begin
  if curproc^.euid <> 0 then Exit(EPERM);
  Result := copyinstr(a[0], s);
  if Result <> 0 then Exit;
  { The whole session gets the name. }
  for i := 0 to NPROC - 1 do
    if (proc[i].stat <> SNONE) and (proc[i].session = curproc^.session) then
      proc[i].logname := Copy(s, 1, 15);
end;

{ ---- signals ---- }

{ kill(pid, signal): a process, a group, or everyone. }
function sc_kill(var a: TSysArgs; var rv: LongInt): LongInt;
var pid, sig, i, n: LongInt; p, q: PProc;
begin
  p := curproc;
  pid := LongInt(a[0]);
  sig := LongInt(a[1]);
  if (sig < 0) or (sig >= NSIG) then Exit(EINVAL);
  n := 0;
  for i := 0 to NPROC - 1 do
  begin
    q := @proc[i];
    if (q^.stat = SNONE) or (q^.stat = SZOMB) or ((q^.flag and SSYS) <> 0) then Continue;
    if pid > 0 then
    begin
      if q^.pid <> pid then Continue;
    end
    else if pid = 0 then
    begin
      if q^.pgrp <> p^.pgrp then Continue;
    end
    else if pid = -1 then
    begin
      if (q^.pid <= 1) or (q = p) then Continue;
    end
    else if q^.pgrp <> -pid then Continue;
    { Who may signal whom: root, the same user, or SIGCONT within a session. }
    if (p^.euid <> 0) and (p^.euid <> q^.uid) and (p^.uid <> q^.uid) and
       not ((sig = SIGCONT) and (q^.session = p^.session)) then
    begin
      if pid > 0 then Exit(EPERM);
      Continue;
    end;
    Inc(n);
    { Signal 0 only checks. }
    if sig <> 0 then psignal(q, sig);
  end;
  if n = 0 then Exit(ESRCH);
  Result := 0;
end;

{ sigaction(sig, new, old, trampoline): the last one is Carthage's own. }
function sc_sigaction(var a: TSysArgs; var rv: LongInt): LongInt;
var sig: LongInt; p: PProc; sa, osa: TSigaction; m: LongWord;
begin
  p := curproc;
  sig := LongInt(a[0]);
  if (sig <= 0) or (sig >= NSIG) then Exit(EINVAL);
  m := sigbit(sig);
  { The old settings first. }
  if a[2] <> 0 then
  begin
    osa.sa_handler := p^.sighand[sig];
    osa.sa_mask := p^.sigsamask[sig];
    osa.sa_flags := p^.sigflags[sig];
    Result := copyout(@osa, a[2], SizeOf(osa));
    if Result <> 0 then Exit;
  end;
  if a[3] <> 0 then p^.sigtramp := a[3];
  if a[1] = 0 then Exit(0);
  if (sig = SIGKILL) or (sig = SIGSTOP) then Exit(EINVAL);
  Result := copyin(a[1], @sa, SizeOf(sa));
  if Result <> 0 then Exit;
  p^.sighand[sig] := sa.sa_handler;
  p^.sigsamask[sig] := sa.sa_mask;
  p^.sigflags[sig] := sa.sa_flags;
  { Ignored, default or caught: the two masks say which. }
  if sa.sa_handler = SIG_IGN then
  begin
    p^.sigignore := p^.sigignore or m;
    p^.sigcatch := p^.sigcatch and not m;
    p^.siglist := p^.siglist and not m;
  end
  else if sa.sa_handler = SIG_DFL then
  begin
    p^.sigignore := p^.sigignore and not m;
    p^.sigcatch := p^.sigcatch and not m;
    if sig = SIGCHLD then p^.siglist := p^.siglist and not m;
  end
  else
  begin
    p^.sigignore := p^.sigignore and not m;
    p^.sigcatch := p^.sigcatch or m;
  end;
end;

{ Changes the blocked signals and returns the old mask. }
function sc_sigprocmask(var a: TSysArgs; var rv: LongInt): LongInt;
var p: PProc; m: LongWord;
begin
  p := curproc;
  rv := LongInt(p^.sigmask);
  m := a[1] and not (sigbit(SIGKILL) or sigbit(SIGSTOP));
  case a[0] of
    SIG_BLOCK: p^.sigmask := p^.sigmask or m;
    SIG_UNBLOCK: p^.sigmask := p^.sigmask and not m;
    SIG_SETMASK: p^.sigmask := m;
  else
    Exit(EINVAL);
  end;
  Result := 0;
end;

{ Waits with another mask. The old one comes back when the handler returns
  (see sendsig). }
function sc_sigsuspend(var a: TSysArgs; var rv: LongInt): LongInt;
var p: PProc;
begin
  p := curproc;
  p^.oldmask := p^.sigmask;
  p^.havemask := True;
  p^.sigmask := a[0] and not (sigbit(SIGKILL) or sigbit(SIGSTOP));
  while tsleep(@p^.havemask, True, 0) = 0 do ;
  Result := EINTR;
end;

{ The end of a handler: the registers it interrupted. Only the condition codes
  of SR are taken, so that nobody gets supervisor mode this way. }
function sc_sigreturn(var a: TSysArgs; var rv: LongInt): LongInt;
var sc: TSigcontext; tf: PTrapFrame; i: LongInt; p: PProc;
begin
  p := curproc;
  Result := copyin(a[0], @sc, SizeOf(sc));
  if Result <> 0 then Exit;
  tf := p^.tf;
  for i := 0 to 7 do tf^.d[i] := sc.sc_d[i];
  for i := 0 to 6 do tf^.a[i] := sc.sc_a[i];
  tf^.usp := sc.sc_usp;
  tf^.pc := sc.sc_pc;
  tf^.sr := Word(sc.sc_sr) and $00FF;
  p^.sigmask := sc.sc_mask and not (sigbit(SIGKILL) or sigbit(SIGSTOP));
  Result := EJUSTRETURN;
end;

{ ---- process groups and sessions ---- }

function sc_getpgrp(var a: TSysArgs; var rv: LongInt): LongInt;
begin rv := curproc^.pgrp; Result := 0; end;

{ A shell puts itself or its children in a group. }
function sc_setpgid(var a: TSysArgs; var rv: LongInt): LongInt;
var p, q: PProc; pid, pgid: LongInt;
begin
  p := curproc;
  pid := LongInt(a[0]);
  pgid := LongInt(a[1]);
  if pid = 0 then pid := p^.pid;
  q := pfind(pid);
  if (q = nil) or ((q <> p) and (q^.ppid <> p^.pid)) then Exit(ESRCH);
  if q^.session <> p^.session then Exit(EPERM);
  if q^.session = q^.pid then Exit(EPERM);
  if pgid = 0 then pgid := pid;
  if pgid < 0 then Exit(EINVAL);
  q^.pgrp := pgid;
  Result := 0;
end;

{ A new session, without a terminal. }
function sc_setsid(var a: TSysArgs; var rv: LongInt): LongInt;
var p: PProc; i: LongInt;
begin
  p := curproc;
  for i := 0 to NPROC - 1 do
    if (proc[i].stat <> SNONE) and (proc[i].pgrp = p^.pid) and (@proc[i] <> p) then Exit(EPERM);
  p^.session := p^.pid;
  p^.pgrp := p^.pid;
  p^.ttyp := nil;
  rv := p^.pid;
  Result := 0;
end;

{ ---- time ---- }

{ The clock counts in 60ths of a second, which is as fine as this gets. }
function sc_gettimeofday(var a: TSysArgs; var rv: LongInt): LongInt;
var tv: TTimeval;
begin
  tv.tv_sec := curtime;
  tv.tv_usec := LongInt(ticks mod HZ) * (1000000 div HZ);
  Result := 0;
  if a[0] <> 0 then Result := copyout(@tv, a[0], SizeOf(tv));
end;

function sc_settimeofday(var a: TSysArgs; var rv: LongInt): LongInt;
var tv: TTimeval;
begin
  if curproc^.euid <> 0 then Exit(EPERM);
  Result := copyin(a[0], @tv, SizeOf(tv));
  if Result <> 0 then Exit;
  { The clock is kept as the time of the boot, so that is what changes. }
  boottime := tv.tv_sec - LongInt(ticks div HZ);
end;

{ The seconds left of the last alarm, rounded up; 0 turns it off. }
function sc_alarm(var a: TSysArgs; var rv: LongInt): LongInt;
begin
  rv := (curproc^.alarm + HZ - 1) div HZ;
  curproc^.alarm := LongInt(a[0]) * HZ;
  Result := 0;
end;

{ Nothing ever wakes this address but the timeout. }
function sc_sleep(var a: TSysArgs; var rv: LongInt): LongInt;
var t: LongInt;
begin
  t := LongInt(a[0]);
  if t <= 0 then Exit(0);
  Result := tsleep(@curproc^.timedout, True, t);
  if Result = EAGAIN then Result := 0;
end;

function sc_getrusage(var a: TSysArgs; var rv: LongInt): LongInt;
var r: array[0..3] of LongInt;
begin
  { Carthage's own shape: user and system ticks, self (0) or children (-1) }
  if LongInt(a[0]) = -1 then
  begin
    r[0] := curproc^.cutime; r[1] := curproc^.cstime;
  end
  else
  begin
    r[0] := curproc^.utime; r[1] := curproc^.stime;
  end;
  r[2] := HZ; r[3] := 0;
  Result := copyout(@r, a[1], SizeOf(r));
end;

{ ---- reboot ---- }

{ Writes everything back and turns off, halts, or starts again. }
procedure shutdown(how: LongInt);
var i: LongInt;
begin
  { RB_NOSYNC: fsck has fixed the disk under the kernel, whose copies
    in memory are now wrong and must not be written back }
  if (how and RB_NOSYNC) = 0 then fssync(True);
  for i := 0 to 100000 do ;
  if (how and RB_POWEROFF) <> 0 then
  begin
    kputs(#10'Carthage: syncing disks... done. Powering off.'#10);
    { The COPS's command to turn the power off. }
    copscmd($20);
    halt;
  end;
  if (how and RB_HALT) <> 0 then
  begin
    kputs(#10'Carthage: syncing disks... done. Halted; it is safe to turn the Lisa off.'#10);
    halt;
  end;
  kputs(#10'Carthage: syncing disks... done. Rebooting.'#10);
  splhigh;
  { The boot ROM's monitor entry ($84 of its jump table). }
  asm
    movea.l #$FE0084, a0
    jmp (a0)
  end;
end;

function sc_reboot(var a: TSysArgs; var rv: LongInt): LongInt;
begin
  if curproc^.euid <> 0 then Exit(EPERM);
  shutdown(a[0]);
  Result := 0;
end;

{ ---- memory ---- }

{ brk: makes the data area larger. It never gets smaller. }
function sc_break(var a: TSysArgs; var rv: LongInt): LongInt;
var
  p: PProc;
  nd, osz, nsz, addr: LongWord;
begin
  p := curproc;
  if a[0] < DATABASE then Exit(EINVAL);
  nd := round512(a[0] - DATABASE);
  if nd <= p^.dsize then
  begin
    rv := 0;
    Exit(0);
  end;
  if nd > MAXDSIZE then Exit(ENOMEM);
  osz := imagesize(p);
  nsz := p^.tsize + nd + p^.ssize;
  { grow in place when the memory after the image is free: the stack
    moves up, the data grows into where it was }
  if rmallocat(coremap, p^.paddr + osz, nsz - osz) then
  begin
    bcopy(Pointer(p^.paddr + p^.tsize + p^.dsize), Pointer(p^.paddr + p^.tsize + nd), p^.ssize);
    bzero(Pointer(p^.paddr + p^.tsize + p^.dsize), nd - p^.dsize);
    p^.dsize := nd;
    invalctx(p);
    rv := 0;
    Exit(0);
  end;
  { Otherwise move the whole image to where there is room, with its stack at
    the new end. }
  addr := procmalloc(nsz, p, nil);
  if addr = 0 then Exit(ENOMEM);
  bcopy(Pointer(p^.paddr), Pointer(addr), p^.tsize + p^.dsize);
  bzero(Pointer(addr + p^.tsize + p^.dsize), nd - p^.dsize);
  bcopy(Pointer(p^.paddr + p^.tsize + p^.dsize), Pointer(addr + p^.tsize + nd), p^.ssize);
  rmfree(coremap, osz, p^.paddr);
  p^.paddr := addr;
  p^.dsize := nd;
  invalctx(p);
  rv := 0;
  Result := 0;
end;

{ ---- kinfo ---- }

{ kinfo(what, buffer, length): what ps, df and the like show. }
function sc_kinfo(var a: TSysArgs; var rv: LongInt): LongInt;
var
  kp: TKinfoProc;
  km: TKinfoMem;
  i, n, max: LongInt;
  q: PProc;
  s: ShortString;
begin
  Result := 0;
  case a[0] of
    { One record a process, as many as fit. }
    KINFO_PROC:
      begin
        max := a[2] div SizeOf(TKinfoProc);
        n := 0;
        for i := 0 to NPROC - 1 do
        begin
          q := @proc[i];
          if q^.stat = SNONE then Continue;
          if n >= max then Break;
          bzero(@kp, SizeOf(kp));
          kp.kp_pid := q^.pid;
          kp.kp_ppid := q^.ppid;
          kp.kp_pgrp := q^.pgrp;
          kp.kp_uid := q^.uid;
          case q^.stat of
            SSLEEP: kp.kp_stat := 1;
            SRUN, SIDL: kp.kp_stat := 2;
            SZOMB: kp.kp_stat := 3;
            SSTOP: kp.kp_stat := 4;
          end;
          if (q^.flag and SLOAD) <> 0 then kp.kp_flag := 1 else kp.kp_flag := 0;
          if q^.ttyp <> nil then kp.kp_tty := q^.ttyp^.dev else kp.kp_tty := -1;
          kp.kp_size := imagesize(q);
          kp.kp_time := q^.utime + q^.stime;
          kp.kp_wchan := LongWord(q^.wchan);
          kp.kp_comm := q^.comm;
          Result := copyout(@kp, a[1] + LongWord(n * SizeOf(kp)), SizeOf(kp));
          if Result <> 0 then Exit;
          Inc(n);
        end;
        rv := n;
      end;
    KINFO_MEM:
      begin
        bzero(@km, SizeOf(km));
        km.km_physmem := physmem;
        km.km_freemem := rmtotal(coremap);
        km.km_kernel := kernsize;
        km.km_swaptotal := swaptotal * 512;
        km.km_swapfree := LongInt(rmtotal(swapmap)) * 512;
        km.km_swapouts := nswapout;
        km.km_swapins := nswapin;
        n := 0;
        for i := 0 to NPROC - 1 do
          if proc[i].stat <> SNONE then Inc(n);
        km.km_nproc := n;
        km.km_maxproc := NPROC;
        km.km_bufs := NBUF;
        km.km_bufsize := BSIZE;
        km.km_ticks := ticks;
        km.km_machine := machinename;
        Result := copyout(@km, a[1], SizeOf(km));
      end;
    KINFO_HOST:
      begin
        s := hostname + #0;
        if a[2] < LongWord(Length(s)) then Exit(ERANGE);
        Result := copyout(@s[1], a[1], Length(s));
      end;
    { 4: set the host's name. }
    4:
      begin
        if curproc^.euid <> 0 then Exit(EPERM);
        Result := copyinstr(a[1], s);
        if Result = 0 then hostname := Copy(s, 1, 31);
      end;
  else
    Result := EINVAL;
  end;
end;

{ Calls that do not exist, and one that does nothing. }
function sc_nosys(var a: TSysArgs; var rv: LongInt): LongInt;
begin
  Result := ENOSYS;
end;

function sc_nop(var a: TSysArgs; var rv: LongInt): LongInt;
begin
  rv := 0;
  Result := 0;
end;

end.
