{ uname.pas - the system's name; -a for everything.
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program uname;
{$mode objfpc}{$H-}
uses cunix;
var km: TKinfoMem; m: ShortString;
begin
  m := 'Lisa';                          { in case the kernel does not say }
  { The kernel knows which model it found: Apple Lisa, Apple Lisa 2/10 or
    Macintosh XL. }
  if kinfo(KINFO_MEM, km, SizeOf(km)) >= 0 then m := km.km_machine;
  if ParamStr(1) = '-a' then outln('Carthage ' + hostname + ' 0.1 ' + m + ' m68k')
  else if ParamStr(1) = '-m' then outln(m)
  else if ParamStr(1) = '-n' then outln(hostname)
  else outln('Carthage');
end.
