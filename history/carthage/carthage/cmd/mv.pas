{ mv.pas - rename files: mv from to, or mv from ... dir.
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program mv;
{$mode objfpc}{$H-}
uses cunix;
var i, status: LongInt; dest, d: ShortString; st: TStat; isdir: Boolean;
begin
  status := 0;
  if ParamCount < 2 then begin errputs('usage: mv from to' + #10); Halt(1); end;
  dest := ParamStr(ParamCount);
  isdir := (stat(dest, st) >= 0) and ((st.st_mode and S_IFMT) = S_IFDIR);
  if (ParamCount > 2) and not isdir then begin progerr(dest + ': not a directory'); Halt(1); end;
  for i := 1 to ParamCount - 1 do
  begin
    { Into a directory: the file keeps its own name. }
    if isdir then d := dest + '/' + basename(ParamStr(i)) else d := dest;
    { The kernel does it all by changing directory entries; no data moves. }
    if rename(ParamStr(i), d) < 0 then
    begin
      progerr(ParamStr(i) + ' to ' + d + ': ' + strerror(errno));
      status := 1;
    end;
  end;
  Halt(status);
end.
