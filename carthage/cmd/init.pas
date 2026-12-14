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

  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
program init;

{$mode objfpc}{$H-}{$R-}

uses cunix;

const
  MAXTTY = 4;

type
  TTtyEnt = record
    name, prog: string[63];
    pid: LongInt;
    started: LongInt;   { when, to slow down a getty that keeps dying }
    fails: LongInt;
  end;

var
  ttys: array[0..MAXTTY - 1] of TTtyEnt;
  nttys: LongInt;
  shutdownhow: LongInt;     { 0 none, else RB_ flags }
  argvbuf: array[0..7] of PChar;
  sbuf: array[0..3] of array[0..63] of Char;

procedure say(const s: ShortString);
begin
  fdputs(1, 'init: ' + s + #10);
end;

procedure onpower(sig: LongInt); cdecl;
begin
  if sig = SIGINT then shutdownhow := RB_AUTOBOOT or $10000
  else shutdownhow := RB_POWEROFF;
end;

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
  if pid <> 0 then Exit(pid);
  setsid;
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
  execv(prog, @argvbuf[0]);
  fdputs(2, 'init: cannot run ' + prog + ': ' + strerror(errno) + #10);
  _exit(127);
  Result := 0;
end;

function waitfor(pid: LongInt): LongInt;
var st, r: LongInt;
begin
  repeat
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
  if stat('/etc/rc', s) < 0 then Exit(True);
  st := waitfor(spawn('', '/bin/sh', '/etc/rc', ''));
  Result := WIFEXITED(st) and (WEXITSTATUS(st) = 0);
end;

procedure readttys;
var fd, n, i: LongInt; buf: array[0..1023] of Char; line: ShortString;
    w: array[0..2] of ShortString; nw: LongInt;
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
  n := fdread(fd, buf, SizeOf(buf));
  fdclose(fd);
  line := '';
  for i := 0 to n - 1 do
    if buf[i] = #10 then begin take; line := ''; end
    else if Length(line) < 255 then line := line + buf[i];
  if line <> '' then take;
end;

procedure startttys;
var i: LongInt;
begin
  for i := 0 to nttys - 1 do
    if ttys[i].pid = 0 then
    begin
      if ttys[i].fails > 3 then
      begin
        sleepsec(10);
        ttys[i].fails := 0;
      end;
      ttys[i].started := unixtime;
      ttys[i].pid := spawn(ttys[i].name, ttys[i].prog, ttys[i].name, '');
    end;
end;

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

procedure shutdown;
var st, n: LongInt;
begin
  say('shutting down');
  kill(-1, SIGTERM);
  sleepsec(2);
  kill(-1, SIGKILL);
  n := 0;
  while (syscall(SYS_wait4, -1, LongInt(@st), WNOHANG, 0) > 0) and (n < 100) do Inc(n);
  sync;
  if (shutdownhow and $10000) <> 0 then reboot(RB_AUTOBOOT)
  else reboot(shutdownhow);
end;

var s: TStat;
begin
  if getpid <> 1 then
  begin
    fdputs(2, 'init: not process 1' + #10);
    _exit(1);
  end;
  openconsole;
  setenv('PATH', '/bin:/sbin:/usr/bin');
  setenv('HOME', '/');
  setenv('TERM', 'vt100');
  signal(SIGUSR1, @onpower);
  signal(SIGTERM, @onpower);
  signal(SIGINT, @onpower);
  signalnum(SIGHUP, SIG_IGN);
  signalnum(SIGTSTP, SIG_IGN);
  shutdownhow := 0;
  if (stat('/etc/ttys', s) < 0) or (stat('/sbin/getty', s) < 0) or not runrc then
    singleuser;
  while shutdownhow = 0 do
    multiuser;
  shutdown;
end.
