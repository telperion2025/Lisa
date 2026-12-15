{ head.pas - the first lines of files: head [-n count] [file ...]
  Copyright (c) 2026 telperion2025. MIT licence (see LICENSE). }
program head;
{$mode objfpc}{$H-}
uses cunix;
var n, first, i, fd: LongInt; a: ShortString;

procedure dohead(fd: LongInt);
var r: TLineReader; c: Char; lines: LongInt;
begin
  lrinit(r, fd);
  lines := 0;
  while (lines < n) and lrgetc(r, c) do
  begin
    outc(c);
    if c = #10 then Inc(lines);
  end;
end;

begin
  n := 10;
  first := 1;
  a := ParamStr(1);
  if a = '-n' then begin atoi(ParamStr(2), n); first := 3; end
  else if (a <> '') and (a[1] = '-') then begin atoi(Copy(a, 2, 255), n); first := 2; end;
  if first > ParamCount then dohead(0);
  for i := first to ParamCount do
  begin
    fd := fdopen(ParamStr(i), O_RDONLY);
    if fd < 0 then begin progerr(ParamStr(i) + ': ' + strerror(errno)); Continue; end;
    if ParamCount - first > 0 then
    begin
      if i > first then outc(#10);
      outln('==> ' + ParamStr(i) + ' <==');
    end;
    dohead(fd);
    fdclose(fd);
  end;
end.
