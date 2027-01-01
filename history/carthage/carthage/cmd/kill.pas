{ kill.pas - send a signal (default TERM) to processes: kill [-sig] pid ...
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program kill_;
{$mode objfpc}{$H-}
uses cunix;
{ The signals from 1 on, without the SIG in front. }
const names: array[1..31] of string[6] = ('HUP', 'INT', 'QUIT', 'ILL', 'TRAP',
  'ABRT', 'EMT', 'FPE', 'KILL', 'BUS', 'SEGV', 'SYS', 'PIPE', 'ALRM', 'TERM',
  'URG', 'STOP', 'TSTP', 'CONT', 'CHLD', 'TTIN', 'TTOU', 'IO', 'XCPU', 'XFSZ',
  'VTALRM', 'PROF', 'WINCH', 'INFO', 'USR1', 'USR2');
var sig, i, first, pid, status, k: LongInt; a: ShortString;
begin
  sig := SIGTERM;
  first := 1;
  status := 0;
  if ParamStr(1) = '-l' then
  begin
    for k := 1 to 31 do begin out(names[k]); if k mod 8 = 0 then outc(#10) else outc(' '); end;
    outc(#10);
    Halt(0);
  end;
  a := ParamStr(1);
  { A number or a name after the minus sign. }
  if (a <> '') and (a[1] = '-') then
  begin
    Delete(a, 1, 1);
    if not atoi(a, sig) then
    begin
      sig := 0;
      for k := 1 to 31 do if names[k] = a then sig := k;
      if sig = 0 then begin progerr('bad signal ' + a); Halt(1); end;
    end;
    first := 2;
  end;
  if ParamCount < first then begin errputs('usage: kill [-sig] pid ...' + #10); Halt(1); end;
  for i := first to ParamCount do
  begin
    { A negative number is a process group (after the first argument, which
      would be taken for a signal). }
    if not atoi(ParamStr(i), pid) then begin progerr('bad pid ' + ParamStr(i)); status := 1; Continue; end;
    if kill(pid, sig) < 0 then begin progerr(ParamStr(i) + ': ' + strerror(errno)); status := 1; end;
  end;
  Halt(status);
end.
