{ rmdir.pas - remove empty directories.
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program rmdir_;
{$mode objfpc}{$H-}
uses cunix;
var i, status: LongInt;
begin
  status := 0;
  for i := 1 to ParamCount do
    if rmdir(ParamStr(i)) < 0 then
    begin
      progerr(ParamStr(i) + ': ' + strerror(errno));
      status := 1;
    end;
  Halt(status);
end.
