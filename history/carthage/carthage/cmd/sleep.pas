{ sleep.pas - wait n seconds.
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program sleep_;
{$mode objfpc}{$H-}
uses cunix;
var n, t: LongInt;
begin
  if not atoi(ParamStr(1), n) or (n < 0) then begin errputs('usage: sleep seconds' + #10); Halt(1); end;
  { a stop and continue cuts a sleep short: sleep again for the rest }
  t := unixtime + n;                    { the time to get up }
  while unixtime < t do sleepsec(t - unixtime);
end.
