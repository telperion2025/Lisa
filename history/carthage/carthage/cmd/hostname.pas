{ hostname.pas - print the machine's name, or set it (the superuser).
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program hostname_;
{$mode objfpc}{$H-}
uses cunix;
var b: array[0..63] of Char;
begin
  if ParamCount >= 1 then
  begin
    { 4 is the request that sets the name (see kinfo in sysproc.pas). }
    if kinfo(4, cstr(ParamStr(1), b)^, 0) < 0 then begin perror('hostname'); Halt(1); end;
  end
  else outln(hostname);
end.
