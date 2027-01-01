{ echo.pas - print the arguments; -n leaves off the newline.
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program echo;
{$mode objfpc}{$H-}
uses cunix;
var i, first: LongInt;
begin
  first := 1;
  if ParamStr(1) = '-n' then first := 2;
  for i := first to ParamCount do
  begin
    { One blank between two arguments. }
    if i > first then out(' ');
    out(ParamStr(i));
  end;
  if first = 1 then out(#10);
end.
