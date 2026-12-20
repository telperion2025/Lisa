{ kern.pas - the Carthage kernel's core: the process table, sleep and
  wakeup, the scheduler, signals, user memory (copyin/copyout), the core
  and swap maps, the MMU contexts and swapping (roadmap steps 927-929).

  Processes are swapped, not paged: a 68000 cannot restart an
  instruction after a bus error. Each process is one piece of physical
  memory, [text][data, bss and heap][stack], mapped through MMU segments:
  text read-only from logical 0, data read-write from DATABASE ($100000),
  and the stack as a stack segment ending at USRSTACK ($FC0000). The
  kernel runs in supervisor mode through context 0, which maps RAM from
  address 0 in one piece (as the boot ROM leaves it), and reaches user
  memory there. Those are the addresses the maps and the process table
  hold; the RAM itself starts at rambase ($80000 on a Lisa with less than
  2 MB), which buildsegs adds for the MMU. User processes run in contexts 1-3; a process
  keeps its context until another needs it, so switching among the last
  three is only a write of the two context bits.

  When memory is full, whole processes go to the swap area at the end of
  the disk: stopped ones first, then sleepers, then runnable ones. The
  scheduler brings a runnable process back in before it runs it.

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
unit kern;

{$mode objfpc}{$H-}{$R-}{$Q-}

interface

uses machdep, sysent;

{$I fs.inc}

const
  NPROC = 20;
  NOFILE = 20;
  NFILE = 64;
  NINODE = 48;
  NBUF = 28;
  NPIPE = 8;
  PIPESIZE = 1024;
  KSTACK = 4096;
  HZ = 60;
  QUANTUM = 6;                 { ticks a process runs before others get a turn }
  SSIZE = 16384;               { a new process's stack }
  MAXDSIZE = $100000;
  ARGMAX = 4096;

  { process states }
  SNONE = 0; SSLEEP = 1; SRUN = 2; SZOMB = 3; SSTOP = 4; SIDL = 5;
  { process flags }
  SLOAD = 1;       { image in memory }
  SSYS = 2;        { a kernel process: never swapped, never in user mode }
  SWAITED = 4;     { its stop has been reported by wait }
  SEXEC = 8;       { has called exec since fork }
  SPPWAIT = 16;

  { file types and flags }
  DTYPE_INODE = 1; DTYPE_PIPE = 2;
  FREAD = 1; FWRITE = 2;

type
  PProc = ^TProc;
  PFile = ^TFile;
  PInode = ^TInode;
  PTty = ^TTty;
  PPipe = ^TPipe;

  TProc = record
    stat: Byte;
    flag: LongInt;
    pid, ppid, pgrp, session: LongInt;
    uid, euid, gid, egid: LongInt;
    wchan: Pointer;
    slpintr: Boolean;
    timo: LongInt;            { ticks left of a timed sleep, 0 none }
    timedout: Boolean;
    slptime: LongInt;         { seconds asleep or stopped }
    siglist, sigmask, sigignore, sigcatch: LongWord;
    sighand: array[1..NSIG] of LongWord;
    sigsamask: array[1..NSIG] of LongWord;
    sigflags: array[1..NSIG] of LongInt;
    sigtramp: LongWord;
    oldmask: LongWord;
    havemask: Boolean;        { sigsuspend: restore oldmask after the handler }
    xstat: LongInt;
    alarm: LongInt;           { ticks to SIGALRM, 0 none }
    { memory: bytes, multiples of 512 }
    paddr: LongWord;
    tsize, dsize, ssize: LongWord;
    swaddr: LongInt;          { swap sector when swapped out }
    mmuctx: LongInt;
    { files }
    ofile: array[0..NOFILE - 1] of PFile;
    ofileflags: array[0..NOFILE - 1] of Byte;
    cdir, rdir: PInode;
    cmask: LongInt;
    ttyp: PTty;
    logname: string[15];
    comm: string[15];
    utime, stime, cutime, cstime: LongInt;
    tf: PTrapFrame;
    ctx: TCtx;
    kstk: array[0..KSTACK - 1] of Byte;
  end;

  TFile = record
    ftype: Byte;
    flag: LongInt;            { FREAD, FWRITE, O_APPEND, O_NONBLOCK }
    count: LongInt;
    offset: LongInt;
    ip: PInode;
    pipe: PPipe;
  end;

  TInode = record
    count: LongInt;
    ino: LongInt;
    flag: LongInt;            { IUPD, IACC, ICHG, IMOD }
    lastr: LongInt;
    din: TDinode;
  end;

  TPipe = record
    used: Boolean;
    readers, writers: LongInt;
    rpos, wpos, count: LongInt;
    buf: array[0..PIPESIZE - 1] of Byte;
  end;

  TTtyOutput = procedure(tp: PTty; c: Char);

  TTty = record
    dev: LongInt;
    isopen: Boolean;
    t: TTermios;
    ws: TWinsize;
    pgrp, session: LongInt;
    output: TTtyOutput;
    { finished input, ready for read: a char in the low byte, $100 an EOF }
    inq: array[0..511] of Word;
    inhead, intail, incount: LongInt;
    { the line being edited (canonical mode) }
    line: array[0..255] of Char;
    linelen: LongInt;
    column: LongInt;
    stopped: Boolean;         { ^S }
    unit_: LongInt;           { serial channel }
    { serial output, sent a character per transmit interrupt }
    outq: array[0..255] of Char;
    outhead, outcount: LongInt;
    busy: Boolean;            { the transmitter is sending }
  end;

  TRmapEnt = record size, addr: LongWord; end;
  TRmap = record
    n: LongInt;
    e: array[0..63] of TRmapEnt;
  end;

var
  proc: array[0..NPROC - 1] of TProc;
  curproc: PProc;
  runrun: Boolean;
  slice: LongInt;
  lastrun: LongInt;
  inswtch: Boolean;     { swtch is swapping in: curproc may go out }
  nextpid: LongInt;
  ticks: LongWord;            { since boot }
  boottime: LongInt;          { seconds since 1970 at boot }
  lbolt: LongInt;             { wakeup channel, once a second }
  coremap, swapmap: TRmap;
  physmem, kernsize: LongWord;
  rambase: LongWord;          { the first physical byte of RAM }
  swaptotal: LongInt;
  nswapout, nswapin: LongInt;
  ctxowner: array[1..3] of PProc;
  ctxnext: LongInt;
  hostname: string[31];
  machinename: string[23];
  dlabel: TDiskLabel;
  wantkill: Boolean;

function sigbit(sig: LongInt): LongWord; inline;
function curtime: LongInt;

{ scheduling }
procedure swtch;
procedure setrun(p: PProc);
function tsleep(chan: Pointer; intr: Boolean; timo: LongInt): LongInt;
procedure wakeup(chan: Pointer);
function pfind(pid: LongInt): PProc;
function allocproc: PProc;

{ signals }
procedure psignal(p: PProc; sig: LongInt);
procedure gsignal(pgrp, sig: LongInt);
function issig(p: PProc): LongInt;
procedure postsig(sig: LongInt);
procedure exit1(p: PProc; status: LongInt);
function sigpending(p: PProc): Boolean;

{ user memory }
function uaddr(p: PProc; a, len: LongWord; write: Boolean): Pointer;
function copyin(ua: LongWord; k: Pointer; len: LongWord): LongInt;
function copyout(k: Pointer; ua: LongWord; len: LongWord): LongInt;
function copyinstr(ua: LongWord; var s: ShortString): LongInt;
function fuword(ua: LongWord; var v: LongWord): LongInt;
function suword(ua: LongWord; v: LongWord): LongInt;

{ memory }
procedure rminit(var m: TRmap);
function rmalloc(var m: TRmap; size: LongWord): LongWord;
procedure rmfree(var m: TRmap; size, addr: LongWord);
function rmtotal(var m: TRmap): LongWord;
function rmallocat(var m: TRmap; addr, size: LongWord): Boolean;
function imagesize(p: PProc): LongWord;
function procmalloc(size: LongWord; keep1, keep2: PProc): LongWord;
procedure procfree(p: PProc);
procedure invalctx(p: PProc);
procedure usermmu(p: PProc);
function swapout(p: PProc): Boolean;
function swapin(p: PProc): Boolean;
function physaddr(p: PProc; a: LongWord): LongWord;

implementation

uses cons, hd, file_, ffs, tty;

function sigbit(sig: LongInt): LongWord; inline;
begin
  Result := LongWord(1) shl (sig - 1);
end;

function curtime: LongInt;
begin
  Result := boottime + LongInt(ticks div HZ);
end;

{ ---- scheduling ---- }

procedure setrun(p: PProc);
begin
  p^.stat := SRUN;
  p^.wchan := nil;
  p^.slptime := 0;
end;

procedure swtch;
var
  i, j: LongInt;
  np: PProc;
  s: Word;
  failed: LongWord;     { by slot: runnable but no room to swap in }
begin
  if savectx(@curproc^.ctx) <> 0 then Exit;
  s := splhigh;
  failed := 0;
  while True do
  begin
    np := nil;
    for j := 1 to NPROC do
    begin
      i := (lastrun + j) mod NPROC;
      if (proc[i].stat = SRUN) and ((failed and (LongWord(1) shl i)) = 0) then
      begin
        np := @proc[i];
        Break;
      end;
    end;
    if np = nil then
    begin
      { nothing that can run: wait for an interrupt (a process may
        exit or wake and make room) }
      failed := 0;
      idle;
      splhigh;
      Continue;
    end;
    if (np^.flag and SLOAD) = 0 then
    begin
      spl0;
      { the process being left may go out to make room: its kernel
        context is saved, and swtch brings it back when it runs }
      inswtch := True;
      if not swapin(np) then failed := failed or (LongWord(1) shl i);
      inswtch := False;
      splhigh;
      if (np^.flag and SLOAD) = 0 then Continue;
      if np^.stat <> SRUN then Continue;
    end;
    Break;
  end;
  lastrun := i;
  curproc := np;
  runrun := False;
  slice := QUANTUM;
  resume(@np^.ctx);
end;

function tsleep(chan: Pointer; intr: Boolean; timo: LongInt): LongInt;
var p: PProc; s: Word;
begin
  p := curproc;
  if intr and sigpending(p) then Exit(EINTR);
  s := splhigh;
  p^.wchan := chan;
  p^.slpintr := intr;
  p^.timo := timo;
  p^.timedout := False;
  p^.stat := SSLEEP;
  swtch;
  splx(s);
  p^.timo := 0;
  if intr and sigpending(p) then Exit(EINTR);
  if p^.timedout then Exit(EAGAIN);
  Result := 0;
end;

procedure wakeup(chan: Pointer);
var i: LongInt; s: Word;
begin
  s := splhigh;
  for i := 0 to NPROC - 1 do
    if (proc[i].stat = SSLEEP) and (proc[i].wchan = chan) then
      setrun(@proc[i]);
  splx(s);
end;

function pfind(pid: LongInt): PProc;
var i: LongInt;
begin
  for i := 0 to NPROC - 1 do
    if (proc[i].stat <> SNONE) and (proc[i].pid = pid) then Exit(@proc[i]);
  Result := nil;
end;

function allocproc: PProc;
var i: LongInt; p: PProc;
begin
  Result := nil;
  for i := 0 to NPROC - 1 do
    if proc[i].stat = SNONE then
    begin
      Result := @proc[i];
      Break;
    end;
  if Result = nil then Exit;
  repeat
    Inc(nextpid);
    if nextpid >= 30000 then nextpid := 2;
    p := pfind(nextpid);
    if p = nil then
    begin
      for i := 0 to NPROC - 1 do
        if (proc[i].stat <> SNONE) and ((proc[i].pgrp = nextpid) or (proc[i].session = nextpid)) then
          p := @proc[i];
    end;
  until p = nil;
  bzero(Result, SizeOf(TProc) - KSTACK);
  Result^.pid := nextpid;
  Result^.stat := SIDL;
end;

{ ---- signals ---- }

const
  STOPSIGS = (1 shl (SIGSTOP - 1)) or (1 shl (SIGTSTP - 1)) or
             (1 shl (SIGTTIN - 1)) or (1 shl (SIGTTOU - 1));
  IGNSIGS = (1 shl (SIGCONT - 1)) or (1 shl (SIGCHLD - 1)) or
            (1 shl (SIGURG - 1)) or (1 shl (SIGWINCH - 1)) or
            (1 shl (SIGINFO - 1)) or (1 shl (SIGIO - 1));
  CANTMASK = (1 shl (SIGKILL - 1)) or (1 shl (SIGSTOP - 1));

function sigpending(p: PProc): Boolean;
begin
  Result := (p^.siglist and not (p^.sigmask and not CANTMASK)) <> 0;
end;

procedure psignal(p: PProc; sig: LongInt);
var mask: LongWord; s: Word;
begin
  if (sig <= 0) or (sig >= NSIG) or (p^.stat = SZOMB) or (p^.stat = SNONE) then Exit;
  mask := sigbit(sig);
  s := splhigh;
  if sig = SIGCONT then
  begin
    p^.siglist := p^.siglist and not STOPSIGS;
    if p^.stat = SSTOP then
    begin
      if p^.wchan <> nil then p^.stat := SSLEEP else p^.stat := SRUN;
    end;
  end;
  if (p^.sigignore and mask) <> 0 then
  begin
    splx(s);
    Exit;
  end;
  if (mask and STOPSIGS) <> 0 then
    p^.siglist := p^.siglist and not sigbit(SIGCONT);
  p^.siglist := p^.siglist or mask;
  if (sig = SIGKILL) and (p^.stat = SSTOP) then
    p^.stat := SRUN;
  if (p^.stat = SSLEEP) and p^.slpintr and ((mask and p^.sigmask and not CANTMASK) = 0) then
    setrun(p);
  splx(s);
end;

procedure gsignal(pgrp, sig: LongInt);
var i: LongInt;
begin
  if pgrp = 0 then Exit;
  for i := 0 to NPROC - 1 do
    if (proc[i].stat <> SNONE) and (proc[i].pgrp = pgrp) then
      psignal(@proc[i], sig);
end;

function issig(p: PProc): LongInt;
var pend, mask: LongWord; sig: LongInt; pp: PProc;
begin
  while True do
  begin
    pend := p^.siglist and not (p^.sigmask and not CANTMASK);
    if pend = 0 then Exit(0);
    sig := 1;
    while (pend and sigbit(sig)) = 0 do Inc(sig);
    mask := sigbit(sig);
    if ((p^.sigignore and mask) <> 0) and (sig <> SIGKILL) then
    begin
      p^.siglist := p^.siglist and not mask;
      Continue;
    end;
    if ((p^.sigcatch and mask) = 0) or (sig = SIGKILL) or (sig = SIGSTOP) then
    begin
      if (mask and STOPSIGS) <> 0 then
      begin
        p^.siglist := p^.siglist and not mask;
        if p^.pid = 1 then Continue;
        p^.xstat := sig;
        p^.flag := p^.flag and not SWAITED;
        p^.stat := SSTOP;
        p^.wchan := nil;
        pp := pfind(p^.ppid);
        if pp <> nil then
        begin
          psignal(pp, SIGCHLD);
          wakeup(pp);
        end;
        swtch;
        Continue;
      end;
      if (mask and IGNSIGS) <> 0 then
      begin
        p^.siglist := p^.siglist and not mask;
        Continue;
      end;
    end;
    Exit(sig);
  end;
end;

procedure sendsig(p: PProc; sig: LongInt);
var
  tf: PTrapFrame;
  sc: TSigcontext;
  sp: LongWord;
  i: LongInt;
  hdr: array[0..1] of LongWord;
begin
  tf := p^.tf;
  if p^.havemask then
  begin
    sc.sc_mask := p^.oldmask;
    p^.havemask := False;
  end
  else sc.sc_mask := p^.sigmask;
  sc.sc_sr := tf^.sr;
  sc.sc_pc := tf^.pc;
  for i := 0 to 7 do sc.sc_d[i] := tf^.d[i];
  for i := 0 to 6 do sc.sc_a[i] := tf^.a[i];
  sc.sc_usp := tf^.usp;
  sp := tf^.usp - SizeOf(TSigcontext);
  hdr[0] := LongWord(sig);
  hdr[1] := sp;
  if (copyout(@sc, sp, SizeOf(sc)) <> 0) or (copyout(@hdr, sp - 8, 8) <> 0) then
  begin
    exit1(p, SIGSEGV);
    Exit;
  end;
  tf^.usp := sp - 8;
  tf^.a[0] := p^.sighand[sig];
  tf^.pc := p^.sigtramp;
  tf^.sr := tf^.sr and $00FF;
  p^.sigmask := p^.sigmask or p^.sigsamask[sig] or sigbit(sig);
end;

procedure postsig(sig: LongInt);
var p: PProc;
begin
  p := curproc;
  p^.siglist := p^.siglist and not sigbit(sig);
  if ((p^.sigcatch and sigbit(sig)) <> 0) and (sig <> SIGKILL) and (sig <> SIGSTOP) then
    sendsig(p, sig)
  else
    exit1(p, sig);
end;

procedure exit1(p: PProc; status: LongInt);
var i: LongInt; q, init: PProc; tp: PTty;
begin
  if p^.pid = 1 then
  begin
    kputs('init died with status ');
    kputdec(status);
    panic('no init');
  end;
  for i := 0 to NOFILE - 1 do
    if p^.ofile[i] <> nil then
    begin
      closef(p^.ofile[i]);
      p^.ofile[i] := nil;
    end;
  if p^.cdir <> nil then iput(p^.cdir);
  if p^.rdir <> nil then iput(p^.rdir);
  p^.cdir := nil; p^.rdir := nil;
  tp := p^.ttyp;
  if (tp <> nil) and (p^.session = p^.pid) and (tp^.session = p^.pid) then
  begin
    if tp^.pgrp <> 0 then gsignal(tp^.pgrp, SIGHUP);
    tp^.session := 0;
    tp^.pgrp := 0;
  end;
  if p^.session = p^.pid then
    for i := 0 to NPROC - 1 do
      if (proc[i].stat <> SNONE) and (proc[i].session = p^.pid) then
        proc[i].ttyp := nil;
  procfree(p);
  p^.alarm := 0;
  init := pfind(1);
  for i := 0 to NPROC - 1 do
  begin
    q := @proc[i];
    if (q^.stat <> SNONE) and (q^.ppid = p^.pid) and (q <> p) then
    begin
      q^.ppid := 1;
      if (q^.stat = SZOMB) and (init <> nil) then wakeup(init);
      if q^.stat = SSTOP then
      begin
        psignal(q, SIGHUP);
        psignal(q, SIGCONT);
      end;
    end;
  end;
  p^.xstat := status;
  p^.stat := SZOMB;
  q := pfind(p^.ppid);
  if q <> nil then
  begin
    psignal(q, SIGCHLD);
    wakeup(q);
  end;
  swtch;
  panic('exit');
end;

{ ---- user memory ---- }

function uaddr(p: PProc; a, len: LongWord; write: Boolean): Pointer;
var base, e: LongWord;
begin
  Result := nil;
  if (p^.flag and SLOAD) = 0 then Exit;
  e := a + len;
  if e < a then Exit;
  if e <= p^.tsize then
  begin
    if write then Exit;
    Result := Pointer(p^.paddr + a);
    Exit;
  end;
  if (a >= DATABASE) and (e <= DATABASE + p^.dsize) then
  begin
    Result := Pointer(p^.paddr + p^.tsize + (a - DATABASE));
    Exit;
  end;
  base := USRSTACK - p^.ssize;
  if (a >= base) and (e <= USRSTACK) then
    Result := Pointer(p^.paddr + p^.tsize + p^.dsize + (a - base));
end;

function physaddr(p: PProc; a: LongWord): LongWord;
begin
  Result := LongWord(uaddr(p, a, 1, False));
end;

function copyin(ua: LongWord; k: Pointer; len: LongWord): LongInt;
var src: Pointer;
begin
  if len = 0 then Exit(0);
  src := uaddr(curproc, ua, len, False);
  if src = nil then Exit(EFAULT);
  bcopy(src, k, len);
  Result := 0;
end;

function copyout(k: Pointer; ua: LongWord; len: LongWord): LongInt;
var dst: Pointer;
begin
  if len = 0 then Exit(0);
  dst := uaddr(curproc, ua, len, True);
  if dst = nil then Exit(EFAULT);
  bcopy(k, dst, len);
  Result := 0;
end;

function copyinstr(ua: LongWord; var s: ShortString): LongInt;
var n: LongInt; p: PChar;
begin
  s := '';
  n := 0;
  while True do
  begin
    p := uaddr(curproc, ua + LongWord(n), 1, False);
    if p = nil then Exit(EFAULT);
    if p^ = #0 then Break;
    if n >= 255 then Exit(ENAMETOOLONG);
    Inc(n);
    s[n] := p^;
  end;
  s[0] := Chr(n);
  Result := 0;
end;

function fuword(ua: LongWord; var v: LongWord): LongInt;
begin
  Result := copyin(ua, @v, 4);
end;

function suword(ua: LongWord; v: LongWord): LongInt;
begin
  Result := copyout(@v, ua, 4);
end;

{ ---- resource maps (V7 style): free extents sorted by address ---- }

procedure rminit(var m: TRmap);
begin
  m.n := 0;
end;

function rmalloc(var m: TRmap; size: LongWord): LongWord;
var i: LongInt;
begin
  Result := 0;
  if size = 0 then Exit;
  for i := 0 to m.n - 1 do
    if m.e[i].size >= size then
    begin
      Result := m.e[i].addr;
      Inc(m.e[i].addr, size);
      Dec(m.e[i].size, size);
      if m.e[i].size = 0 then
      begin
        if i < m.n - 1 then
          Move(m.e[i + 1], m.e[i], (m.n - 1 - i) * SizeOf(TRmapEnt));
        Dec(m.n);
      end;
      Exit;
    end;
end;

procedure rmfree(var m: TRmap; size, addr: LongWord);
var i: LongInt;
begin
  if size = 0 then Exit;
  i := 0;
  while (i < m.n) and (m.e[i].addr < addr) do Inc(i);
  { join the one before }
  if (i > 0) and (m.e[i - 1].addr + m.e[i - 1].size = addr) then
  begin
    Inc(m.e[i - 1].size, size);
    if (i < m.n) and (addr + size = m.e[i].addr) then
    begin
      Inc(m.e[i - 1].size, m.e[i].size);
      if i < m.n - 1 then
        Move(m.e[i + 1], m.e[i], (m.n - 1 - i) * SizeOf(TRmapEnt));
      Dec(m.n);
    end;
    Exit;
  end;
  { join the one after }
  if (i < m.n) and (addr + size = m.e[i].addr) then
  begin
    m.e[i].addr := addr;
    Inc(m.e[i].size, size);
    Exit;
  end;
  if m.n >= 64 then
  begin
    kputs('rmfree: map full, lost ');
    kputdec(size);
    kputs(#10);
    Exit;
  end;
  if i < m.n then
    Move(m.e[i], m.e[i + 1], (m.n - i) * SizeOf(TRmapEnt));
  m.e[i].addr := addr;
  m.e[i].size := size;
  Inc(m.n);
end;

{ take [addr, addr+size) if it is free: for growing in place }
function rmallocat(var m: TRmap; addr, size: LongWord): Boolean;
var i: LongInt;
begin
  Result := False;
  for i := 0 to m.n - 1 do
    if (m.e[i].addr = addr) and (m.e[i].size >= size) then
    begin
      Inc(m.e[i].addr, size);
      Dec(m.e[i].size, size);
      if m.e[i].size = 0 then
      begin
        if i < m.n - 1 then
          Move(m.e[i + 1], m.e[i], (m.n - 1 - i) * SizeOf(TRmapEnt));
        Dec(m.n);
      end;
      Exit(True);
    end;
end;

function rmtotal(var m: TRmap): LongWord;
var i: LongInt;
begin
  Result := 0;
  for i := 0 to m.n - 1 do Inc(Result, m.e[i].size);
end;

{ ---- process memory ---- }

function imagesize(p: PProc): LongWord;
begin
  Result := p^.tsize + p^.dsize + p^.ssize;
end;

procedure invalctx(p: PProc);
begin
  if (p^.mmuctx >= 1) and (p^.mmuctx <= 3) and (ctxowner[p^.mmuctx] = p) then
    ctxowner[p^.mmuctx] := nil;
  p^.mmuctx := 0;
end;

{ the segment registers for p's image, in the MMU loader's table }
procedure buildsegs(p: PProc);
var
  t: PSegTab;
  i, s, pages, n: LongInt;
  base: LongWord;
begin
  t := PSegTab(Pointer(MMUTAB));
  for i := 0 to 127 do
  begin
    t^[i].slim := $C00;
    t^[i].sorg := 0;
  end;
  { text: read only, from segment 0 }
  base := rambase + p^.paddr;
  pages := p^.tsize shr 9;
  s := 0;
  while pages > 0 do
  begin
    if pages > 256 then n := 256 else n := pages;
    t^[s].sorg := Word((base shr 9) and $FFF);
    t^[s].slim := $500 or Word((-n) and $FF);
    Inc(base, $20000);
    Dec(pages, n);
    Inc(s);
  end;
  { data: read/write, from DATABASE }
  base := rambase + p^.paddr + p^.tsize;
  pages := p^.dsize shr 9;
  s := DATABASE shr 17;
  while pages > 0 do
  begin
    if pages > 256 then n := 256 else n := pages;
    t^[s].sorg := Word((base shr 9) and $FFF);
    t^[s].slim := $700 or Word((-n) and $FF);
    Inc(base, $20000);
    Dec(pages, n);
    Inc(s);
  end;
  { stack: a read/write stack segment ending at USRSTACK; its valid pages
    are the top ones, so the origin is set back by the pages left out }
  n := p^.ssize shr 9;
  if n > 0 then
  begin
    s := (USRSTACK shr 17) - 1;
    base := rambase + p^.paddr + p^.tsize + p^.dsize;
    t^[s].sorg := Word(((base shr 9) - LongWord(256 - n)) and $FFF);
    t^[s].slim := $600 or Word(n - 1);
  end;
end;

procedure usermmu(p: PProc);
var c: LongInt;
begin
  c := p^.mmuctx;
  if (c >= 1) and (c <= 3) and (ctxowner[c] = p) then
  begin
    setctx(c);
    Exit;
  end;
  c := 0;
  for ctxnext := 1 to 3 do
    if ctxowner[ctxnext] = nil then
    begin
      c := ctxnext;
      Break;
    end;
  if c = 0 then
  begin
    { the context of the one that ran longest ago: round robin }
    Inc(ctxnext);
    c := (ctxnext mod 3) + 1;
    ctxowner[c]^.mmuctx := 0;
  end;
  buildsegs(p);
  mmuload(c);
  ctxowner[c] := p;
  p^.mmuctx := c;
  setctx(c);
end;

procedure procfree(p: PProc);
var sz: LongWord;
begin
  invalctx(p);
  sz := imagesize(p);
  if (p^.flag and SLOAD) <> 0 then
  begin
    if (sz > 0) and (p^.paddr <> 0) then rmfree(coremap, sz, p^.paddr);
  end
  else if p^.swaddr <> 0 then
    rmfree(swapmap, sz shr 9, LongWord(p^.swaddr));
  p^.paddr := 0;
  p^.swaddr := 0;
  p^.tsize := 0; p^.dsize := 0; p^.ssize := 0;
  p^.flag := p^.flag or SLOAD;
end;

{ write p's image to the swap area and free its memory }
function swapout(p: PProc): Boolean;
var sz, daddr, i: LongWord;
begin
  Result := False;
  if ((p^.flag and SLOAD) = 0) or ((p^.flag and SSYS) <> 0) then Exit;
  sz := imagesize(p);
  if sz = 0 then Exit;
  daddr := rmalloc(swapmap, sz shr 9);
  if daddr = 0 then Exit;
  for i := 0 to (sz shr 9) - 1 do
    if hdwrite(LongInt(daddr + i), Pointer(p^.paddr + i * 512)) <> 0 then
      panic('swapout: write error');
  invalctx(p);
  rmfree(coremap, sz, p^.paddr);
  p^.paddr := 0;
  p^.swaddr := LongInt(daddr);
  p^.flag := p^.flag and not SLOAD;
  Inc(nswapout);
  Result := True;
end;

function swapin(p: PProc): Boolean;
var sz, a, i: LongWord;
begin
  Result := True;
  if (p^.flag and SLOAD) <> 0 then Exit;
  sz := imagesize(p);
  a := procmalloc(sz, p, nil);
  if a = 0 then Exit(False);
  for i := 0 to (sz shr 9) - 1 do
    if hdread(p^.swaddr + LongInt(i), Pointer(a + i * 512)) <> 0 then
      panic('swapin: read error');
  rmfree(swapmap, sz shr 9, LongWord(p^.swaddr));
  p^.swaddr := 0;
  p^.paddr := a;
  p^.flag := p^.flag or SLOAD;
  invalctx(p);
  Inc(nswapin);
end;

{ memory for size bytes, swapping other processes out to make room }
function procmalloc(size: LongWord; keep1, keep2: PProc): LongWord;
var i, best, pass: LongInt; q: PProc;
begin
  while True do
  begin
    Result := rmalloc(coremap, size);
    if Result <> 0 then Exit;
    best := -1;
    for pass := 0 to 2 do
    begin
      for i := 0 to NPROC - 1 do
      begin
        q := @proc[i];
        if (q = keep1) or (q = keep2) or ((q^.flag and (SLOAD or SSYS)) <> SLOAD) then Continue;
        if imagesize(q) = 0 then Continue;
        case pass of
          0: if q^.stat <> SSTOP then Continue;
          1: if q^.stat <> SSLEEP then Continue;
          2: if (q^.stat <> SRUN) or ((q = curproc) and not inswtch) then Continue;
        end;
        if (best < 0) or (q^.slptime > proc[best].slptime) then best := i;
      end;
      if best >= 0 then Break;
    end;
    if best < 0 then Exit(0);
    if not swapout(@proc[best]) then Exit(0);
  end;
end;

end.
