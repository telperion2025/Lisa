{ mkdir.pas - make directories; -p makes the parents too.
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program mkdir_;
{$mode objfpc}{$H-}
uses cunix;
var i, status, first: LongInt; parents: Boolean;

{ Makes d and, with -p, first the directories above it. With -p a directory
  that is there already is fine. }
function mk(const d: ShortString): Boolean;
var st: TStat;
begin
  if parents then
  begin
    if stat(d, st) >= 0 then Exit(True);
    { Goes up until there is one, or nothing above. }
    if (dirname(d) <> d) and (dirname(d) <> '.') and (dirname(d) <> '/') then
      if not mk(dirname(d)) then Exit(False);
  end;
  Result := mkdir(d, 511) >= 0;         { octal 777, less the umask }
  if not Result then progerr(d + ': ' + strerror(errno));
end;

begin
  status := 0;
  first := 1;
  parents := ParamStr(1) = '-p';
  if parents then first := 2;
  if ParamCount < first then begin errputs('usage: mkdir [-p] dir ...' + #10); Halt(1); end;
  for i := first to ParamCount do
    if not mk(ParamStr(i)) then status := 1;
  Halt(status);
end.
