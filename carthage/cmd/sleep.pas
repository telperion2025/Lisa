{ sleep.pas - wait n seconds.
  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
program sleep_;
{$mode objfpc}{$H-}
uses cunix;
var n: LongInt;
begin
  if not atoi(ParamStr(1), n) then begin errputs('usage: sleep seconds' + #10); Halt(1); end;
  sleepsec(n);
end.
