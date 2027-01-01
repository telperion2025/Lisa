{ ln.pas - make links: ln [-s] target name, or ln [-s] target ... dir.
  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }
program ln;
{$mode objfpc}{$H-}
uses cunix;
var sym: Boolean; first, i, status, r: LongInt; dest, d: ShortString; st: TStat;
begin
  sym := ParamStr(1) = '-s';
  if sym then first := 2 else first := 1;
  if ParamCount - first + 1 < 2 then begin errputs('usage: ln [-s] target name' + #10); Halt(1); end;
  dest := ParamStr(ParamCount);
  status := 0;
  for i := first to ParamCount - 1 do
  begin
    d := dest;
    { Into a directory: the link keeps the file's own name. }
    if (stat(dest, st) >= 0) and ((st.st_mode and S_IFMT) = S_IFDIR) then
      d := dest + '/' + basename(ParamStr(i));
    { A symbolic link just holds the text of the target, which need not exist;
      an ordinary link is a second name for the same inode. }
    if sym then r := symlink(ParamStr(i), d) else r := link(ParamStr(i), d);
    if r < 0 then begin progerr(d + ': ' + strerror(errno)); status := 1; end;
  end;
  Halt(status);
end.
