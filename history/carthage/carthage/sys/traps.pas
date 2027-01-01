{ trap.pas - exceptions, interrupts and system calls, as locore.s hands
  them over with the vector number and the trap frame; the clock
  (roadmap step 927); and what happens on every way back to user mode:
  a turn for another process when this one's time is up, signals, and
  the process's MMU context.

  Interrupts [C, hardware notes; lisarun lisaio.pas]: level 1 the
  vertical retrace (60 Hz, cleared and re-armed by touching $FCE018 then
  $FCE01A), the parallel VIA and the floppy controller; level 2 the
  keyboard VIA (the COPS); level 6 the Z8530; levels 3-5 the expansion
  slots; level 7 the NMI key and parity errors.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
unit traps;

{$mode objfpc}{$H-}{$R-}{$Q-}

interface

uses machdep, kern, sysent;

procedure trap(vec: LongInt; fp: PTrapFrame);
procedure childret(fp: PTrapFrame);

var
  wantsync: Boolean;
  ninterrupts: LongInt;

implementation

uses cons, tty, sysfile, sysproc, ffs;

type
  TSysFunc = function(var a: TSysArgs; var rv: LongInt): LongInt;

{ The table that turns a system call's number into its routine. }
var
  sysent_: array[0..NSYSENT - 1] of TSysFunc;
  sysinit: Boolean;
  powersent: Boolean;

{ Fills the table. Numbers without a call of their own give ENOSYS. }
procedure initsysent;
var i: LongInt;
begin
  for i := 0 to NSYSENT - 1 do sysent_[i] := @sc_nosys;
  sysent_[SYS_exit] := @sc_exit;
  sysent_[SYS_fork] := @sc_fork;
  sysent_[SYS_read] := @sc_read;
  sysent_[SYS_write] := @sc_write;
  sysent_[SYS_open] := @sc_open;
  sysent_[SYS_close] := @sc_close;
  sysent_[SYS_wait4] := @sc_wait4;
  sysent_[SYS_link] := @sc_link;
  sysent_[SYS_unlink] := @sc_unlink;
  sysent_[SYS_chdir] := @sc_chdir;
  sysent_[SYS_fchdir] := @sc_fchdir;
  sysent_[SYS_mknod] := @sc_mknod;
  sysent_[SYS_chmod] := @sc_chmod;
  sysent_[SYS_chown] := @sc_chown;
  sysent_[SYS_break] := @sc_break;
  sysent_[SYS_getfsstat] := @sc_getfsstat;
  sysent_[SYS_getpid] := @sc_getpid;
  sysent_[SYS_setuid] := @sc_setuid;
  sysent_[SYS_getuid] := @sc_getuid;
  sysent_[SYS_geteuid] := @sc_geteuid;
  sysent_[SYS_access] := @sc_access;
  sysent_[SYS_sync] := @sc_sync;
  sysent_[SYS_kill] := @sc_kill;
  sysent_[SYS_getppid] := @sc_getppid;
  sysent_[SYS_dup] := @sc_dup;
  sysent_[SYS_pipe] := @sc_pipe;
  sysent_[SYS_getegid] := @sc_getegid;
  sysent_[SYS_sigaction] := @sc_sigaction;
  sysent_[SYS_getgid] := @sc_getgid;
  sysent_[SYS_sigprocmask] := @sc_sigprocmask;
  sysent_[SYS_getlogin] := @sc_getlogin;
  sysent_[SYS_setlogin] := @sc_setlogin;
  sysent_[SYS_ioctl] := @sc_ioctl;
  sysent_[SYS_reboot] := @sc_reboot;
  sysent_[SYS_symlink] := @sc_symlink;
  sysent_[SYS_readlink] := @sc_readlink;
  sysent_[SYS_execve] := @sc_execve;
  sysent_[SYS_umask] := @sc_umask;
  sysent_[SYS_chroot] := @sc_chroot;
  sysent_[SYS_getpgrp] := @sc_getpgrp;
  sysent_[SYS_setpgid] := @sc_setpgid;
  sysent_[SYS_setitimer] := @sc_nosys;
  sysent_[SYS_dup2] := @sc_dup2;
  sysent_[SYS_fcntl] := @sc_fcntl;
  sysent_[SYS_fsync] := @sc_fsync;
  sysent_[SYS_setpriority] := @sc_nop;
  sysent_[SYS_sigreturn] := @sc_sigreturn;
  sysent_[SYS_sigsuspend] := @sc_sigsuspend;
  sysent_[SYS_gettimeofday] := @sc_gettimeofday;
  sysent_[SYS_getrusage] := @sc_getrusage;
  sysent_[SYS_settimeofday] := @sc_settimeofday;
  sysent_[SYS_rename] := @sc_rename;
  sysent_[SYS_mkdir] := @sc_mkdir;
  sysent_[SYS_rmdir] := @sc_rmdir;
  sysent_[SYS_setsid] := @sc_setsid;
  sysent_[SYS_setgid] := @sc_setgid;
  sysent_[SYS_stat] := @sc_stat;
  sysent_[SYS_fstat] := @sc_fstat;
  sysent_[SYS_lstat] := @sc_lstat;
  sysent_[SYS_getdirentries] := @sc_getdirentries;
  sysent_[SYS_lseek] := @sc_lseek;
  sysent_[SYS_kinfo] := @sc_kinfo;
  sysent_[SYS_alarm] := @sc_alarm;
  sysent_[SYS_sleep] := @sc_sleep;
  sysinit := True;
end;

{ TRAP #0: the arguments are on the user's stack, past the return address and
  the number. }
procedure syscall(fp: PTrapFrame);
var
  code: LongWord;
  args: TSysArgs;
  rv, err: LongInt;
begin
  if not sysinit then initsysent;
  code := fp^.d[0];
  rv := 0;
  { Six arguments are taken whatever the call needs. Near the top of the stack
    there may be fewer, so two are tried on their own. }
  bzero(@args, SizeOf(args));
  if copyin(fp^.usp + 8, @args, SizeOf(args)) <> 0 then
    copyin(fp^.usp + 8, @args, 8);
  if code >= NSYSENT then err := ENOSYS
  else err := sysent_[code](args, rv);
  { sigreturn and exec have already filled in the frame. }
  if err = EJUSTRETURN then Exit;
  if err <> 0 then
  begin
    { The carry tells the caller whether d0 is an error. }
    fp^.d[0] := LongWord(err);
    fp^.sr := fp^.sr or 1;
  end
  else
  begin
    fp^.d[0] := LongWord(rv);
    fp^.sr := fp^.sr and not 1;
  end;
end;

{ 60 times a second: the time, the running process's share, timeouts and
  alarms. }
procedure clockintr(fp: PTrapFrame);
var i: LongInt; p, init: PProc;
begin
  Inc(ticks);
  p := curproc;
  { Whose time was this tick, by the mode that was interrupted? }
  if (fp^.sr and PSL_S) = 0 then Inc(p^.utime) else Inc(p^.stime);
  Dec(slice);
  if slice <= 0 then runrun := True;
  { Every process: a timed sleep that is over, an alarm that is due. }
  p := @proc[0];
  for i := 0 to NPROC - 1 do
  begin
    if i > 0 then Inc(p);
    if p^.stat = SNONE then Continue;
    if (p^.stat = SSLEEP) and (p^.timo > 0) then
    begin
      Dec(p^.timo);
      if p^.timo = 0 then
      begin
        p^.timedout := True;
        setrun(p);
      end;
    end;
    if p^.alarm > 0 then
    begin
      Dec(p^.alarm);
      if p^.alarm = 0 then psignal(p, SIGALRM);
    end;
  end;
  { Once a second. }
  if (ticks mod HZ) = 0 then
  begin
    p := @proc[0];
    for i := 0 to NPROC - 1 do
    begin
      if (p^.stat = SSLEEP) or (p^.stat = SSTOP) then Inc(p^.slptime);
      Inc(p);
    end;
    wakeup(@lbolt);
    if (ticks mod (30 * HZ)) = 0 then wantsync := True;
  end;
  if powerpressed and not powersent then
  begin
    { the soft power button: init shuts the system down (SIGUSR1) }
    powersent := True;
    init := pfind(1);
    if init <> nil then psignal(init, SIGUSR1);
  end;
end;

{ Level 1. Only the retrace is expected; bit 2 of the status register is low
  while it is pending. }
procedure level1(fp: PTrapFrame);
begin
  if (peekb(STATUSREG) and 4) = 0 then
  begin
    peekb(VR_DISABLE);
    peekb(VR_ENABLE);
    clockintr(fp);
  end;
end;

{ Every way back to user mode goes through here. }
procedure userret(fp: PTrapFrame);
var p: PProc; sig: LongInt; s: Word;
begin
  p := curproc;
  while True do
  begin
    { Another process has a turn if this one's is over. }
    if runrun then
    begin
      s := splhigh;
      runrun := False;
      p^.stat := SRUN;
      swtch;
      splx(s);
    end;
    { Then signals, one at a time, until none is left. }
    sig := issig(p);
    if sig = 0 then Break;
    postsig(sig);
  end;
  { Last, this process's own memory map. }
  usermmu(p);
end;

{ An exception that is not an interrupt. In the kernel it is a bug, and the
  end; in a process it is a signal. }
procedure fault(vec: LongInt; fp: PTrapFrame; user: Boolean);
var sig: LongInt;
begin
  if not user then
  begin
    kputs(#10'kernel trap '); kputdec(vec);
    kputs(' pc $'); kputhex(fp^.pc, 6);
    kputs(' sr $'); kputhex(fp^.sr, 4);
    kputs(' fault address $'); kputhex(faultaddr, 6);
    kputs(' proc '); kputdec(curproc^.pid);
    panic('trap');
  end;
  { Which signal each vector stands for. }
  case vec of
    2: sig := SIGSEGV;
    3: sig := SIGBUS;
    4, 8, 10, 11: sig := SIGILL;
    5, 7: sig := SIGFPE;
    6: sig := SIGFPE;
    9: sig := SIGTRAP;
  else
    sig := SIGTRAP;
  end;
  { Say so on the console if the process does not catch it. }
  if ((curproc^.sigcatch and sigbit(sig)) = 0) and (vec <= 3) then
  begin
    kputs('pid '); kputdec(curproc^.pid); kputs(' ('); kputs(curproc^.comm);
    kputs('): ');
    if vec = 2 then kputs('segmentation fault') else kputs('bus error');
    kputs(' at $'); kputhex(faultaddr, 6); kputs(', pc $'); kputhex(fp^.pc, 6); kputs(#10);
  end;
  psignal(curproc, sig);
end;

{ Called by every stub in locore.s. The numbers are the 68000's vectors. }
procedure trap(vec: LongInt; fp: PTrapFrame); [public, alias: 'trap'];
var user: Boolean;
begin
  user := (fp^.sr and PSL_S) = 0;
  { The signal and system call code finds the user's registers through this. }
  if user then curproc^.tf := fp;
  case vec of
    24: ;                                   { spurious }
    25: level1(fp);
    26: kbdintr;
    27, 28, 29: ;                           { expansion slots }
    30: sccintr;
    31: kputs('NMI'#10);
    32: syscall(fp);
  else
    fault(vec, fp, user);
  end;
  if user then userret(fp);
end;

{ Where a forked process first runs. Process 1 has no program yet and gets
  /sbin/init, or a shell if that is missing. }
procedure childret(fp: PTrapFrame); [public, alias: 'childret'];
var p: PProc;
begin
  p := curproc;
  p^.tf := fp;
  if (p^.pid = 1) and ((p^.flag and SEXEC) = 0) then
  begin
    if kexec('/sbin/init', 'init') <> EJUSTRETURN then
      if kexec('/bin/sh', 'sh') <> EJUSTRETURN then
        panic('no /sbin/init');
  end;
  userret(fp);
end;

end.
