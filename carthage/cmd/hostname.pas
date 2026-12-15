{ hostname.pas - print the machine's name, or set it (the superuser).
  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
program hostname_;
{$mode objfpc}{$H-}
uses cunix;
var b: array[0..63] of Char;
begin
  if ParamCount >= 1 then
  begin
    if kinfo(4, cstr(ParamStr(1), b)^, 0) < 0 then begin perror('hostname'); Halt(1); end;
  end
  else outln(hostname);
end.
