{ init.pas - process 1. Opens the console, runs /etc/rc, then starts a
  getty on each terminal /etc/ttys turns on and starts it again when its
  session ends. With no /etc/ttys, or when /etc/rc fails, it runs a
  single-user shell on the console instead, and goes on to multi-user
  when that shell exits.

  Signals: SIGUSR1 (the Lisa's soft power button) and SIGTERM shut the
  system down: every process gets SIGTERM, then SIGKILL, the disks are
  synced, and the Lisa turns itself off. SIGINT reboots the same way.

  /etc/ttys lines:  name  program  on|off   (# starts a comment)
    console  /sbin/getty  on
    ttyb     /sbin/getty  on

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program init;

{$mode objfpc}{$H-}{$R-}

uses cunix;

const
  MAXTTY = 4;                           { the most terminals in /etc/ttys }

type
  { One terminal that is on. }
  TTtyEnt = record
    name, prog: string[63];
    pid: LongInt;             { its getty's (or shell's) process, 0 for none }
    started: LongInt;   { when, to slow down a getty that keeps dying }
    fails: LongInt;                   { times in a row that it ended at once }
  end;

var
  ttys: array[0..MAXTTY - 1] of TTtyEnt;
  nttys: LongInt;
  shutdownhow: LongInt;     { 0 none, else RB_ flags }
  { The arguments for the program about to be run, and the text for them. Only
    the child uses these, after fork. }
  argvbuf: array[0..7] of PChar;
  sbuf: array[0..3] of array[0..63] of Char;

procedure say(const s: ShortString);
begin
  fdputs(1, 'init: ' + s + #10);
end;

{ The signal handler only makes a note. The loops below look at it when the
  signal has broken off their wait. }
procedure onpower(sig: LongInt); cdecl;
begin
  { $10000 marks the wish to restart, so that shutdownhow is never 0 even when
    the flag itself is. }
  if sig = SIGINT then shutdownhow := RB_AUTOBOOT or $10000
  else shutdownhow := RB_POWEROFF;
end;

{ Descriptors 0, 1 and 2 all become the console. }
procedure openconsole;
var fd: LongInt;
begin
  fdclose(0); fdclose(1); fdclose(2);
  fd := fdopen('/dev/console', O_RDWR);
  if fd < 0 then _exit(1);
  fddup(fd);
  fddup(fd);
end;

{ run argv[0..] with stdio on dev (or the console), in a new session;
  returns the child's pid }
function spawn(const dev, prog, arg1, arg2: ShortString): LongInt;
var pid, fd: LongInt;
begin
  pid := fork;
  { From here on this is the child. }
  if pid <> 0 then Exit(pid);
  setsid;
  { init's own handlers are not for the programs it starts. }
  signalnum(SIGUSR1, SIG_DFL);
  signalnum(SIGTERM, SIG_DFL);
  signalnum(SIGINT, SIG_DFL);
  signalnum(SIGHUP, SIG_DFL);
  { reopened, so it is the new session's controlling terminal }
  fdclose(0); fdclose(1); fdclose(2);
  if dev <> '' then fd := fdopen('/dev/' + dev, O_RDWR)
  else fd := fdopen('/dev/console', O_RDWR);
  if fd < 0 then _exit(1);
  fddup(fd);
  fddup(fd);
  argvbuf[0] := cstr(basename(prog), sbuf[0]);
  argvbuf[1] := nil;
  if arg1 <> '' then
  begin
    argvbuf[1] := cstr(arg1, sbuf[1]);
    argvbuf[2] := nil;
    if arg2 <> '' then
    begin
      argvbuf[2] := cstr(arg2, sbuf[2]);
      argvbuf[3] := nil;
    end;
  end;
  { Comes back only when the program cannot be run. }
  execv(prog, @argvbuf[0]);
  fdputs(2, 'init: cannot run ' + prog + ': ' + strerror(errno) + #10);
  _exit(127);
  Result := 0;
end;

{ Waits for one child and gives back its status. Others that end in the
  meantime are orphans, which fall to init; they are waited for and forgotten.
  -1 means that a shutdown was asked for. }
function waitfor(pid: LongInt): LongInt;
var st, r: LongInt;
begin
  repeat
    { The bare system call: waitpid would start again after a signal. }
    r := syscall(SYS_wait4, pid, LongInt(@st), 0, 0);
    if (r < 0) and (errno = EINTR) and (shutdownhow <> 0) then Exit(-1);
  until (r = pid) or ((r < 0) and (errno = ECHILD));
  Result := st;
end;

procedure singleuser;
var pid: LongInt;
begin
  say('single-user shell; exit it to go multi-user');
  pid := spawn('', '/bin/sh', '', '');
  waitfor(pid);
end;

function runrc: Boolean;
var st: LongInt; s: TStat;
begin
  { No /etc/rc: nothing to do, and that is fine. }
  if stat('/etc/rc', s) < 0 then Exit(True);
  st := waitfor(spawn('', '/bin/sh', '/etc/rc', ''));
  Result := WIFEXITED(st) and (WEXITSTATUS(st) = 0);
end;

{ Reads /etc/ttys into the table ttys. }
procedure readttys;
var fd, n, i: LongInt; buf: array[0..1023] of Char; line: ShortString;
    w: array[0..2] of ShortString; nw: LongInt;
  { Takes line apart into up to three words, and adds it when it says "on". }
  procedure take;
  var j: LongInt;
  begin
    nw := 0;
    for j := 0 to 2 do w[j] := '';
    j := 1;
    while (j <= Length(line)) and (line[j] <> '#') do
    begin
      if line[j] in [' ', #9] then
      begin
        if (nw < 3) and (w[nw] <> '') then Inc(nw);
      end
      else if nw < 3 then w[nw] := w[nw] + line[j];
      Inc(j);
    end;
    if (nw < 3) and (w[nw] <> '') then Inc(nw);
    if (nw = 3) and (w[2] = 'on') and (nttys < MAXTTY) then
    begin
      ttys[nttys].name := w[0];
      ttys[nttys].prog := w[1];
      ttys[nttys].pid := 0;
      ttys[nttys].fails := 0;
      Inc(nttys);
    end;
  end;
begin
  nttys := 0;
  fd := fdopen('/etc/ttys', O_RDONLY);
  if fd < 0 then Exit;
  { The file is read in one go; 1023 characters are plenty for four terminals. }
  n := fdread(fd, buf, SizeOf(buf));
  fdclose(fd);
  line := '';
  for i := 0 to n - 1 do
    if buf[i] = #10 then begin take; line := ''; end
    else if Length(line) < 255 then line := line + buf[i];
  { The last line may lack its line feed. }
  if line <> '' then take;
end;

{ Starts a getty on each terminal that has none. }
procedure startttys;
var i: LongInt;
begin
  for i := 0 to nttys - 1 do
    if ttys[i].pid = 0 then
    begin
      { One that keeps ending within five seconds probably cannot run at all.
        Take a rest instead of forking as fast as the machine will go. }
      if ttys[i].fails > 3 then
      begin
        sleepsec(10);
        ttys[i].fails := 0;
      end;
      ttys[i].started := unixtime;
      ttys[i].pid := spawn(ttys[i].name, ttys[i].prog, ttys[i].name, '');
    end;
end;

{ Runs until a shutdown is asked for, or a single time as a single-user shell
  if there are no terminals. }
procedure multiuser;
var pid, st, i: LongInt;
begin
  readttys;
  if nttys = 0 then
  begin
    say('no terminals on in /etc/ttys');
    singleuser;
    Exit;
  end;
  while shutdownhow = 0 do
  begin
    { Start what is missing, then wait for anything to end. The child of a
      terminal gets a new getty the next time round; all other children are
      orphans. }
    startttys;
    pid := syscall(SYS_wait4, -1, LongInt(@st), 0, 0);
    if pid > 0 then
      for i := 0 to nttys - 1 do
        if ttys[i].pid = pid then
        begin
          ttys[i].pid := 0;
          if unixtime - ttys[i].started < 5 then Inc(ttys[i].fails)
          else ttys[i].fails := 0;
        end;
  end;
end;

{ Ends every process, first politely, and turns the machine off or starts it
  again. Does not return. }
procedure shutdown;
var st, n: LongInt;
begin
  say('shutting down');
  { -1: every process but init itself. }
  kill(-1, SIGTERM);
  sleepsec(2);
  kill(-1, SIGKILL);
  { Collect the dead, but no more than 100 of them. }
  n := 0;
  while (syscall(SYS_wait4, -1, LongInt(@st), WNOHANG, 0) > 0) and (n < 100) do Inc(n);
  sync;
  if (shutdownhow and $10000) <> 0 then reboot(RB_AUTOBOOT)
  else reboot(shutdownhow);
end;

var s: TStat;
begin
  { Somebody typed "init" at a shell. }
  if getpid <> 1 then
  begin
    fdputs(2, 'init: not process 1' + #10);
    _exit(1);
  end;
  openconsole;
  { The environment that everything else inherits. }
  setenv('PATH', '/bin:/sbin:/usr/bin');
  setenv('HOME', '/');
  setenv('TERM', 'vt100');
  signal(SIGUSR1, @onpower);
  signal(SIGTERM, @onpower);
  signal(SIGINT, @onpower);
  { The console's hangup and suspend characters should not touch init. }
  signalnum(SIGHUP, SIG_IGN);
  signalnum(SIGTSTP, SIG_IGN);
  shutdownhow := 0;
  { Without terminals or getty there can be no multi-user system. }
  if (stat('/etc/ttys', s) < 0) or (stat('/sbin/getty', s) < 0) or not runrc then
    singleuser;
  while shutdownhow = 0 do
    multiuser;
  shutdown;
end.
