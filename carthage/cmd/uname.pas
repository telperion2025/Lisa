{ uname.pas - the system's name; -a for everything.
  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
program uname;
{$mode objfpc}{$H-}
uses cunix;
var km: TKinfoMem; m: ShortString;
begin
  m := 'Lisa';
  if kinfo(KINFO_MEM, km, SizeOf(km)) >= 0 then m := km.km_machine;
  if ParamStr(1) = '-a' then outln('Carthage ' + hostname + ' 0.1 ' + m + ' m68k')
  else if ParamStr(1) = '-m' then outln(m)
  else if ParamStr(1) = '-n' then outln(hostname)
  else outln('Carthage');
end.
